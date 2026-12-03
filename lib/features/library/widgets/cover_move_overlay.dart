import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../../../core/database/app_database.dart' show Book;
import '../../../core/database/tables.dart' show BookStatus;
import 'book_cover.dart';

const double _bubbleSize = 68;
const double _coverBubbleSize = 44;
const double _bubbleGap = 14;
const double _labelHeight = 28;
const double _labelWidth = 140;
const double _hoverReach = 40;
const double _fingerLift = 30;

// How quickly the cover bubble catches up with the finger. Higher is snappier.
const double _followSpeed = 11;

/// Shows the cover of a held book turning into a small bubble, the two
/// category bubbles beside it, and the small bubble being pulled into the
/// category bubble it is dropped on. It lives in the app overlay so it can
/// draw over everything else, and it removes itself when it is done.
class CoverMoveSession {
  CoverMoveSession._(this._layer);

  final GlobalKey<_CoverMoveLayerState> _layer;

  /// Opens the bubbles around coverRect, given in screen coordinates. The
  /// book is moved by calling onMoved once the cover bubble has been taken in
  /// by a category bubble. onClosed runs when everything has faded away.
  static CoverMoveSession? start({
    required BuildContext context,
    required Book book,
    required Rect coverRect,
    required Offset pointer,
    required ValueChanged<BookStatus> onMoved,
    required VoidCallback onClosed,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return null;

    final layer = GlobalKey<_CoverMoveLayerState>();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) => _CoverMoveLayer(
        key: layer,
        book: book,
        coverRect: coverRect,
        pointer: pointer,
        onMoved: onMoved,
        onDone: () {
          entry.remove();
          entry.dispose();
          onClosed();
        },
      ),
    );
    overlay.insert(entry);
    return CoverMoveSession._(layer);
  }

  /// The finger moved while holding.
  void update(Offset pointer) => _layer.currentState?.update(pointer);

  /// The finger lifted.
  void release() => _layer.currentState?.release();

  /// The hold was interrupted. The bubble turns back into the cover.
  void cancel() => _layer.currentState?.cancel();
}

enum _Phase { dragging, sucking, returning }

class _CoverMoveLayer extends StatefulWidget {
  const _CoverMoveLayer({
    super.key,
    required this.book,
    required this.coverRect,
    required this.pointer,
    required this.onMoved,
    required this.onDone,
  });

  final Book book;
  final Rect coverRect;
  final Offset pointer;
  final ValueChanged<BookStatus> onMoved;
  final VoidCallback onDone;

  @override
  State<_CoverMoveLayer> createState() => _CoverMoveLayerState();
}

class _CoverMoveLayerState extends State<_CoverMoveLayer>
    with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
    reverseDuration: const Duration(milliseconds: 320),
  );
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  late final List<BookStatus> _options = [
    for (final status in const [
      BookStatus.reading,
      BookStatus.wantToRead,
      BookStatus.finished,
    ])
      if (status != widget.book.status) status,
  ];

  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastTick = Duration.zero;

  late Offset _pointer = widget.pointer;

  // Where the cover bubble is while dragging. It trails the finger.
  late Offset _follow = widget.pointer + const Offset(0, -_fingerLift);
  BookStatus? _hovered;
  BookStatus? _target;
  Offset _releaseCenter = Offset.zero;
  _Phase _phase = _Phase.dragging;

  @override
  void initState() {
    super.initState();
    _intro.forward();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _intro.dispose();
    _settle.dispose();
    super.dispose();
  }

  /// How far the cover has turned into a bubble, 0 to 1.
  double get _morph => const Interval(
        0,
        0.65,
        curve: Curves.easeInOutCubic,
      ).transform(_intro.value);

  /// How far the category bubbles have opened. Overshoots a little.
  double get _pop => const Interval(
        0.35,
        1,
        curve: Curves.easeOutBack,
      ).transform(_intro.value);

  Offset _dragCenter() => _follow;

  /// Moves the cover bubble a little closer to the finger on every frame, so
  /// it follows with a soft delay. The hover is checked on the bubble itself,
  /// because that is what the reader sees.
  void _onTick(Duration elapsed) {
    final seconds = ((elapsed - _lastTick).inMicroseconds / 1000000)
        .clamp(0.0, 0.05)
        .toDouble();
    _lastTick = elapsed;
    if (!mounted || _phase != _Phase.dragging) return;

    final goal = _pointer + const Offset(0, -_fingerLift);
    if ((goal - _follow).distance < 0.2) return;

    final next = Offset.lerp(
      _follow,
      goal,
      1 - math.exp(-_followSpeed * seconds),
    )!;
    setState(() {
      _follow = next;
      _hovered = _hit();
    });
  }

  Offset _coverCenter() =>
      Offset.lerp(widget.coverRect.center, _dragCenter(), _morph)!;

  /// Where the cover bubble is right now, including the pull into a category
  /// bubble after it is dropped.
  Offset _coverNow(List<Offset> centers) {
    final target = _target;
    if (_phase == _Phase.sucking && target != null) {
      final a = (_settle.value / 0.5).clamp(0.0, 1.0).toDouble();
      return Offset.lerp(
        _releaseCenter,
        centers[_options.indexOf(target)],
        Curves.easeInOutCubic.transform(a),
      )!;
    }
    return _coverCenter();
  }

  /// Centers of the two category bubbles, beside the cover on the side with
  /// more room.
  List<Offset> _centers() {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final rect = widget.coverRect;
    const radius = _bubbleSize / 2;
    const spread = radius + 14;
    const reach = spread + radius + 8 + _labelHeight;

    final onRight = rect.center.dx < size.width / 2;
    final x = (onRight
            ? rect.right + _bubbleGap + radius
            : rect.left - _bubbleGap - radius)
        .clamp(radius + 8, size.width - radius - 8)
        .toDouble();

    final low = pad.top + 8 + reach;
    final high = size.height - pad.bottom - 8 - reach;
    final middle = high >= low
        ? rect.center.dy.clamp(low, high).toDouble()
        : size.height / 2;

    return [Offset(x, middle - spread), Offset(x, middle + spread)];
  }

  BookStatus? _hit() {
    if (_intro.value < 0.9) return null;
    final centers = _centers();
    final cover = _coverCenter();
    for (var i = 0; i < _options.length; i++) {
      if ((cover - centers[i]).distance <= _hoverReach) return _options[i];
    }
    return null;
  }

  void update(Offset pointer) {
    if (!mounted || _phase != _Phase.dragging) return;
    _pointer = pointer;
  }

  void release() {
    if (!mounted || _phase != _Phase.dragging) return;
    _releaseCenter = _coverCenter();
    final target = _hovered;
    if (target == null) {
      _returnHome();
    } else {
      _suckIn(target);
    }
  }

  void cancel() {
    if (!mounted || _phase != _Phase.dragging) return;
    _returnHome();
  }

  /// The bubble flies back and turns into the cover again.
  Future<void> _returnHome() async {
    setState(() {
      _phase = _Phase.returning;
      _hovered = null;
    });
    await _intro.reverse();
    if (mounted) widget.onDone();
  }

  /// The cover bubble is taken in by the category bubble. The book moves as
  /// soon as it is inside, while the bubble is still wobbling.
  Future<void> _suckIn(BookStatus target) async {
    setState(() {
      _phase = _Phase.sucking;
      _target = target;
    });
    await _settle.animateTo(0.6);
    if (!mounted) return;
    widget.onMoved(target);
    await _settle.forward();
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted) return;
    await _intro.reverse();
    if (mounted) widget.onDone();
  }

  static String _label(BookStatus status) => switch (status) {
        BookStatus.reading => 'Reading',
        BookStatus.wantToRead => 'Want to read',
        BookStatus.finished => 'Finished',
      };

  static IconData _icon(BookStatus status) => switch (status) {
        BookStatus.reading => Icons.menu_book_rounded,
        BookStatus.wantToRead => Icons.shelves,
        BookStatus.finished => Icons.book_rounded,
      };

  /// A thin bright rim and a soft highlight, so a bubble looks like soap.
  /// With no radius it is a circle.
  static Widget _sheen(double strength, BorderRadius? radius) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.55 * strength),
          width: 1.5,
        ),
        gradient: RadialGradient(
          center: const Alignment(-0.45, -0.55),
          radius: 0.9,
          colors: [
            Colors.white.withValues(alpha: 0.42 * strength),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0, 0.6],
        ),
      ),
    );
  }

  Widget _bubble(
    int index,
    List<Offset> centers,
    double pop,
    ColorScheme colors,
  ) {
    final status = _options[index];
    final center = centers[index];
    final isTarget = _phase == _Phase.sucking && _target == status;
    final active = _hovered == status || isTarget;
    final t = _settle.value;

    var scaleX = active ? 1.15 : 1.0;
    var scaleY = scaleX;
    var shell = active ? 0.95 : 0.88;
    var lean = Offset.zero;

    final toCover = _coverNow(centers) - center;
    final direction = toCover.distance == 0
        ? Offset.zero
        : toCover / toCover.distance;

    if (_hovered == status && _phase == _Phase.dragging) {
      lean = direction * 4;
    }
    if (isTarget) {
      final approach = (t / 0.5).clamp(0.0, 1.0).toDouble();
      final enter = ((t - 0.4) / 0.4).clamp(0.0, 1.0).toDouble();
      final settle = ((t - 0.6) / 0.4).clamp(0.0, 1.0).toDouble();
      final grow = 0.16 * math.sin(math.pi * (t / 0.7).clamp(0.0, 1.0));
      final jelly = 0.12 * math.exp(-5 * settle) * math.sin(20 * settle);
      scaleX = 1.15 + grow + jelly;
      scaleY = 1.15 + grow - jelly;
      shell = lerpDouble(0.95, 0.5, enter)!;
      lean = direction * (7 * math.sin(math.pi * approach));
    }

    final position = Offset.lerp(widget.coverRect.center, center, pop)!;

    return Positioned(
      left: position.dx - _bubbleSize / 2,
      top: position.dy - _bubbleSize / 2,
      width: _bubbleSize,
      height: _bubbleSize,
      child: Transform.scale(
        scale: pop.clamp(0.0, 1.3).toDouble(),
        child: Transform.translate(
          offset: lean,
          child: Transform.scale(
            scaleX: scaleX,
            scaleY: scaleY,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (active ? colors.primary : colors.surfaceContainerHighest)
                    .withValues(alpha: shell),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Icon(
                      _icon(status),
                      size: 30,
                      color: active ? colors.onPrimary : colors.onSurface,
                    ),
                  ),
                  _sheen(1, null),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The ring that spreads out from the category bubble when the cover bubble
  /// goes in.
  Widget _ripple(Offset center, double settle) {
    final radius = lerpDouble(_bubbleSize * 0.6, _bubbleSize * 1.1, settle)!;
    return Positioned(
      left: center.dx - radius,
      top: center.dy - radius,
      width: radius * 2,
      height: radius * 2,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.55 * (1 - settle)),
            width: 2,
          ),
        ),
      ),
    );
  }

  Widget _labelFor(
    int index,
    Offset center,
    ColorScheme colors,
    double width,
    double fade,
  ) {
    final status = _options[index];
    final show = _phase == _Phase.sucking && _target == status;
    final opacity = show
        ? ((_settle.value - 0.55) / 0.25).clamp(0.0, 1.0).toDouble() * fade
        : 0.0;
    final above = index == 0;
    final top = above
        ? center.dy - _bubbleSize / 2 - 8 - _labelHeight
        : center.dy + _bubbleSize / 2 + 8;
    final left = (center.dx - _labelWidth / 2)
        .clamp(8.0, math.max(8.0, width - _labelWidth - 8))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      width: _labelWidth,
      height: _labelHeight,
      child: Opacity(
        opacity: opacity,
        child: Center(
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.inverseSurface,
              shape: const StadiumBorder(),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Text(
                _label(status),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.onInverseSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The cover while it turns into a bubble: the same picture, squeezed from a
  /// rounded rectangle into a circle.
  Widget _coverBubble(
    Offset center,
    double morph,
    double scale,
    double opacity,
  ) {
    final rect = widget.coverRect;
    final width = lerpDouble(rect.width, _coverBubbleSize, morph)!;
    final height = lerpDouble(rect.height, _coverBubbleSize, morph)!;
    final radius = BorderRadius.circular(
      lerpDouble(rect.width * 0.075, _coverBubbleSize / 2, morph)!,
    );

    return Positioned(
      left: center.dx - width / 2,
      top: center.dy - height / 2,
      width: width,
      height: height,
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0).toDouble(),
        child: Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: radius,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: rect.width,
                      height: rect.height,
                      child: BookCover(book: widget.book),
                    ),
                  ),
                ),
                _sheen(morph, radius),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;

    return IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedBuilder(
          animation: Listenable.merge([_intro, _settle]),
          builder: (context, _) {
            final centers = _centers();
            final fade = Curves.easeOut.transform(_intro.value);
            final pop = _pop;
            final morph = _morph;
            final t = _settle.value;
            final sucking = _phase == _Phase.sucking && _target != null;
            final targetIndex = sucking ? _options.indexOf(_target!) : -1;

            var coverScale = 1.0;
            var coverOpacity = 1.0;
            var coverBelow = false;
            if (sucking) {
              final enter = ((t - 0.4) / 0.4).clamp(0.0, 1.0).toDouble();
              coverScale = 1 - 0.5 * enter;
              coverOpacity = 1 - Curves.easeIn.transform(enter);
              coverBelow = t >= 0.5;
            }

            final cover = _coverBubble(
              _coverNow(centers),
              morph,
              coverScale,
              coverOpacity,
            );
            final settle = ((t - 0.6) / 0.4).clamp(0.0, 1.0).toDouble();

            return Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.38 * fade),
                  ),
                ),
                for (var i = 0; i < _options.length; i++)
                  if (i != targetIndex) _bubble(i, centers, pop, colors),
                if (coverBelow) cover,
                if (targetIndex >= 0) _bubble(targetIndex, centers, pop, colors),
                if (!coverBelow) cover,
                if (sucking && settle > 0 && settle < 1)
                  _ripple(centers[targetIndex], settle),
                for (var i = 0; i < _options.length; i++)
                  _labelFor(i, centers[i], colors, width, fade),
              ],
            );
          },
        ),
      ),
    );
  }
}
