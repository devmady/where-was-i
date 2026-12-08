import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_fonts.dart';
import '../models/user_profile.dart';

/// Minus and plus buttons around the yearly goal number. A tap moves the goal
/// by one book. Holding a button keeps moving it until the finger lifts.
/// Used on Edit profile and on the goal page of the intro.
class GoalStepper extends StatefulWidget {
  const GoalStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.large = false,
  });

  final int value;
  final ValueChanged<int> onChanged;

  /// Bigger buttons and number, for the intro page.
  final bool large;

  @override
  State<GoalStepper> createState() => _GoalStepperState();
}

class _GoalStepperState extends State<GoalStepper> {
  static const Duration _repeat = Duration(milliseconds: 80);

  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool _canStep(int delta) {
    final next = widget.value + delta;
    return next >= UserProfile.minGoal && next <= UserProfile.maxGoal;
  }

  void _step(int delta) {
    if (!_canStep(delta)) {
      _stopRepeat();
      return;
    }
    widget.onChanged(widget.value + delta);
  }

  void _startRepeat(int delta) {
    _timer?.cancel();
    _step(delta);
    _timer = Timer.periodic(_repeat, (_) => _step(delta));
  }

  void _stopRepeat() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final large = widget.large;
    final buttonSize = large ? 56.0 : 40.0;
    final style = IconButton.styleFrom(
      fixedSize: Size(buttonSize, buttonSize),
      side: BorderSide(color: colors.outline),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(
          label: 'Fewer books',
          icon: Icons.remove,
          delta: -1,
          iconSize: large ? 24 : 18,
          style: style,
        ),
        Semantics(
          label: 'Yearly reading goal',
          value: '${widget.value} books',
          child: ExcludeSemantics(
            child: SizedBox(
              width: large ? 104 : 44,
              child: Text(
                '${widget.value}',
                textAlign: TextAlign.center,
                style: AppFonts.serifStyle(
                  size: large ? 48 : 22,
                  height: 1.2,
                  color: colors.onSurface,
                ),
              ),
            ),
          ),
        ),
        _button(
          label: 'More books',
          icon: Icons.add,
          delta: 1,
          iconSize: large ? 24 : 18,
          style: style,
        ),
      ],
    );
  }

  Widget _button({
    required String label,
    required IconData icon,
    required int delta,
    required double iconSize,
    required ButtonStyle style,
  }) {
    final enabled = _canStep(delta);
    // No tooltip here: its own long press would fight the hold to repeat.
    return Semantics(
      label: label,
      child: GestureDetector(
        onLongPressStart: enabled ? (_) => _startRepeat(delta) : null,
        onLongPressEnd: (_) => _stopRepeat(),
        onLongPressCancel: _stopRepeat,
        child: IconButton.outlined(
          onPressed: enabled ? () => _step(delta) : null,
          icon: Icon(icon, size: iconSize),
          style: style,
        ),
      ),
    );
  }
}
