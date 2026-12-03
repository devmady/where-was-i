import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A small looping picture of the cover bubbles. A finger presses and holds a
/// cover, two bubbles open beside it, and the cover is dragged onto one.
///
/// It draws only with the theme colors and touches no data. The hold takes
/// the same time as the real one. When the phone asks for less motion it
/// shows one still frame instead.
class BubbleDemo extends StatefulWidget {
  const BubbleDemo({super.key});

  @override
  State<BubbleDemo> createState() => _BubbleDemoState();
}

class _BubbleDemoState extends State<BubbleDemo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 6400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.4;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// How far along a part of the loop is, from zero to one.
  static double _part(
    double t,
    double from,
    double to, [
    Curve curve = Curves.easeInOut,
  ]) {
    if (t <= from) return 0;
    if (t >= to) return 1;
    return curve.transform((t - from) / (to - from));
  }

  static Widget _at(Offset center, Size size, Widget child) {
    return Positioned(
      left: center.dx - size.width / 2,
      top: center.dy - size.height / 2,
      width: size.width,
      height: size.height,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: 270,
        height: 140,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => _scene(context, _controller.value),
        ),
      ),
    );
  }

  Widget _scene(BuildContext context, double t) {
    final colors = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        );

    final press = _part(t, 0.02, 0.08);
    final hold = _part(t, 0.08, 0.33, Curves.linear);
    final open = _part(t, 0.33, 0.43, Curves.easeOutBack);
    final lift = _part(t, 0.33, 0.46);
    final drag = _part(t, 0.46, 0.72);
    final drop = _part(t, 0.72, 0.82);
    final fade = _part(t, 0.92, 1.0);

    const start = Offset(42, 70);
    const bubbleA = Offset(172, 36);
    const bubbleB = Offset(172, 106);

    final cover = Offset.lerp(start, bubbleA, drag)!;
    final coverScale = (1 + 0.08 * lift) * (1 - 0.7 * drop);
    final coverOpacity = 1 - 0.9 * drop;
    final bubbleOpacity = open.clamp(0.0, 1.0).toDouble();
    final pulse = 1 + 0.2 * math.sin(math.pi * drop);
    final ringOpacity = hold > 0 ? 1 - bubbleOpacity : 0.0;
    final fingerOpacity = press * (1 - drop);

    return Opacity(
      opacity: 1 - fade,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _at(
            start,
            const Size(76, 76),
            Opacity(
              opacity: ringOpacity,
              child: CircularProgressIndicator(
                value: hold,
                strokeWidth: 3,
                color: colors.primary,
                backgroundColor: colors.primary.withValues(alpha: 0.15),
              ),
            ),
          ),
          _at(
            bubbleA,
            const Size(46, 46),
            Opacity(
              opacity: bubbleOpacity,
              child: Transform.scale(
                scale: open * pulse,
                child: _Bubble(
                  icon: Icons.bookmark_border,
                  fill: Color.lerp(
                    colors.surfaceContainerHigh,
                    colors.primaryContainer,
                    drag,
                  )!,
                ),
              ),
            ),
          ),
          Positioned(
            left: bubbleA.dx + 32,
            top: bubbleA.dy - 8,
            child: Opacity(
              opacity: bubbleOpacity,
              child: Text('Want to read', style: labelStyle),
            ),
          ),
          _at(
            bubbleB,
            const Size(46, 46),
            Opacity(
              opacity: bubbleOpacity,
              child: Transform.scale(
                scale: open,
                child: _Bubble(
                  icon: Icons.check,
                  fill: colors.surfaceContainerHigh,
                ),
              ),
            ),
          ),
          Positioned(
            left: bubbleB.dx + 32,
            top: bubbleB.dy - 8,
            child: Opacity(
              opacity: bubbleOpacity,
              child: Text('Finished', style: labelStyle),
            ),
          ),
          _at(
            cover,
            const Size(46, 66),
            Opacity(
              opacity: coverOpacity,
              child: Transform.scale(
                scale: coverScale,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    Icons.menu_book_outlined,
                    size: 20,
                    color: colors.onPrimary,
                  ),
                ),
              ),
            ),
          ),
          _at(
            cover + const Offset(8, 14),
            const Size(26, 26),
            Opacity(
              opacity: fingerOpacity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.onSurface.withValues(alpha: 0.18),
                  border: Border.all(
                    color: colors.onSurface.withValues(alpha: 0.35),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One round bubble with an icon, as drawn in the demo.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.icon, required this.fill});

  final IconData icon;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Icon(icon, size: 22, color: colors.onSurface),
    );
  }
}
