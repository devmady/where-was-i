import 'dart:io';
import 'dart:math' show Random, exp;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';

import '../../../core/database/app_database.dart' show Book;
import '../../../core/database/tables.dart' show BookStatus;
import '../../../core/date_labels.dart';
import '../../../core/theme/app_fonts.dart';
import '../../../core/theme/app_theme.dart' show AppTagColors;
import '../../../shared/state/image_storage.dart';
import '../../../shared/state/photo_recovery.dart';
import '../../../shared/widgets/dashed_border.dart';
import '../../../shared/widgets/field_decoration.dart';
import '../../../shared/widgets/segmented_choice.dart';
import '../../onboarding/widgets/tour_overlay.dart';
import '../models/book_extensions.dart';
import '../state/book_repository.dart';
import 'book_cover.dart' show decodeNear;

/// Opens the sheet for adding a book, or for editing one when editing is
/// given. Used from the Library header and from the Home long press.
///
/// recovered fills the sheet in again after Android closed the app while
/// the photo picker was open, see PhotoRecovery.
Future<void> showAddBookSheet(
  BuildContext context, {
  Book? editing,
  RecoveredPick? recovered,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (sheetContext) =>
        _AddBookSheet(editing: editing, recovered: recovered),
  );
}

class _AddBookSheet extends StatefulWidget {
  const _AddBookSheet({this.editing, this.recovered});

  final Book? editing;
  final RecoveredPick? recovered;

  @override
  State<_AddBookSheet> createState() => _AddBookSheetState();
}

class _AddBookSheetState extends State<_AddBookSheet> {
  // How long to wait before the keyboard comes up. The sheet takes about a
  // quarter of a second to slide in, so this leaves a calm pause after it has
  // settled instead of the keyboard rising while the sheet is still moving.
  static const Duration _keyboardDelay = Duration(milliseconds: 500);

  final FocusNode _titleFocus = FocusNode();

  late final TextEditingController _title;
  late final TextEditingController _author;
  late final TextEditingController _total;
  late final TextEditingController _current;

  BookStatus _status = BookStatus.reading;
  bool _expanded = false;
  DateTime _finishedOn = DateTime.now();
  int? _tag;
  String? _coverPath;
  bool _pickingPhoto = false;

  /// The cover the book had when the sheet opened. It is only deleted once
  /// the change is saved, so closing the sheet always keeps it.
  String? _originalCoverPath;

  /// True from the first tap on the main button until the sheet closes, so a
  /// second tap can never add the book twice.
  bool _busy = false;

  /// True once the book has been saved. A photo picked in this sheet that
  /// was not saved is deleted when the sheet closes.
  bool _saved = false;

  String? _titleError;
  String? _totalError;
  String? _currentError;

  bool get _editing => widget.editing != null;
  bool get _showsCurrent => !_editing && _status == BookStatus.reading;
  bool get _showsFinishedDate => !_editing && _status == BookStatus.finished;

  @override
  void initState() {
    super.initState();
    final book = widget.editing;
    _title = TextEditingController(text: book?.title ?? '');
    _author = TextEditingController(text: book?.author ?? '');
    _total = TextEditingController(text: book?.totalPages?.toString() ?? '');
    _current = TextEditingController();
    // A new book starts with a random color from the default tag colors, so
    // covers do not all look the same. The reader can pick another color or
    // choose No color. Editing keeps the color the book already has.
    _tag = book != null
        ? book.tagColor
        : Random().nextInt(AppTagColors.all.length);
    _coverPath = book?.coverPath;
    _originalCoverPath = book?.coverPath;

    final recovered = widget.recovered;
    if (recovered != null) {
      _restore(recovered);
    } else if (!_editing) {
      _openKeyboardLater();
    }
  }

  /// Puts back what the reader had typed before Android closed the app
  /// during a photo pick, with the photo they picked when it came back.
  void _restore(RecoveredPick recovered) {
    final draft = recovered.draft;
    _title.text = draft.title;
    _author.text = draft.author;
    _total.text = draft.totalPages;
    _current.text = draft.currentPage;
    if (!_editing) {
      _status = BookStatus.values
              .where((s) => s.name == draft.status)
              .firstOrNull ??
          _status;
      _finishedOn = draft.finishedOn ?? _finishedOn;
    }
    final tag = draft.tag;
    _tag = tag != null && tag >= 0 && tag < AppTagColors.all.length
        ? tag
        : null;
    _coverPath = recovered.photoPath ?? draft.photoPath ?? _originalCoverPath;
    // Show the cover section, so the photo is the first thing seen.
    _expanded = true;
  }

  /// What is typed right now, kept while the photo picker is open.
  PickDraft _draft() {
    final editing = widget.editing;
    return PickDraft(
      kind: editing == null ? PickKind.newBook : PickKind.editBook,
      savedAt: DateTime.now(),
      bookId: editing?.id,
      title: _title.text,
      author: _author.text,
      totalPages: _total.text,
      currentPage: _current.text,
      status: _status.name,
      tag: _tag,
      finishedOn: _finishedOn,
      photoPath: _coverPath,
    );
  }

  /// Brings up the keyboard on the title field a moment after the sheet has
  /// settled. It is skipped for a first time reader with an empty library, who
  /// gets the keyboard only by tapping a field, and when a field already has
  /// focus because the reader tapped one first.
  Future<void> _openKeyboardLater() async {
    try {
      final books = await BookRepository.instance.watchAll().first;
      if (books.isEmpty) return;
      await Future<void>.delayed(_keyboardDelay);
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null &&
          focused.mounted &&
          focused.findAncestorWidgetOfExactType<EditableText>() != null) {
        return;
      }
      _titleFocus.requestFocus();
    } catch (error) {
      debugPrint('AddBookSheet: could not open the keyboard ($error)');
    }
  }

  @override
  void dispose() {
    // Closed without saving: a photo picked here belongs to nothing.
    if (!_saved && _coverPath != _originalCoverPath) {
      ImageStorage.deleteIfExists(_coverPath);
    }
    _titleFocus.dispose();
    _title.dispose();
    _author.dispose();
    _total.dispose();
    _current.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() => _pickingPhoto = true);
    final path = await ImageStorage.pickAndSave(
      prefix: 'cover',
      draft: _draft(),
    );
    if (!mounted) {
      // The sheet closed while the picker was open.
      await ImageStorage.deleteIfExists(path);
      return;
    }
    setState(() => _pickingPhoto = false);
    if (path == null) return;
    final previous = _coverPath;
    setState(() => _coverPath = path);
    // A photo picked earlier in this sheet is replaced and can go. The cover
    // the book already had is kept until the change is saved.
    if (previous != null && previous != path && previous != _originalCoverPath) {
      await ImageStorage.deleteIfExists(previous);
    }
  }

  Future<void> _removePhoto() async {
    final previous = _coverPath;
    setState(() => _coverPath = null);
    if (previous != _originalCoverPath) {
      await ImageStorage.deleteIfExists(previous);
    }
  }

  /// Asks before adding a book that is already in the library.
  Future<bool> _confirmDuplicate(String title) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Already in your library'),
        content: Text('$title is already in your library. Add it again?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Add again'),
          ),
        ],
      ),
    );
    return answer == true;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _finishedOn,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) setState(() => _finishedOn = picked);
  }

  Future<void> _submit() async {
    if (_busy) return;

    final title = _title.text.trim();
    final total = int.tryParse(_total.text.trim());
    final current = int.tryParse(_current.text.trim()) ?? 0;
    final editing = widget.editing;
    // A finished book stays on its last page whatever the total, so only a
    // book still in progress needs its page to fit.
    final editingInProgress =
        editing != null && editing.status != BookStatus.finished;

    String? titleError;
    String? totalError;
    String? currentError;

    if (title.isEmpty) titleError = 'Add a title.';
    if (total != null && total < 1) {
      totalError = 'Total pages must be at least 1.';
    } else if (total != null &&
        editingInProgress &&
        total < editing.currentPage) {
      totalError = 'Your current page is ${editing.currentPage}.';
    } else if (total != null && _showsCurrent && current > total) {
      currentError = 'Past the last page.';
    }

    if (titleError != null || totalError != null || currentError != null) {
      setState(() {
        _titleError = titleError;
        _totalError = totalError;
        _currentError = currentError;
      });
      return;
    }

    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repository = BookRepository.instance;

    try {
      if (editing == null &&
          await repository.hasSimilarBook(title: title, author: _author.text)) {
        if (!mounted) return;
        if (!await _confirmDuplicate(title)) {
          if (mounted) setState(() => _busy = false);
          return;
        }
      }

      if (editing != null) {
        await repository.updateDetails(
          editing.id,
          title: title,
          author: _author.text,
          totalPages: total,
          tagColor: _tag,
          coverPath: _coverPath,
        );
      } else {
        await repository.addBook(
          title: title,
          author: _author.text,
          totalPages: total,
          currentPage: _showsCurrent ? current : 0,
          status: _status,
          finishedAt: _status == BookStatus.finished ? _finishedOn : null,
          coverPath: _coverPath,
          tagColor: _tag,
        );
      }
    } catch (error) {
      debugPrint('AddBookSheet: could not save the book ($error)');
      if (mounted) setState(() => _busy = false);
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not save the book. Please try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    _saved = true;
    if (_coverPath != _originalCoverPath) {
      await ImageStorage.deleteIfExists(_originalCoverPath);
    }
    if (!mounted) return;
    navigator.pop();
  }

  Widget _numberField(
    TextEditingController controller,
    String label,
    String? error,
  ) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      maxLength: 6,
      textInputAction: TextInputAction.next,
      onChanged: (_) {
        if (_totalError != null || _currentError != null) {
          setState(() {
            _totalError = null;
            _currentError = null;
          });
        }
      },
      decoration: appFieldDecoration(context, label: label, error: error),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return _KeyboardRiser(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _editing ? 'Edit book' : 'Add a book',
              style: AppFonts.serifStyle(
                size: 26,
                height: 1.25,
                color: colors.onSurface,
              ),
            ),
            const TourSheetHint(),
            const SizedBox(height: 20),
            TextField(
              controller: _title,
              focusNode: _titleFocus,
              maxLength: 200,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: appFieldDecoration(
                context,
                label: 'Title',
                error: _titleError,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _author,
              maxLength: 120,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: appFieldDecoration(context, label: 'Author'),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _numberField(_total, 'Total pages', _totalError),
                ),
                if (_showsCurrent) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _numberField(
                      _current,
                      'Current page',
                      _currentError,
                    ),
                  ),
                ],
              ],
            ),
            if (!_editing) ...[
              const SizedBox(height: 16),
              SegmentedChoice<BookStatus>(
                value: _status,
                onChanged: (status) => setState(() => _status = status),
                options: const <SegmentOption<BookStatus>>[
                  SegmentOption(value: BookStatus.reading, label: 'Reading'),
                  SegmentOption(
                    value: BookStatus.wantToRead,
                    label: 'Want to read',
                  ),
                  SegmentOption(value: BookStatus.finished, label: 'Finished'),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_expanded ? 'Fewer details' : 'More details'),
                    const SizedBox(width: 6),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.topCenter,
              child: _expanded
                  ? _buildMoreDetails(context)
                  : const SizedBox(width: double.infinity),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(_editing ? 'Save changes' : 'Add book'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMoreDetails(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final path = _coverPath;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        if (_showsFinishedDate) ...[
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(14),
            child: InputDecorator(
              decoration: appFieldDecoration(
                context,
                label: 'Finished on',
                suffixIcon: const Icon(Icons.calendar_today_outlined, size: 20),
              ),
              child: Text(monthDayYearLabel(_finishedOn)),
            ),
          ),
          const SizedBox(height: 20),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DashedBorder(
              color: colors.outline,
              radius: 8,
              child: SizedBox(
                width: 72,
                height: 108,
                child: path == null
                    ? Icon(Icons.add, color: colors.onSurfaceVariant)
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image(
                          // Decode near the size shown, not the full photo.
                          image: decodeNear(
                            FileImage(File(path)),
                            108 * 1.5,
                            MediaQuery.devicePixelRatioOf(context),
                          ),
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) => Icon(
                            Icons.broken_image_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cover photo',
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pick an image from this device. Without one, a colored '
                    'cover is made from the title.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickingPhoto ? null : _pickPhoto,
                        icon: _pickingPhoto
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.image_outlined, size: 18),
                        label: Text(
                          _pickingPhoto ? 'Choosing...' : 'Choose photo',
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.onSurface,
                          side: BorderSide(color: colors.outline),
                          shape: const StadiumBorder(),
                        ),
                      ),
                      if (path != null)
                        TextButton(
                          onPressed: _removePhoto,
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Color tag',
          style: textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w500,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Also colors the cover when there is no photo.',
          style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Swatch(
              label: 'No color',
              color: null,
              selected: _tag == null,
              onTap: () => setState(() => _tag = null),
            ),
            for (var i = 0; i < AppTagColors.all.length; i++)
              _Swatch(
                label: kTagColorNames[i],
                color: AppTagColors.all[i],
                selected: _tag == i,
                onTap: () => setState(() => _tag = i),
              ),
          ],
        ),
      ],
    );
  }
}

/// Keeps the space under the sheet equal to the keyboard, or to the system
/// navigation area when no keyboard is showing. The shown space follows the
/// reported keyboard height in one continuous glide that is never restarted.
/// Each frame it covers a fixed share of the distance still left, so a phone
/// that reports the keyboard height in one big jump gets a soft ease out, and
/// a phone that reports small steps while the keyboard rises is followed
/// closely with almost no trailing. The card therefore rises and falls
/// together with the keyboard in both cases.
class _KeyboardRiser extends StatefulWidget {
  const _KeyboardRiser({required this.child});

  final Widget child;

  @override
  State<_KeyboardRiser> createState() => _KeyboardRiserState();
}

class _KeyboardRiserState extends State<_KeyboardRiser>
    with SingleTickerProviderStateMixin {
  // Time constant of the glide in seconds. Smaller follows the keyboard more
  // tightly, larger feels softer.
  static const double _tau = 0.06;
  // Distance in logical pixels under which the glide snaps to the target.
  static const double _settle = 1;
  // Longest frame gap counted, so one dropped frame never makes a big leap.
  static const double _maxFrameGap = 0.05;

  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<double> _space = ValueNotifier<double>(0);

  bool _seeded = false;
  double _target = 0;
  Duration _last = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final system = MediaQuery.viewPaddingOf(context).bottom;
    final space = keyboard > system ? keyboard : system;

    if (!_seeded) {
      _seeded = true;
      _target = space;
      _space.value = space;
      return;
    }
    if (space == _target) return;

    _target = space;
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    var gap = (elapsed - _last).inMicroseconds / 1000000;
    _last = elapsed;
    if (gap > _maxFrameGap) gap = _maxFrameGap;

    final remaining = _target - _space.value;
    if (remaining.abs() <= _settle) {
      _space.value = _target;
      _ticker.stop();
      return;
    }
    final share = 1 - exp(-gap / _tau);
    _space.value = _space.value + remaining * share;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _space.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: _space,
      child: RepaintBoundary(child: widget.child),
      builder: (context, space, child) {
        return Padding(
          padding: EdgeInsets.only(bottom: space),
          child: child,
        );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? colors.onSurface : Colors.transparent,
                width: 2,
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: color == null
                    ? Border.all(color: colors.outline)
                    : null,
              ),
              child: Center(
                child: color == null
                    ? Icon(Icons.block, size: 20, color: colors.onSurfaceVariant)
                    : (selected
                        ? const Icon(Icons.check, size: 18, color: Colors.white)
                        : null),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
