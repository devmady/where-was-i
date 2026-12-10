import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart'
    show AppLifecycleState, TimeOfDay, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/database/app_database.dart' show Book;
import '../../../core/database/tables.dart' show BookStatus;
import '../../library/state/book_repository.dart';
import 'profile_store.dart';

/// Schedules the daily reading reminder as local notifications.
///
/// Everything stays on the device. One repeating weekly notification is
/// scheduled for each chosen day, with the id equal to the weekday number
/// (Monday 1 to Sunday 7). The text names the book read most recently and
/// its page, and is scheduled again whenever the reminder settings, the
/// books or the time zone change, and each time the app comes to the front.
///
/// Reminders work on Android, iOS and macOS. Other systems are left out on
/// purpose: Linux cannot schedule and Windows cannot repeat.
class ReminderService with WidgetsBindingObserver {
  ReminderService._();

  static final ReminderService instance = ReminderService._();

  static const String _title = 'Time to read';
  static const String _noBookBody = 'Pick a book and read a page or two.';
  static const int _testId = 100;

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'daily_reading_reminder',
      'Daily reading reminder',
      channelDescription: 'A nudge to pick your book back up.',
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  /// True when the phone is not letting this app show notifications and the
  /// reader has tried to turn reminders on (or had them on).
  final ValueNotifier<bool> blocked = ValueNotifier(false);

  /// The text a reminder shows right now. The Reminders screen previews it.
  final ValueNotifier<String> body = ValueNotifier(_noBookBody);

  Future<void>? _starting;
  bool _ready = false;
  Timer? _debounce;
  Future<void> _queue = Future<void>.value();
  String? _lastSignature;

  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// The reminder text for the book read most recently. Books arrive most
  /// recently touched first.
  static String bodyFor(List<Book> books) {
    for (final book in books) {
      if (book.status != BookStatus.reading) continue;
      final title = book.title.trim();
      if (book.currentPage > 0) {
        return '$title, page ${book.currentPage}. Pick up where you left off.';
      }
      return 'Start $title today. Just a page or two.';
    }
    return _noBookBody;
  }

  /// Sets everything up and schedules what the saved settings ask for. Safe
  /// to call more than once.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    if (!isSupported) return;
    try {
      await ProfileStore.instance.load();
      await _initialize();
      _ready = true;
      ProfileStore.instance.reminders.addListener(_scheduleSync);
      BookRepository.instance.watchAll().listen(
        _onBooks,
        onError: (Object error) =>
            debugPrint('ReminderService: could not read books ($error)'),
      );
      WidgetsBinding.instance.addObserver(this);
      _scheduleSync();
    } catch (error) {
      debugPrint('ReminderService: could not start ($error)');
    }
  }

  Future<void> _initialize() async {
    tz_data.initializeTimeZones();
    await _refreshTimezone();
    final darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_stat_book'),
        iOS: darwin,
        macOS: darwin,
      ),
    );
  }

  /// Uses the phone's current time zone, so a reminder at 9:00 pm stays at
  /// 9:00 pm after travelling.
  ///
  /// When the phone's time zone can not be read, or has a name the time zone
  /// data does not know, a zone with the same offset from UTC as the phone
  /// right now is used instead. Without this the reminder would silently use
  /// UTC and ring at the wrong hour. The zone is checked again each time the
  /// app comes to the front.
  Future<void> _refreshTimezone() async {
    tz.Location? location;
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      location = tz.getLocation(info.identifier);
    } catch (error) {
      debugPrint('ReminderService: could not read the time zone ($error)');
    }
    location ??= _zoneMatchingThisPhone();
    if (location != null && location.name != tz.local.name) {
      tz.setLocalLocation(location);
    }
  }

  /// A time zone whose offset from UTC is the phone's offset right now,
  /// preferring one that also has the same short name, such as CET.
  static tz.Location? _zoneMatchingThisPhone() {
    final now = DateTime.now();
    final offset = now.timeZoneOffset;
    final name = now.timeZoneName;
    final millis = now.millisecondsSinceEpoch;
    tz.Location? sameOffset;
    for (final location in tz.timeZoneDatabase.locations.values) {
      final zone = location.timeZone(millis);
      if (zone.offset != offset) continue;
      if (zone.abbreviation == name) return location;
      sameOffset ??= location;
    }
    return sameOffset;
  }

  void _onBooks(List<Book> books) {
    body.value = bodyFor(books);
    _scheduleSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleSync();
  }

  /// Waits a moment so a burst of changes schedules once, and runs one
  /// schedule at a time.
  void _scheduleSync() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _queue = _queue.then((_) => _sync());
    });
  }

  Future<void> _sync() async {
    if (!_ready) return;
    final settings = ProfileStore.instance.reminders.value;
    try {
      if (!settings.enabled) {
        await _cancelScheduled();
        if (blocked.value) blocked.value = !await _areAllowed();
        return;
      }
      await _refreshTimezone();
      blocked.value = !await _areAllowed();

      final days = settings.weekdays.toList()..sort();
      final signature = '${settings.time.hour}:${settings.time.minute}|'
          '${days.join(',')}|${tz.local.name}|${body.value}';
      if (signature == _lastSignature) return;

      await _cancelScheduled();
      for (final weekday in days) {
        await _plugin.zonedSchedule(
          id: weekday,
          title: _title,
          body: body.value,
          scheduledDate: _nextOccurrence(weekday, settings.time),
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
      _lastSignature = signature;
    } catch (error) {
      debugPrint('ReminderService: could not schedule ($error)');
    }
  }

  /// The next time the given weekday reaches the given time of day.
  tz.TZDateTime _nextOccurrence(int weekday, TimeOfDay time) {
    final now = tz.TZDateTime.now(tz.local);
    for (var offset = 0; offset <= 7; offset++) {
      final candidate = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day + offset,
        time.hour,
        time.minute,
      );
      if (candidate.weekday == weekday && candidate.isAfter(now)) {
        return candidate;
      }
    }
    return now.add(const Duration(days: 1));
  }

  Future<void> _cancelScheduled() async {
    _lastSignature = null;
    for (var id = DateTime.monday; id <= DateTime.sunday; id++) {
      try {
        await _plugin.cancel(id: id);
      } catch (error) {
        debugPrint('ReminderService: could not cancel $id ($error)');
      }
    }
  }

  /// Removes every reminder. Used by Erase all data.
  Future<void> cancelAll() async {
    await start();
    if (!_ready) return;
    await _cancelScheduled();
    try {
      await _plugin.cancel(id: _testId);
    } catch (error) {
      debugPrint('ReminderService: could not cancel the test ($error)');
    }
  }

  /// Asks the phone for permission to show notifications. Returns whether
  /// they are allowed. Updates blocked, which the Reminders screen shows.
  Future<bool> requestPermission() async {
    await start();
    if (!_ready) return false;
    try {
      bool? granted;
      if (defaultTargetPlatform == TargetPlatform.android) {
        granted = await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        granted = await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: false, sound: true);
      } else if (defaultTargetPlatform == TargetPlatform.macOS) {
        granted = await _plugin
            .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: false, sound: true);
      }
      final allowed = granted ?? await _areAllowed();
      blocked.value = !allowed;
      return allowed;
    } catch (error) {
      debugPrint('ReminderService: permission request failed ($error)');
      return false;
    }
  }

  Future<bool> _areAllowed() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final enabled = await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled();
      return enabled ?? true;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.checkPermissions();
      return options?.isEnabled ?? true;
    }
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin>()
          ?.checkPermissions();
      return options?.isEnabled ?? true;
    }
    return true;
  }

  /// Opens the phone's notification settings for this app.
  Future<void> openSystemSettings() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.openAppNotificationSettings();
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.openAppNotificationSettings();
      } else if (defaultTargetPlatform == TargetPlatform.macOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin>()
            ?.openAppNotificationSettings();
      }
    } catch (error) {
      debugPrint('ReminderService: could not open settings ($error)');
    }
  }

  /// Shows a reminder right now, so the reader can see that it works.
  /// Returns false when the phone is blocking notifications.
  Future<bool> showTest() async {
    if (!await requestPermission()) return false;
    try {
      await _plugin.show(
        id: _testId,
        title: _title,
        body: body.value,
        notificationDetails: _details,
      );
      return true;
    } catch (error) {
      debugPrint('ReminderService: could not show the test ($error)');
      return false;
    }
  }
}
