import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/database/tables.dart' show BookStatus;
import '../../../core/theme/app_fonts.dart';
import '../state/first_run_tour.dart';
import 'bubble_demo.dart';

/// Puts the tour overlay above the whole app, including pushed screens and
/// open sheets. Used once, in the MaterialApp builder.
class TourHost extends StatelessWidget {
  const TourHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        const Positioned.fill(child: TourOverlay()),
      ],
    );
  }
}

/// A small tip shown inside the add book sheet while the tour is on its first
/// step. It shows nothing at any other time.
class TourSheetHint extends StatelessWidget {
  const TourSheetHint({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TourStep?>(
      valueListenable: FirstRunTour.instance.current,
      builder: (context, step, _) {
        if (step != TourStep.addBook) return const SizedBox.shrink();
        final colors = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lightbulb_outline,
                    size: 20,
                    color: colors.onPrimaryContainer,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Just the title is enough. Total pages gives you a '
                      'progress bar. Leave Current page empty, you will '
                      'log a page in a moment.',
                      style: textTheme.bodyMedium?.copyWith(
                        height: 1.4,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _PromptMode { scrim, pill }

/// What the overlay shows for one moment of the tour.
class _Prompt {
  const _Prompt({
    required this.id,
    required this.body,
    this.title = '',
    this.mode = _PromptMode.scrim,
    this.target,
    this.bookId,
    this.circular = false,
    this.primaryLabel,
    this.showSkipTour = true,
    this.showSkipStep = true,
    this.showBubbleDemo = false,
  });

  /// Changes whenever the message changes, so the card can animate.
  final String id;
  final String title;
  final String body;
  final _PromptMode mode;
  final TourTarget? target;
  final int? bookId;
  final bool circular;
  final String? primaryLabel;
  final bool showSkipTour;
  final bool showSkipStep;

  /// Shows the little looping picture of the cover bubbles on the card.
  final bool showBubbleDemo;

  /// A prompt that points at something needs that something on screen.
  bool get needsTarget => mode == _PromptMode.scrim && target != null;
}

/// Draws the dimming with a hole around the real button, a pulsing ring, and
/// a card that explains the step. Taps inside the hole reach the real button,
/// taps anywhere else are caught, so the reader stays on the path.
class TourOverlay extends StatefulWidget {
  const TourOverlay({super.key});

  @override
  State<TourOverlay> createState() => _TourOverlayState();
}

class _TourOverlayState extends State<TourOverlay>
    with TickerProviderStateMixin {
  final FirstRunTour _tour = FirstRunTour.instance;

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final Ticker _poll = createTicker((_) => _recompute());
  late final Listenable _animations = Listenable.merge(<Listenable>[
    _morph,
    _pulse,
  ]);

  // While nothing is shown and no tour is running, no ticker, timer or
  // animation runs, so the overlay costs nothing.
  Timer? _idlePoll;

  _Prompt? _prompt;
  Rect? _targetRect;
  Rect? _fromRect;
  Size _screen = Size.zero;
  bool _keyboardUp = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _tour.changes.addListener(_onFactsChanged);
    SchedulerBinding.instance.addPostFrameCallback((_) => _recompute());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _pulse.value = 0.5;
      _morph.value = 1;
    }
    _syncMotion();
  }

  @override
  void dispose() {
    _tour.changes.removeListener(_onFactsChanged);
    _idlePoll?.cancel();
    _poll.dispose();
    _pulse.dispose();
    _morph.dispose();
    super.dispose();
  }

  /// Runs only what is needed right now. A ticker follows the highlighted
  /// thing every frame, a slow timer waits for the next thing to appear, and
  /// the ring pulses only while it is on screen.
  void _syncMotion() {
    final running = _tour.current.value != null;
    final following = running && _targetRect != null;

    if (following && !_poll.isActive) _poll.start();
    if (!following && _poll.isActive) _poll.stop();

    if (running && !following) {
      _idlePoll ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _recompute(),
      );
    } else {
      _idlePoll?.cancel();
      _idlePoll = null;
    }

    final pulsing = following && !_reduceMotion;
    if (pulsing && !_pulse.isAnimating) _pulse.repeat(reverse: true);
    if (!pulsing && _pulse.isAnimating) _pulse.stop();
  }

  void _onFactsChanged() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _recompute());
    } else {
      _recompute();
    }
  }

  /// Works out what to show and where, and rebuilds only when it changed.
  void _recompute() {
    if (!mounted) return;
    var prompt = _buildPrompt();
    Rect? rect;
    if (prompt != null && prompt.needsTarget) {
      rect = _tour.rectOf(prompt.target!, bookId: prompt.bookId);
      if (rect != null && !_isOnScreen(rect)) rect = null;
      if (rect == null) {
        // The thing to point at is not showing yet, so show nothing.
        prompt = null;
      } else {
        rect = rect.inflate(prompt.circular ? 5 : 8);
      }
    }

    final promptChanged =
        prompt?.id != _prompt?.id || prompt?.mode != _prompt?.mode;
    if (promptChanged || rect != _targetRect) {
      final previousHole = _displayHole();
      setState(() {
        if (promptChanged) {
          _fromRect = previousHole;
          if (_reduceMotion) {
            _morph.value = 1;
          } else {
            _morph.forward(from: 0);
          }
        }
        _prompt = prompt;
        _targetRect = rect;
      });
    }
    _syncMotion();
  }

  bool _isOnScreen(Rect rect) {
    if (_screen == Size.zero) return true;
    return rect.overlaps(Offset.zero & _screen);
  }

  /// The hole as it is drawn right now, gliding from the last one.
  Rect? _displayHole() {
    final to = _targetRect;
    if (to == null) return null;
    final from = _fromRect ?? to.inflate(48);
    final t = Curves.easeInOutCubic.transform(_morph.value);
    return Rect.lerp(from, to, t);
  }

  // What to say and where to point.

  _Prompt? _buildPrompt() {
    final step = _tour.current.value;
    if (step == null) return null;

    final routes = _tour.routes.value;
    final tab = _tour.tab.value;
    final book = _tour.tourBook;

    // The cover bubbles are open: keep out of the way and just remind.
    if (_tour.moveActive.value) {
      if (step != TourStep.moveBook) return null;
      final drop = book?.status == BookStatus.wantToRead
          ? 'Reading'
          : 'Want to read';
      return _Prompt(
        id: 'pill-move',
        mode: _PromptMode.pill,
        body: 'Drop the cover on $drop. Not on Finished, that would finish '
            'the book.',
      );
    }

    // A sheet or dialog is open.
    if (routes.modalOpen) {
      switch (step) {
        case TourStep.logPage:
          if (_keyboardUp) return null;
          return const _Prompt(
            id: 'pill-page',
            mode: _PromptMode.pill,
            body: 'Set the page you reached, then save.',
          );
        case TourStep.holdHome:
          return const _Prompt(
            id: 'pill-shortcut',
            mode: _PromptMode.pill,
            body: 'That is the shortcut. Add a book, or just close it.',
          );
        case TourStep.addBook:
        case TourStep.bubbleHow:
        case TourStep.moveBook:
        case TourStep.home:
        case TourStep.widget:
        case TourStep.backup:
        case TourStep.finish:
          // The add sheet carries its own tip. Anything else stays quiet.
          return null;
      }
    }

    // A full screen is open on top of the main screens.
    if (routes.pageDepth > 1) {
      if (step == TourStep.logPage) {
        final label = book?.status == BookStatus.wantToRead
            ? 'Start reading'
            : 'Update page';
        return _Prompt(
          id: 'log-page',
          title: 'Log your page',
          body: 'Tap $label and enter the page you reached.',
          target: TourTarget.detailAction,
          bookId: book?.id,
        );
      }
      if (step == TourStep.home) {
        return const _Prompt(
          id: 'back',
          title: 'Page saved',
          body: 'If you set total pages, the book finishes by itself on its '
              'last page. If not, tap I finished this book. Now tap the back '
              'arrow to carry on.',
          target: TourTarget.detailBack,
          circular: true,
          showSkipStep: false,
        );
      }
      return null;
    }

    // The three main screens are showing. First make sure the reader is on
    // the one the step needs.
    final needed = _neededTab(step);
    if (needed != null && tab != needed) return _goToTab(needed);

    switch (step) {
      case TourStep.addBook:
        return const _Prompt(
          id: 'add-book',
          title: 'Add your first book',
          body: 'Tap the plus button. A title is all you need to start.',
          target: TourTarget.libraryAdd,
          circular: true,
        );
      case TourStep.bubbleHow:
        return _Prompt(
          id: 'bubble-how',
          title: 'Move books with bubbles',
          body: 'Press and hold a cover for about a second and a half. Two '
              'bubbles pop up, one for each other shelf. Drag the cover onto '
              'a bubble and let go. Moving a book back to Reading or Want to '
              'read sets its page to 0.',
          primaryLabel: _tour.canTryMove ? 'Try it' : 'Next',
          showSkipStep: false,
          showBubbleDemo: true,
        );
      case TourStep.moveBook:
        final drop = book?.status == BookStatus.wantToRead
            ? 'Reading'
            : 'Want to read';
        return _Prompt(
          id: 'move-book',
          title: 'Move a book',
          body: 'Press and hold the cover for about a second and a half. '
              'Two bubbles pop up. Drop the cover on $drop. It is safe, this '
              'book is still on page 0.',
          target: TourTarget.cover,
          bookId: book?.id,
        );
      case TourStep.logPage:
        return _Prompt(
          id: 'open-book',
          title: 'Open your book',
          body: 'Tap the cover to see where you are in it.',
          target: TourTarget.cover,
          bookId: book?.id,
        );
      case TourStep.home:
        return const _Prompt(
          id: 'home',
          title: 'Meet Home',
          body: 'Home shows the book you are reading right now. Tap the Home '
              'icon.',
          target: TourTarget.navHome,
          circular: true,
        );
      case TourStep.holdHome:
        return const _Prompt(
          id: 'hold-home',
          title: 'A faster way to add a book',
          body: 'Press and hold the Home icon. The add a book sheet opens, '
              'and you can close it again.',
          target: TourTarget.navHome,
          circular: true,
        );
      case TourStep.widget:
        return const _Prompt(
          id: 'widget',
          title: 'Put it on your home screen',
          body: 'This button adds the Where Was I? widget to your home screen. '
              'Hold it for 3 seconds to switch the widget between light and '
              'dark. Pages you set on the widget show up here the next time '
              'you open the app.',
          target: TourTarget.libraryWidget,
          circular: true,
          primaryLabel: 'Next',
        );
      case TourStep.backup:
        return const _Prompt(
          id: 'backup',
          title: 'Back up when you want',
          body: 'The app never backs up by itself. Data & backup saves your '
              'books to one file, only when you tap it. Backups do not '
              'include cover photos.',
          target: TourTarget.profileBackup,
          primaryLabel: 'Got it',
        );
      case TourStep.finish:
        return const _Prompt(
          id: 'finish',
          title: 'You are all set',
          body: 'Hold a cover to move a book.\n'
              'Hold the Home icon to add a book fast.\n'
              'Back up from Profile, then Data & backup.\n\n'
              'Happy reading!',
          primaryLabel: 'Start reading',
          showSkipTour: false,
          showSkipStep: false,
        );
    }
  }

  /// The main screen a step needs, or null when any screen will do.
  int? _neededTab(TourStep step) {
    switch (step) {
      case TourStep.addBook:
      case TourStep.moveBook:
      case TourStep.logPage:
      case TourStep.widget:
        return 0;
      case TourStep.backup:
        return 2;
      case TourStep.bubbleHow:
      case TourStep.home:
      case TourStep.holdHome:
      case TourStep.finish:
        return null;
    }
  }

  _Prompt _goToTab(int tab) {
    if (tab == 2) {
      return const _Prompt(
        id: 'go-profile',
        title: 'Go to Profile',
        body: 'Your settings and backups are here. Tap the highlighted icon.',
        target: TourTarget.navProfile,
        circular: true,
      );
    }
    return const _Prompt(
      id: 'go-library',
      title: 'Go to Library',
      body: 'This is where your books live. Tap the highlighted icon.',
      target: TourTarget.navLibrary,
      circular: true,
    );
  }

  // Drawing.

  @override
  Widget build(BuildContext context) {
    _screen = MediaQuery.sizeOf(context);
    _keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;

    final prompt = _prompt;
    if (prompt == null) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: _animations,
      builder: (context, _) {
        if (prompt.mode == _PromptMode.pill) {
          return _buildPill(context, prompt);
        }
        return _buildScrim(context, prompt);
      },
    );
  }

  Widget _buildPill(BuildContext context, _Prompt prompt) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final top = MediaQuery.paddingOf(context).top + 10;

    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, top, 16, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              color: colors.inverseSurface,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text(
                  prompt.body,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onInverseSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScrim(BuildContext context, _Prompt prompt) {
    final colors = Theme.of(context).colorScheme;
    final hole = _displayHole();
    final rrect = hole == null
        ? null
        : RRect.fromRectAndRadius(
            hole,
            Radius.circular(prompt.circular ? hole.shortestSide / 2 : 16),
          );
    final cardAtTop = hole != null && hole.center.dy > _screen.height * 0.55;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: _HoleBlocker(
              hole: hole,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1),
                duration: const Duration(milliseconds: 260),
                builder: (context, fade, _) {
                  return CustomPaint(
                    size: Size.infinite,
                    painter: _ScrimPainter(
                      hole: rrect,
                      scrim: colors.scrim.withValues(alpha: 0.62 * fade),
                      ring: colors.primary,
                      pulse: _pulse.value,
                    ),
                  );
                },
              ),
            ),
          ),
          Positioned.fill(
            child: _buildCardLayer(context, prompt, hole == null, cardAtTop),
          ),
        ],
      ),
    );
  }

  Widget _buildCardLayer(
    BuildContext context,
    _Prompt prompt,
    bool centered,
    bool atTop,
  ) {
    final padding = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottomInset = keyboard > padding.bottom ? keyboard : padding.bottom;
    final room = _screen.height - padding.top - bottomInset - 24;
    final maxHeight = room < 220 ? 220.0 : room;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, padding.top + 12, 16, bottomInset + 12),
      child: AnimatedAlign(
        alignment: centered
            ? Alignment.center
            : (atTop ? Alignment.topCenter : Alignment.bottomCenter),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeInOutCubic,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.06),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            );
          },
          child: KeyedSubtree(
            key: ValueKey<String>(prompt.id),
            child: _buildCard(context, prompt, maxHeight),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context, _Prompt prompt, double maxHeight) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final plan = _tour.plan;
    final step = _tour.current.value;
    final index = step == null ? -1 : plan.indexOf(step);

    return Semantics(
      container: true,
      liveRegion: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: maxHeight),
        child: Material(
          color: colors.surface,
          elevation: 8,
          shadowColor: colors.shadow,
          borderRadius: BorderRadius.circular(22),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Dots(count: plan.length, index: index),
                if (prompt.showBubbleDemo)
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Center(child: BubbleDemo()),
                  ),
                const SizedBox(height: 14),
                Text(
                  prompt.title,
                  style: AppFonts.serifStyle(
                    size: 22,
                    height: 1.25,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  prompt.body,
                  style: textTheme.bodyMedium?.copyWith(
                    height: 1.45,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (prompt.showSkipTour)
                      TextButton(
                        onPressed: _tour.endTour,
                        child: const Text('Skip tour'),
                      ),
                    const Spacer(),
                    if (prompt.primaryLabel != null)
                      FilledButton(
                        onPressed: _tour.advance,
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          minimumSize: const Size(100, 44),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: Text(prompt.primaryLabel!),
                      )
                    else if (prompt.showSkipStep)
                      TextButton(
                        onPressed: _tour.advance,
                        child: const Text('Skip step'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The small row of dots on the card, one for each step of the tour.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Row(
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.only(right: 5),
            width: i == index ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              color: i <= index ? colors.primary : colors.outlineVariant,
            ),
          ),
      ],
    );
  }
}

/// Paints the dimming with a rounded hole, and a ring that pulses around it.
class _ScrimPainter extends CustomPainter {
  const _ScrimPainter({
    required this.hole,
    required this.scrim,
    required this.ring,
    required this.pulse,
  });

  final RRect? hole;
  final Color scrim;
  final Color ring;
  final double pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final cutout = hole;
    if (cutout != null) path.addRRect(cutout);
    canvas.drawPath(path, Paint()..color = scrim);

    if (cutout != null) {
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = ring.withValues(alpha: 0.9 - 0.7 * pulse);
      canvas.drawRRect(cutout.inflate(2 + 7 * pulse), ringPaint);
    }
  }

  @override
  bool shouldRepaint(_ScrimPainter oldDelegate) {
    return oldDelegate.hole != hole ||
        oldDelegate.scrim != scrim ||
        oldDelegate.ring != ring ||
        oldDelegate.pulse != pulse;
  }
}

/// Catches every touch except the ones inside the hole, which fall through to
/// the real app underneath.
class _HoleBlocker extends SingleChildRenderObjectWidget {
  const _HoleBlocker({required this.hole, super.child});

  final Rect? hole;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderHoleBlocker(hole);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHoleBlocker renderObject,
  ) {
    renderObject.hole = hole;
  }
}

class _RenderHoleBlocker extends RenderProxyBox {
  _RenderHoleBlocker(this.hole);

  Rect? hole;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    final cutout = hole;
    if (cutout != null && cutout.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
