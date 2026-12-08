import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/app_info.dart';
import '../../../core/theme/app_fonts.dart';
import '../../../shared/widgets/field_decoration.dart';
import '../../profile/models/user_profile.dart';
import '../../profile/state/profile_store.dart';
import '../../profile/widgets/goal_stepper.dart';
import '../../profile/widgets/monogram_avatar.dart';

/// The four intro pages a new reader sees once: what the app is, what
/// happens to their data, what to call them and their yearly reading goal.
/// The guided tour on the real app starts right after.
class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key, required this.onFinished});

  /// Called with the name the reader typed, which may be empty.
  final Future<void> Function(String name) onFinished;

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  static const int _pageCount = 4;
  static const Duration _slide = Duration(milliseconds: 420);

  final PageController _pages = PageController();
  final TextEditingController _name = TextEditingController();

  int _index = 0;
  int _goal = UserProfile.defaultGoal;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prefill());
  }

  @override
  void dispose() {
    _pages.dispose();
    _name.dispose();
    super.dispose();
  }

  /// A reader who already has a name or a goal keeps them. A new reader
  /// starts with an empty name and the default goal.
  Future<void> _prefill() async {
    try {
      final store = ProfileStore.instance;
      await store.load();
      final saved = store.profile.value;
      if (!mounted) return;
      setState(() => _goal = saved.yearlyGoal);
      if (saved.name == UserProfile.defaultName || _name.text.isNotEmpty) {
        return;
      }
      _name.text = saved.name;
    } catch (error) {
      debugPrint('IntroScreen: could not read the saved profile ($error)');
    }
  }

  Future<void> _next() async {
    if (_busy) return;
    if (_index < _pageCount - 1) {
      FocusScope.of(context).unfocus();
      await _pages.nextPage(duration: _slide, curve: Curves.easeOutCubic);
      return;
    }
    await _finish();
  }

  void _back() {
    if (_busy || _index == 0) return;
    FocusScope.of(context).unfocus();
    unawaited(_pages.previousPage(duration: _slide, curve: Curves.easeOutCubic));
  }

  Future<void> _finish() async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final store = ProfileStore.instance;
      await store.load();
      store.profile.value = store.profile.value.copyWith(yearlyGoal: _goal);
      await widget.onFinished(_name.text.trim());
    } catch (error) {
      debugPrint('IntroScreen: could not finish ($error)');
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      physics: const NeverScrollableScrollPhysics(),
                      onPageChanged: (value) => setState(() => _index = value),
                      children: [
                        _welcomePage(context),
                        _dataPage(context),
                        _namePage(context),
                        _goalPage(context),
                      ],
                    ),
                  ),
                  _buildBottomBar(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = switch (_index) {
      0 => 'Get started',
      1 => 'I understand',
      2 => 'Next',
      _ => 'Start',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < _pageCount; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _index ? 22 : 7,
                  height: 7,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: i == _index ? colors.primary : colors.outlineVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _next,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(label),
          ),
          SizedBox(
            height: 48,
            child: _index > 0
                ? TextButton(
                    onPressed: _busy ? null : _back,
                    child: const Text('Back'),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  /// Centers a page and lets it scroll on small screens or large text.
  Widget _scrollPage(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 16, 28, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0.0, constraints.maxHeight - 32),
            ),
            child: Center(child: child),
          ),
        );
      },
    );
  }

  Widget _welcomePage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _scrollPage(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Reveal(
            delay: Duration.zero,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                'assets/images/app_logo.png',
                width: 96,
                height: 96,
                filterQuality: FilterQuality.high,
                semanticLabel: kAppName,
              ),
            ),
          ),
          const SizedBox(height: 28),
          _Reveal(
            delay: const Duration(milliseconds: 120),
            child: Text(
              kAppName,
              textAlign: TextAlign.center,
              style: AppFonts.serifStyle(
                size: 36,
                height: 1.2,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _Reveal(
            delay: const Duration(milliseconds: 200),
            child: Text(
              'A quiet place to keep track of what you read, and where you '
              'stopped.',
              textAlign: TextAlign.center,
              style: textTheme.bodyLarge?.copyWith(
                fontSize: 16,
                height: 1.45,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 32),
          const _Reveal(
            delay: Duration(milliseconds: 320),
            child: _FeatureLine(
              icon: Icons.add_circle_outline,
              text: 'Add the books you read',
            ),
          ),
          const SizedBox(height: 14),
          const _Reveal(
            delay: Duration(milliseconds: 400),
            child: _FeatureLine(
              icon: Icons.bookmark_border,
              text: 'Note the page you reached',
            ),
          ),
          const SizedBox(height: 14),
          const _Reveal(
            delay: Duration(milliseconds: 480),
            child: _FeatureLine(
              icon: Icons.menu_book_outlined,
              text: 'Pick up right where you left off',
            ),
          ),
        ],
      ),
    );
  }

  Widget _dataPage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _scrollPage(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Reveal(
            delay: Duration.zero,
            child: Text(
              'Your books stay here',
              style: AppFonts.serifStyle(
                size: 32,
                height: 1.2,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _Reveal(
            delay: const Duration(milliseconds: 80),
            child: Text(
              'Please read this part. It is short.',
              style: textTheme.bodyLarge?.copyWith(
                fontSize: 16,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 28),
          const _Reveal(
            delay: Duration(milliseconds: 160),
            child: _InfoRow(
              icon: Icons.lock_outline,
              title: 'Only on this device',
              text: 'No account, no cloud. The app never sends your books '
                  'anywhere.',
            ),
          ),
          const SizedBox(height: 22),
          const _Reveal(
            delay: Duration(milliseconds: 260),
            child: _InfoRow(
              icon: Icons.delete_outline,
              title: 'Deleting is forever',
              text: 'If you delete a book, erase your data, uninstall the '
                  'app or clear its storage, your books are gone. There is '
                  'no undo.',
            ),
          ),
          const SizedBox(height: 22),
          const _Reveal(
            delay: Duration(milliseconds: 360),
            child: _InfoRow(
              icon: Icons.download_outlined,
              title: 'You decide when to back up',
              text: 'The app never backs your books up by itself. Make a '
                  'backup only when you want one: Profile, then Data & '
                  'backup. Backups do not include cover photos.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _namePage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _scrollPage(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Reveal(
            delay: Duration.zero,
            child: ListenableBuilder(
              listenable: _name,
              builder: (context, _) => MonogramAvatar(
                size: 96,
                initial: UserProfile.initialFor(_name.text),
                photoPath: null,
              ),
            ),
          ),
          const SizedBox(height: 24),
          _Reveal(
            delay: const Duration(milliseconds: 80),
            child: Text(
              'What should we call you?',
              textAlign: TextAlign.center,
              style: AppFonts.serifStyle(
                size: 28,
                height: 1.2,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _Reveal(
            delay: const Duration(milliseconds: 140),
            child: Text(
              'Your name shows on your Profile. You can change it any time.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                height: 1.45,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 24),
          _Reveal(
            delay: const Duration(milliseconds: 220),
            child: TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              maxLength: 30,
              buildCounter: (
                context, {
                required currentLength,
                required isFocused,
                required maxLength,
              }) =>
                  null,
              onSubmitted: (_) => unawaited(_next()),
              decoration: appFieldDecoration(context, label: 'Your name'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _goalPage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final year = DateTime.now().year;

    return _scrollPage(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Reveal(
            delay: Duration.zero,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.primaryContainer,
              ),
              child: SizedBox(
                width: 96,
                height: 96,
                child: Icon(
                  Icons.flag_outlined,
                  size: 40,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          _Reveal(
            delay: const Duration(milliseconds: 80),
            child: Text(
              'Set a reading goal',
              textAlign: TextAlign.center,
              style: AppFonts.serifStyle(
                size: 28,
                height: 1.2,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _Reveal(
            delay: const Duration(milliseconds: 140),
            child: Text(
              'How many books would you like to finish in $year? You can '
              'change it any time on your Profile.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                height: 1.45,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 28),
          _Reveal(
            delay: const Duration(milliseconds: 220),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  GoalStepper(
                    large: true,
                    value: _goal,
                    onChanged: (value) => setState(() => _goal = value),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _goal == 1 ? 'book in $year' : 'books in $year',
                    style: textTheme.bodyLarge?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          _Reveal(
            delay: const Duration(milliseconds: 300),
            child: Text(
              'Tap to change by one. Hold to go faster.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fades and lifts its child into place after a short delay, so a page
/// arrives one piece at a time. Shows at once when the phone asks for less
/// motion.
class _Reveal extends StatefulWidget {
  const _Reveal({required this.delay, required this.child});

  final Duration delay;
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.06),
    end: Offset.zero,
  ).animate(_curve);

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _timer?.cancel();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// One short line with an icon, used on the welcome page.
class _FeatureLine extends StatelessWidget {
  const _FeatureLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: 270,
      child: Row(
        children: [
          Icon(icon, size: 22, color: colors.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              style: textTheme.bodyLarge?.copyWith(color: colors.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// An icon, a short heading and a few plain words, used on the data page.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primaryContainer,
          ),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 22, color: colors.onPrimaryContainer),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                text,
                style: textTheme.bodyMedium?.copyWith(
                  height: 1.45,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
