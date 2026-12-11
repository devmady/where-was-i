import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'core/app_info.dart';
import 'core/state/theme_mode_store.dart';
import 'core/state/widget_theme_store.dart';
import 'core/theme/app_theme.dart';
import 'features/onboarding/screens/onboarding_gate.dart';
import 'features/onboarding/state/first_run_tour.dart';
import 'features/onboarding/state/onboarding_store.dart';
import 'features/onboarding/widgets/tour_overlay.dart';
import 'features/profile/state/reminder_service.dart';
import 'shared/state/photo_recovery.dart';
import 'shared/state/storage_cleanup.dart';
import 'shared/state/widget_sync.dart';

/// Holds the current theme mode so it can be read and changed from
/// anywhere (e.g. the Profile screen's theme toggle) without a full
/// state management package. Defaults to following the OS setting.
final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(ThemeMode.system);

/// The theme chosen for the home screen widget. System means the widget
/// follows the app theme above, Light or Dark fixes it to that look.
final ValueNotifier<ThemeMode> widgetThemeNotifier = ValueNotifier(ThemeMode.system);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Each step catches its own errors, so one failing never leaves the reader
  // stuck on the splash screen. A step that fails keeps its defaults.
  await _step('theme', () async {
    themeModeNotifier.value = await ThemeModeStore.load();
  });
  themeModeNotifier.addListener(_saveThemeMode);
  await _step('widget theme', () async {
    widgetThemeNotifier.value = await WidgetThemeStore.load();
  });
  widgetThemeNotifier.addListener(_saveWidgetTheme);
  await _step('app info', AppInfo.load);
  await _step('onboarding', OnboardingStore.instance.load);
  await _step('widget sync', () async {
    WidgetSync.start(
      themeMode: themeModeNotifier,
      widgetThemeMode: widgetThemeNotifier,
    );
  });
  unawaited(ReminderService.instance.start());
  // Collects a photo pick that Android interrupted by closing the app. The
  // app shell reopens the sheet it was for.
  unawaited(PhotoRecovery.start());
  unawaited(StorageCleanup.removeUnusedPhotos());
  runApp(const WhereWasIApp());
}

Future<void> _step(String name, Future<void> Function() action) async {
  try {
    await action();
  } catch (error) {
    debugPrint('Startup: $name failed ($error)');
  }
}

void _saveThemeMode() {
  ThemeModeStore.save(themeModeNotifier.value);
}

void _saveWidgetTheme() {
  WidgetThemeStore.save(widgetThemeNotifier.value);
}

/// Puts both themes back to following the phone, without saving them. Used
/// by Erase all data, which clears every saved value itself.
void resetThemesToSystem() {
  themeModeNotifier.removeListener(_saveThemeMode);
  widgetThemeNotifier.removeListener(_saveWidgetTheme);
  themeModeNotifier.value = ThemeMode.system;
  widgetThemeNotifier.value = ThemeMode.system;
  themeModeNotifier.addListener(_saveThemeMode);
  widgetThemeNotifier.addListener(_saveWidgetTheme);
}

class WhereWasIApp extends StatelessWidget {
  const WhereWasIApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, _) {
        return MaterialApp(
          title: 'Where Was I?',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: themeMode,
          navigatorObservers: [FirstRunTour.instance.routeObserver],
          builder: (context, child) {
            return TourHost(child: child ?? const SizedBox.shrink());
          },
          home: const OnboardingGate(),
        );
      },
    );
  }
}
