import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/app_shell.dart';
import '../../profile/state/profile_store.dart';
import '../state/first_run_tour.dart';
import '../state/onboarding_store.dart';
import 'intro_screen.dart';

/// Chooses what opens first. A new reader gets the intro pages, then the app
/// with the guided tour on top. Everyone else goes straight to the app.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate({super.key});

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  final OnboardingStore _store = OnboardingStore.instance;

  @override
  void initState() {
    super.initState();
    // A reader who finished the intro earlier carries on with the tour, or
    // with nothing at all when the tour is over.
    if (_store.introDone.value) unawaited(FirstRunTour.instance.start());
  }

  Future<void> _finishIntro(String name) async {
    final profileStore = ProfileStore.instance;
    await profileStore.load();
    if (name.isNotEmpty) {
      profileStore.profile.value =
          profileStore.profile.value.copyWith(name: name);
    }
    await _store.completeIntro();
    unawaited(FirstRunTour.instance.start());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _store.introDone,
      builder: (context, done, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: done
              ? const AppShell(key: ValueKey<String>('shell'))
              : IntroScreen(
                  key: const ValueKey<String>('intro'),
                  onFinished: _finishIntro,
                ),
        );
      },
    );
  }
}
