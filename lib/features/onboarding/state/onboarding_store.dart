import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers how far the first run onboarding has gone: the intro pages and
/// the guided tour on the real app. Everything is saved on this device only.
///
/// Await OnboardingStore.instance.load in main before runApp, so the first
/// screen is chosen without a flash.
class OnboardingStore {
  OnboardingStore._();

  static final OnboardingStore instance = OnboardingStore._();

  static const String _introKey = 'onboarding.introDone';
  static const String _tourDoneKey = 'onboarding.tourDone';
  static const String _tourStepKey = 'onboarding.tourStep';
  static const String _tourBookKey = 'onboarding.tourBookId';

  /// True once the reader has been through the intro pages.
  final ValueNotifier<bool> introDone = ValueNotifier<bool>(false);

  /// True once the guided tour has ended, finished or skipped.
  final ValueNotifier<bool> tourDone = ValueNotifier<bool>(false);

  /// Index of the tour step the reader is on. Zero before the tour starts.
  int tourStep = 0;

  /// The book the tour works with. Null before it is chosen, and minus one
  /// when the library already had books, so the tour never touches them.
  int? tourBookId;

  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  Future<void>? _loading;

  /// Reads the saved values. Safe to call more than once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      introDone.value = await _prefs.getBool(_introKey) ?? false;
      tourDone.value = await _prefs.getBool(_tourDoneKey) ?? false;
      tourStep = await _prefs.getInt(_tourStepKey) ?? 0;
      tourBookId = await _prefs.getInt(_tourBookKey);
    } catch (error) {
      // Never trap the reader in onboarding because a read failed.
      debugPrint('OnboardingStore: could not read saved values ($error)');
      introDone.value = true;
      tourDone.value = true;
    }
  }

  /// Goes back to the very first launch without saving anything. Used by
  /// Erase all data, which clears every saved value itself.
  void resetToFirstRun() {
    tourStep = 0;
    tourBookId = null;
    tourDone.value = false;
    introDone.value = false;
  }

  /// Marks the intro pages as seen.
  Future<void> completeIntro() async {
    introDone.value = true;
    try {
      await _prefs.setBool(_introKey, true);
    } catch (error) {
      debugPrint('OnboardingStore: could not save the intro ($error)');
    }
  }

  /// Saves tour progress. Each value is optional, only the ones given change.
  Future<void> saveTour({int? step, int? bookId, bool? done}) async {
    if (step != null) tourStep = step;
    if (bookId != null) tourBookId = bookId;
    if (done != null) tourDone.value = done;
    try {
      if (step != null) await _prefs.setInt(_tourStepKey, step);
      if (bookId != null) await _prefs.setInt(_tourBookKey, bookId);
      if (done != null) await _prefs.setBool(_tourDoneKey, done);
    } catch (error) {
      debugPrint('OnboardingStore: could not save the tour ($error)');
    }
  }
}
