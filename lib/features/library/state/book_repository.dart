import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../../core/database/app_database.dart';
import '../../../core/database/tables.dart';
import '../../../shared/state/image_storage.dart';
import '../models/book_extensions.dart' show kTagColorNames;
import '../models/week_stats.dart';

/// Current shape of the backup JSON. Bump this if the exported fields ever
/// change in a way that breaks reading an older backup.
const int kBackupSchemaVersion = 1;

/// The highest page number the app accepts anywhere. Matches the six digits
/// the page fields allow.
const int kMaxPage = 999999;

/// A quick look at what's inside a backup file, without touching the
/// database. Used to show the reader what they're about to restore before
/// they confirm.
class BackupPreview {
  const BackupPreview({required this.bookCount, required this.exportedAt});

  final int bookCount;

  /// Null if the file is old enough not to have this field, or it could
  /// not be parsed.
  final DateTime? exportedAt;
}

/// Thrown when a file handed to importBackupJson is not a backup this app
/// can read. The message is written for the reader.
class BackupFormatException implements Exception {
  BackupFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A backup file that passed every check, ready to be written.
class _ParsedBackup {
  const _ParsedBackup({
    required this.books,
    required this.entries,
    required this.exportedAt,
  });

  final List<BooksCompanion> books;
  final List<ProgressEntriesCompanion> entries;
  final DateTime? exportedAt;
}

/// Everything the UI does with books. Screens call this instead of touching
/// the database directly, so rules (like logging progress) live in one place.
///
/// The rules:
/// - A page is always between 0 and the total, when the total is known.
/// - Saving the last page finishes a reading book. Nothing else changes the
///   status of a book behind the reader's back.
/// - Moving a book between shelves keeps the page it is on.
class BookRepository {
  BookRepository(this._db);

  static BookRepository? _instance;

  /// App-wide instance (no dependency-injection package yet). The database
  /// opens the first time this is read.
  static BookRepository get instance =>
      _instance ??= BookRepository(AppDatabase());

  /// Lets tests run the app on an in-memory database.
  @visibleForTesting
  static set instance(BookRepository repository) => _instance = repository;

  final AppDatabase _db;

  /// Every book, most recently touched first. Emits again on any change.
  Stream<List<Book>> watchAll() {
    final query = _db.select(_db.books)
      ..orderBy([(b) => OrderingTerm.desc(b.updatedAt)]);
    return query.watch();
  }

  Stream<Book?> watchById(int id) {
    final query = _db.select(_db.books)..where((b) => b.id.equals(id));
    return query.watchSingleOrNull();
  }

  Future<Book?> _find(int id) {
    return (_db.select(_db.books)..where((b) => b.id.equals(id)))
        .getSingleOrNull();
  }

  /// True when a book with the same title and author (ignoring case and
  /// spaces at the ends) is already in the library. excludeId leaves out the
  /// book being edited.
  Future<bool> hasSimilarBook({
    required String title,
    String? author,
    int? excludeId,
  }) async {
    String norm(String? value) => (value ?? '').trim().toLowerCase();
    final wantedTitle = norm(title);
    final wantedAuthor = norm(author);
    final books = await _db.select(_db.books).get();
    return books.any(
      (b) =>
          b.id != excludeId &&
          norm(b.title) == wantedTitle &&
          norm(b.author) == wantedAuthor,
    );
  }

  /// Adds a book by hand (no online lookups, by design). Returns its id.
  ///
  /// finishedAt lets a reader backfill books they finished earlier; it
  /// defaults to now when status is finished. A reading book added on its
  /// last page is added as finished.
  ///
  /// Throws ArgumentError for an empty title or a total below 1. The add
  /// sheet checks both first, this only guards the database.
  Future<int> addBook({
    required String title,
    String? author,
    int? totalPages,
    int currentPage = 0,
    BookStatus status = BookStatus.reading,
    DateTime? finishedAt,
    String? coverPath,
    int? tagColor,
  }) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', 'must not be empty');
    }
    _checkTotal(totalPages);

    final now = DateTime.now();
    final cleanAuthor = author?.trim();
    var page = _clampPage(currentPage, totalPages);
    var finalStatus = status;
    if (status == BookStatus.reading &&
        totalPages != null &&
        page >= totalPages) {
      finalStatus = BookStatus.finished;
    }
    final finished = finalStatus == BookStatus.finished;
    if (finished) page = totalPages ?? page;
    if (finalStatus == BookStatus.wantToRead) page = 0;

    return _db.into(_db.books).insert(
          BooksCompanion.insert(
            title: cleanTitle,
            status: finalStatus,
            addedAt: now,
            updatedAt: now,
            author: Value(
              cleanAuthor == null || cleanAuthor.isEmpty ? null : cleanAuthor,
            ),
            totalPages: Value(totalPages),
            currentPage: Value(page),
            startedAt: Value(finalStatus == BookStatus.wantToRead ? null : now),
            finishedAt: Value(finished ? (finishedAt ?? now) : null),
            coverPath: Value(coverPath),
            tagColor: Value(_cleanTag(tagColor)),
          ),
        );
  }

  /// Records I'm on page page now: logs a progress entry and moves the
  /// book forward. A book that was only wanted becomes reading.
  ///
  /// at is when the page was reached. It is only given for a page set from the
  /// home screen widget, which is saved later than it happened. It defaults
  /// to now.
  ///
  /// Reaching the last page finishes the book on its own: the status becomes
  /// finished and the finish date is stamped. This needs the total page count,
  /// so a book without one is finished only by markFinished.
  ///
  /// Returns true when this update finished the book.
  Future<bool> updatePage(int bookId, int page, {DateTime? at}) {
    return _db.transaction(() async {
      final book = await _find(bookId);
      if (book == null) return false;

      final total = book.totalPages;
      final next = _clampPage(page, total);
      if (next == book.currentPage) return false;

      final now = at ?? DateTime.now();
      final startsNow = book.status == BookStatus.wantToRead;
      final reachedEnd = total != null && next >= total;
      final finishesNow = reachedEnd && book.status != BookStatus.finished;

      await _db.into(_db.progressEntries).insert(
            ProgressEntriesCompanion.insert(
              bookId: bookId,
              page: next,
              pagesAdded: next - book.currentPage,
              loggedAt: now,
            ),
          );
      await (_db.update(_db.books)..where((b) => b.id.equals(bookId))).write(
        BooksCompanion(
          currentPage: Value(next),
          updatedAt: Value(now),
          status: Value(
            finishesNow
                ? BookStatus.finished
                : (startsNow ? BookStatus.reading : book.status),
          ),
          startedAt: Value(
            book.startedAt ?? ((startsNow || finishesNow) ? now : null),
          ),
          finishedAt: Value(finishesNow ? now : book.finishedAt),
        ),
      );
      return finishesNow;
    });
  }

  /// I finished this book: jumps to the last page when the total is known
  /// (logging those pages), and stamps the finish date. Does nothing for a
  /// book that is already finished, so its finish date is kept.
  Future<void> markFinished(int bookId) {
    return _db.transaction(() async {
      final book = await _find(bookId);
      if (book == null || book.status == BookStatus.finished) return;

      final now = DateTime.now();
      final lastPage = book.totalPages ?? book.currentPage;

      if (lastPage != book.currentPage) {
        await _db.into(_db.progressEntries).insert(
              ProgressEntriesCompanion.insert(
                bookId: bookId,
                page: lastPage,
                pagesAdded: lastPage - book.currentPage,
                loggedAt: now,
              ),
            );
      }
      await (_db.update(_db.books)..where((b) => b.id.equals(bookId))).write(
        BooksCompanion(
          status: const Value(BookStatus.finished),
          currentPage: Value(lastPage),
          startedAt: Value(book.startedAt ?? now),
          finishedAt: Value(now),
          updatedAt: Value(now),
        ),
      );
    });
  }

  /// Moves a book to another shelf from the Library. Finished works like the
  /// finish button. Reading and want to read keep the page the book is on, so
  /// nothing the reader logged is lost, and clear the finish date. Reading
  /// stamps a start date when the book never had one.
  Future<void> moveToStatus(int bookId, BookStatus status) {
    if (status == BookStatus.finished) return markFinished(bookId);

    return _db.transaction(() async {
      final book = await _find(bookId);
      if (book == null || book.status == status) return;

      final now = DateTime.now();
      await (_db.update(_db.books)..where((b) => b.id.equals(bookId))).write(
        BooksCompanion(
          status: Value(status),
          startedAt: Value(
            status == BookStatus.reading
                ? (book.startedAt ?? now)
                : book.startedAt,
          ),
          finishedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );
    });
  }

  /// Pages read and days read for the current week, Monday to Sunday. Only
  /// forward progress counts, so a correction backwards never adds a day.
  ///
  /// Moves on to the new week by itself at midnight between Sunday and
  /// Monday, even when the app stays open.
  Stream<WeekStats> watchThisWeek() async* {
    while (true) {
      final now = DateTime.now();
      final start = weekStartOf(now);
      final next = DateTime(start.year, start.month, start.day + 7);
      // A second of slack so the next round lands safely in the new week.
      final untilNext = next.difference(now) + const Duration(seconds: 1);
      yield* _until(_weekStatsFrom(start), untilNext);
    }
  }

  /// Midnight on the Monday of the week that holds day.
  static DateTime weekStartOf(DateTime day) {
    return DateTime(
      day.year,
      day.month,
      day.day - (day.weekday - DateTime.monday),
    );
  }

  Stream<WeekStats> _weekStatsFrom(DateTime start) {
    final query = _db.select(_db.progressEntries)
      ..where((e) => e.loggedAt.isBiggerOrEqualValue(start));
    return query.watch().map((entries) {
      var pages = 0;
      final days = <int>{};
      for (final entry in entries) {
        if (entry.pagesAdded > 0) {
          pages += entry.pagesAdded;
          days.add(entry.loggedAt.weekday);
        }
      }
      return WeekStats(pages: pages, days: days);
    });
  }

  /// Passes on source until after has gone by, then ends.
  static Stream<T> _until<T>(Stream<T> source, Duration after) {
    final controller = StreamController<T>();
    StreamSubscription<T>? subscription;
    Timer? timer;
    controller.onListen = () {
      subscription = source.listen(
        controller.add,
        onError: controller.addError,
        onDone: () {
          timer?.cancel();
          controller.close();
        },
      );
      timer = Timer(after, () {
        subscription?.cancel();
        controller.close();
      });
    };
    controller.onCancel = () {
      timer?.cancel();
      return subscription?.cancel();
    };
    return controller.stream;
  }

  /// Recent page updates for one book, newest first.
  Stream<List<ProgressEntry>> watchEntries(int bookId, {int limit = 10}) {
    final query = _db.select(_db.progressEntries)
      ..where((e) => e.bookId.equals(bookId))
      ..orderBy([(e) => OrderingTerm.desc(e.loggedAt)])
      ..limit(limit);
    return query.watch();
  }

  /// Edits the details of a book without touching its reading progress.
  ///
  /// The total can not go below the page a reading or wanted book is on.
  /// A finished book stays on its last page, so its page follows the total.
  /// Throws ArgumentError when the title is empty or the total is not allowed.
  Future<void> updateDetails(
    int bookId, {
    required String title,
    String? author,
    int? totalPages,
    int? tagColor,
    String? coverPath,
  }) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', 'must not be empty');
    }
    _checkTotal(totalPages);
    final cleanAuthor = author?.trim();

    return _db.transaction(() async {
      final book = await _find(bookId);
      if (book == null) return;

      final finished = book.status == BookStatus.finished;
      if (!finished && totalPages != null && totalPages < book.currentPage) {
        throw ArgumentError.value(
          totalPages,
          'totalPages',
          'is below the current page ${book.currentPage}',
        );
      }

      await (_db.update(_db.books)..where((b) => b.id.equals(bookId))).write(
        BooksCompanion(
          title: Value(cleanTitle),
          author: Value(
            cleanAuthor == null || cleanAuthor.isEmpty ? null : cleanAuthor,
          ),
          totalPages: Value(totalPages),
          currentPage: Value(
            finished && totalPages != null ? totalPages : book.currentPage,
          ),
          tagColor: Value(_cleanTag(tagColor)),
          coverPath: Value(coverPath),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
  }

  /// Deletes a book, its progress entries and its cover picture.
  Future<void> deleteBook(int bookId) async {
    final cover = await _db.transaction(() async {
      final book = await _find(bookId);
      await (_db.delete(_db.progressEntries)
            ..where((e) => e.bookId.equals(bookId)))
          .go();
      await (_db.delete(_db.books)..where((b) => b.id.equals(bookId))).go();
      return book?.coverPath;
    });
    await ImageStorage.deleteIfExists(cover);
  }

  /// The cover picture of every book. Used to tidy the covers folder.
  Future<Set<String>> coverPaths() async {
    final books = await _db.select(_db.books).get();
    return {
      for (final b in books)
        if (b.coverPath != null && b.coverPath!.isNotEmpty) b.coverPath!,
    };
  }

  /// Deletes every book and all progress, then rewrites the database file so
  /// the deleted rows are gone from the file as well, not only from the
  /// tables. Used by Erase all data.
  Future<void> eraseAll() async {
    await _db.transaction(() async {
      await _db.delete(_db.progressEntries).go();
      await _db.delete(_db.books).go();
    });
    await _db.customStatement('VACUUM');
  }

  /// Serializes every book and every progress entry to a single JSON
  /// string. Cover images are not included; a restored book keeps its cover
  /// only when that picture is still on this device.
  Future<String> exportBackupJson() async {
    final books = await _db.select(_db.books).get();
    final entries = await _db.select(_db.progressEntries).get();

    final map = {
      'app': 'where-was-i',
      'schemaVersion': kBackupSchemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'books': [for (final b in books) _bookToJson(b)],
      'progressEntries': [for (final e in entries) _entryToJson(e)],
    };

    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Reads a backup file's metadata (how many books, when it was made)
  /// without changing anything in the database. Meant to be shown to the
  /// reader before importBackupJson actually runs, so a restore is never
  /// a total surprise.
  ///
  /// Checks the whole file, so a file that passes here also passes
  /// importBackupJson. Throws BackupFormatException otherwise.
  Future<BackupPreview> peekBackupJson(String jsonString) async {
    final parsed = _parseBackup(jsonString);
    return BackupPreview(
      bookCount: parsed.books.length,
      exportedAt: parsed.exportedAt,
    );
  }

  /// Reads a backup produced by exportBackupJson and replaces everything
  /// currently in the database with it. Existing books and progress are
  /// deleted first — this does not merge with what is already here.
  ///
  /// The whole file is checked before anything is touched. If any part of it
  /// is wrong, BackupFormatException is thrown and the library is left as
  /// it was. The replacement itself runs in one transaction, so it either
  /// happens completely or not at all.
  Future<void> importBackupJson(String jsonString) async {
    final parsed = _parseBackup(jsonString);

    // A cover picture only comes back when it is still on this device.
    final books = <BooksCompanion>[];
    for (final row in parsed.books) {
      final cover = row.coverPath.value;
      books.add(
        await ImageStorage.exists(cover)
            ? row
            : row.copyWith(coverPath: const Value(null)),
      );
    }

    await _db.transaction(() async {
      await _db.delete(_db.progressEntries).go();
      await _db.delete(_db.books).go();

      // Insert with the original ids preserved, so progressEntries.bookId
      // still points at the right book after restore.
      for (final row in books) {
        await _db.into(_db.books).insert(row);
      }
      for (final row in parsed.entries) {
        await _db.into(_db.progressEntries).insert(row);
      }
    });
  }

  Map<String, dynamic> _bookToJson(Book b) => {
        'id': b.id,
        'title': b.title,
        'author': b.author,
        'totalPages': b.totalPages,
        'currentPage': b.currentPage,
        'status': b.status.name,
        'addedAt': b.addedAt.toIso8601String(),
        'updatedAt': b.updatedAt.toIso8601String(),
        'startedAt': b.startedAt?.toIso8601String(),
        'finishedAt': b.finishedAt?.toIso8601String(),
        'coverPath': b.coverPath,
        'tagColor': b.tagColor,
      };

  Map<String, dynamic> _entryToJson(ProgressEntry e) => {
        'id': e.id,
        'bookId': e.bookId,
        'page': e.page,
        'pagesAdded': e.pagesAdded,
        'loggedAt': e.loggedAt.toIso8601String(),
      };

  // Reading a backup file.

  static const String _notABackup = 'That file is not a Where Was I? backup.';
  static const String _damaged =
      'That backup file is damaged, so nothing was restored.';

  _ParsedBackup _parseBackup(String jsonString) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonString);
    } catch (_) {
      throw BackupFormatException(_notABackup);
    }

    if (decoded is! Map<String, dynamic> || decoded['app'] != 'where-was-i') {
      throw BackupFormatException(_notABackup);
    }

    final version = decoded['schemaVersion'];
    if (version is! int || version < 1) {
      throw BackupFormatException(_damaged);
    }
    if (version > kBackupSchemaVersion) {
      throw BackupFormatException(
        'That backup was made by a newer version of Where Was I?. '
        'Update the app, then restore it.',
      );
    }

    final booksJson = decoded['books'];
    final entriesJson = decoded['progressEntries'];
    if (booksJson is! List || entriesJson is! List) {
      throw BackupFormatException(_damaged);
    }

    final exportedAtRaw = decoded['exportedAt'];
    final exportedAt =
        exportedAtRaw is String ? DateTime.tryParse(exportedAtRaw) : null;

    final bookIds = <int>{};
    final books = <BooksCompanion>[];
    for (final raw in booksJson) {
      final book = _bookFromJson(raw);
      if (!bookIds.add(book.id.value)) throw BackupFormatException(_damaged);
      books.add(book);
    }

    final entryIds = <int>{};
    final entries = <ProgressEntriesCompanion>[];
    for (final raw in entriesJson) {
      final entry = _entryFromJson(raw);
      if (!entryIds.add(entry.id.value) ||
          !bookIds.contains(entry.bookId.value)) {
        throw BackupFormatException(_damaged);
      }
      entries.add(entry);
    }

    return _ParsedBackup(books: books, entries: entries, exportedAt: exportedAt);
  }

  BooksCompanion _bookFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) throw BackupFormatException(_damaged);

    final id = raw['id'];
    final title = raw['title'];
    final author = raw['author'];
    final total = raw['totalPages'];
    final page = raw['currentPage'] ?? 0;
    final statusName = raw['status'];
    final cover = raw['coverPath'];
    final tag = raw['tagColor'];

    final status = BookStatus.values
        .where((s) => s.name == statusName)
        .firstOrNull;

    final valid = id is int &&
        id > 0 &&
        title is String &&
        title.trim().isNotEmpty &&
        (author == null || author is String) &&
        (total == null || (total is int && total >= 1 && total <= kMaxPage)) &&
        page is int &&
        page >= 0 &&
        page <= kMaxPage &&
        (total == null || page <= (total as int)) &&
        status != null &&
        (cover == null || cover is String) &&
        (tag == null || (tag is int && tag >= 0 && tag < kTagColorNames.length));
    if (!valid) throw BackupFormatException(_damaged);

    final addedAt = _requiredDate(raw['addedAt']);
    final updatedAt = _requiredDate(raw['updatedAt']);
    final startedAt = _optionalDate(raw['startedAt']);
    final finishedAt = _optionalDate(raw['finishedAt']);
    final cleanAuthor = (author as String?)?.trim();

    return BooksCompanion.insert(
      id: Value(id),
      title: title.trim(),
      author: Value(
        cleanAuthor == null || cleanAuthor.isEmpty ? null : cleanAuthor,
      ),
      totalPages: Value(total as int?),
      currentPage: Value(page),
      status: status,
      addedAt: addedAt,
      updatedAt: updatedAt,
      startedAt: Value(startedAt),
      finishedAt: Value(finishedAt),
      coverPath: Value(
        cover is String && cover.isNotEmpty ? cover : null,
      ),
      tagColor: Value(tag as int?),
    );
  }

  ProgressEntriesCompanion _entryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) throw BackupFormatException(_damaged);

    final id = raw['id'];
    final bookId = raw['bookId'];
    final page = raw['page'];
    final added = raw['pagesAdded'];

    final valid = id is int &&
        id > 0 &&
        bookId is int &&
        page is int &&
        page >= 0 &&
        page <= kMaxPage &&
        added is int &&
        added.abs() <= kMaxPage;
    if (!valid) throw BackupFormatException(_damaged);

    return ProgressEntriesCompanion.insert(
      id: Value(id),
      bookId: bookId,
      page: page,
      pagesAdded: added,
      loggedAt: _requiredDate(raw['loggedAt']),
    );
  }

  DateTime _requiredDate(Object? raw) {
    final date = raw is String ? DateTime.tryParse(raw) : null;
    if (date == null) throw BackupFormatException(_damaged);
    return date;
  }

  DateTime? _optionalDate(Object? raw) {
    if (raw == null) return null;
    return _requiredDate(raw);
  }

  // Small shared rules.

  static int _clampPage(int page, int? total) {
    final upper = total ?? kMaxPage;
    if (page < 0) return 0;
    return page > upper ? upper : page;
  }

  static void _checkTotal(int? total) {
    if (total != null && (total < 1 || total > kMaxPage)) {
      throw ArgumentError.value(total, 'totalPages', 'must be 1 to $kMaxPage');
    }
  }

  static int? _cleanTag(int? tag) {
    if (tag == null || tag < 0 || tag >= kTagColorNames.length) return null;
    return tag;
  }
}
