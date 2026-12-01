import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/home/state/home_tip_store.dart';
import '../../features/library/state/book_repository.dart';
import '../../features/onboarding/state/first_run_tour.dart';
import '../../features/onboarding/state/onboarding_store.dart';
import '../../features/profile/state/profile_store.dart';
import '../../features/profile/state/reminder_service.dart';
import '../../main.dart' show resetThemesToSystem;
import 'image_storage.dart';
import 'widget_sync.dart';

/// Erases everything the app has saved on this device and puts the app back
/// to how it is on a first launch.
///
/// That means the books and all progress, the database file itself, every
/// cover picture and the profile photo, the name and goal, the reminders, the
/// last backup date, the theme choices, the tips and the onboarding progress,
/// whatever the home screen widget keeps, and leftover temporary files such as
/// copies of backups that were shared. Backup files the reader saved or shared
/// somewhere else are out of reach and stay where they are.
class DataEraser {
  DataEraser._();

  /// Erases everything. Returns the names of anything that could not be
  /// removed, which is empty when all went well.
  ///
  /// The library goes first. When that fails nothing else is touched and the
  /// error is thrown, so the app never looks erased while the books are still
  /// there.
  static Future<List<String>> eraseEverything() async {
    await BookRepository.instance.eraseAll();

    final leftovers = <String>[];

    Future<void> step(String name, Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        debugPrint('DataEraser: could not remove $name ($error)');
        leftovers.add(name);
      }
    }

    await step('cover pictures', ImageStorage.deleteAll);
    await step('temporary files', _clearTemporaryFiles);
    await step('reminders', ReminderService.instance.cancelAll);

    // Put the screens back to their defaults without saving anything. Every
    // saved value is cleared in one go a little further down.
    resetThemesToSystem();
    await step('profile', ProfileStore.instance.resetToDefaults);
    HomeTipStore.instance.reset();
    FirstRunTour.instance.reset();

    await step('widget data', WidgetSync.eraseWidgetData);
    await step('saved settings', () => SharedPreferencesAsync().clear());

    // Last of all go back to the first launch screens.
    OnboardingStore.instance.resetToFirstRun();
    return leftovers;
  }

  /// Empties the temporary folder. It holds copies of backups made for
  /// sharing and pictures the photo picker left behind.
  static Future<void> _clearTemporaryFiles() async {
    final directory = await getTemporaryDirectory();
    if (!await directory.exists()) return;
    final items = await directory.list().toList();
    for (final item in items) {
      try {
        await item.delete(recursive: true);
      } catch (error) {
        debugPrint('DataEraser: could not delete a temporary file ($error)');
      }
    }
  }
}
