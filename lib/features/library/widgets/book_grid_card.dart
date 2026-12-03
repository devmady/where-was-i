import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/database/app_database.dart' show Book;
import '../../../core/database/tables.dart' show BookStatus;
import '../../../core/date_labels.dart';
import '../../onboarding/state/first_run_tour.dart';
import '../../onboarding/widgets/tour_anchor.dart';
import '../models/book_extensions.dart';
import 'book_cover.dart';
import 'cover_move_overlay.dart';
import 'progress_bar.dart';

/// One book in the library grid: the cover, and a single line about where
/// the reader is with it. Holding the cover opens two bubbles to move the
/// book to another category.
class BookGridCard extends StatefulWidget {
  const BookGridCard({
    super.key,
    required this.book,
    required this.onTap,
    this.onMove,
  });

  final Book book;
  final VoidCallback onTap;

  /// Called with the category the cover was dropped on. When null, holding the
  /// cover does nothing.
  final ValueChanged<BookStatus>? onMove;

  static String _statusText(Book book) {
    final fraction = book.progressFraction;
    return switch (book.status) {
      BookStatus.reading => fraction == null
          ? 'Reading, page ${book.currentPage}'
          : 'Reading, ${(fraction * 100).round()} percent',
      BookStatus.finished => 'Finished',
      BookStatus.wantToRead => 'Want to read',
    };
  }

  @override
  State<BookGridCard> createState() => _BookGridCardState();
}

class _BookGridCardState extends State<BookGridCard> {
  static const Duration _holdDuration = Duration(milliseconds: 1600);

  final GlobalKey _coverKey = GlobalKey();
  CoverMoveSession? _session;
  bool _lifted = false;
  bool _reportedMove = false;

  @override
  void dispose() {
    _session?.cancel();
    if (_reportedMove) FirstRunTour.instance.setMoveActive(false);
    super.dispose();
  }

  void _startMove(LongPressStartDetails details) {
    final onMove = widget.onMove;
    final box = _coverKey.currentContext?.findRenderObject();
    if (onMove == null || box is! RenderBox || !box.attached) return;

    final rect = box.localToGlobal(Offset.zero) & box.size;
    // The first run tour hides its dimming while the bubbles are open.
    _reportedMove = true;
    FirstRunTour.instance.setMoveActive(true);
    final session = CoverMoveSession.start(
      context: context,
      book: widget.book,
      coverRect: rect,
      pointer: details.globalPosition,
      onMoved: onMove,
      onClosed: () {
        _reportedMove = false;
        FirstRunTour.instance.setMoveActive(false);
        if (mounted) setState(() => _lifted = false);
      },
    );
    if (session == null) {
      _reportedMove = false;
      FirstRunTour.instance.setMoveActive(false);
      return;
    }

    _session = session;
    setState(() => _lifted = true);
  }

  void _endMove() {
    _session?.release();
    _session = null;
  }

  void _cancelMove() {
    _session?.cancel();
    _session = null;
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;

    return Semantics(
      button: true,
      onTap: widget.onTap,
      label: '${book.title}. ${BookGridCard._statusText(book)}',
      child: ExcludeSemantics(
        child: RawGestureDetector(
          gestures: widget.onMove == null
              ? const <Type, GestureRecognizerFactory>{}
              : <Type, GestureRecognizerFactory>{
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          LongPressGestureRecognizer>(
                    () => LongPressGestureRecognizer(
                      duration: _holdDuration,
                      postAcceptSlopTolerance: null,
                    ),
                    (recognizer) {
                      recognizer.onLongPressStart = _startMove;
                      recognizer.onLongPressMoveUpdate = (details) {
                        _session?.update(details.globalPosition);
                      };
                      recognizer.onLongPressEnd = (details) {
                        _endMove();
                      };
                      recognizer.onLongPressCancel = _cancelMove;
                    },
                  ),
                },
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TourAnchor(
                  target: TourTarget.cover,
                  bookId: book.id,
                  child: AnimatedOpacity(
                    opacity: _lifted ? 0.3 : 1,
                    duration: const Duration(milliseconds: 160),
                    child: BookCover(key: _coverKey, book: book),
                  ),
                ),
                const SizedBox(height: 8),
                _StatusLine(book: book),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        );

    switch (book.status) {
      case BookStatus.reading:
        final fraction = book.progressFraction;
        if (fraction == null) {
          return Text('page ${book.currentPage}', style: style);
        }
        return Row(
          children: [
            Expanded(child: ProgressBar(value: fraction)),
            const SizedBox(width: 6),
            Text('${(fraction * 100).round()}%', style: style),
          ],
        );
      case BookStatus.finished:
        final finishedAt = book.finishedAt;
        return Row(
          children: [
            Icon(Icons.check, size: 14, color: colors.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                finishedAt == null ? 'Finished' : monthYearLabel(finishedAt),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        );
      case BookStatus.wantToRead:
        return Text('Want to read', style: style);
    }
  }
}
