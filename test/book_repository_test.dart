import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wherewasi/core/database/app_database.dart';
import 'package:wherewasi/core/database/tables.dart';
import 'package:wherewasi/features/library/state/book_repository.dart';

void main() {
  late AppDatabase db;
  late BookRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = BookRepository(db);
  });

  tearDown(() => db.close());

  Future<Book> book(int id) =>
      (db.select(db.books)..where((b) => b.id.equals(id))).getSingle();

  Future<List<ProgressEntry>> entries(int id) =>
      (db.select(db.progressEntries)..where((e) => e.bookId.equals(id))).get();

  group('addBook', () {
    test('trims the title and drops an empty author', () async {
      final id = await repo.addBook(title: '  Dune  ', author: '   ');
      final b = await book(id);
      expect(b.title, 'Dune');
      expect(b.author, isNull);
      expect(b.status, BookStatus.reading);
      expect(b.startedAt, isNotNull);
    });

    test('rejects an empty title and a total below 1', () async {
      expect(() => repo.addBook(title: '  '), throwsArgumentError);
      expect(() => repo.addBook(title: 'A', totalPages: 0), throwsArgumentError);
      expect(() => repo.addBook(title: 'A', totalPages: -5), throwsArgumentError);
    });

    test('keeps the page between 0 and the total', () async {
      final low = await repo.addBook(title: 'A', totalPages: 100, currentPage: -3);
      expect((await book(low)).currentPage, 0);
    });

    test('a reading book added on its last page is finished', () async {
      final id = await repo.addBook(title: 'A', totalPages: 100, currentPage: 100);
      final b = await book(id);
      expect(b.status, BookStatus.finished);
      expect(b.finishedAt, isNotNull);
    });

    test('a finished book sits on its last page', () async {
      final id = await repo.addBook(
        title: 'A',
        totalPages: 320,
        status: BookStatus.finished,
        finishedAt: DateTime(2024, 5, 1),
      );
      final b = await book(id);
      expect(b.currentPage, 320);
      expect(b.finishedAt, DateTime(2024, 5, 1));
    });

    test('a wanted book starts on page 0 with no start date', () async {
      final id = await repo.addBook(
        title: 'A',
        status: BookStatus.wantToRead,
        currentPage: 40,
      );
      final b = await book(id);
      expect(b.currentPage, 0);
      expect(b.startedAt, isNull);
    });
  });

  group('updatePage', () {
    test('moves the page and logs how many pages were added', () async {
      final id = await repo.addBook(title: 'A', totalPages: 300, currentPage: 10);
      final finished = await repo.updatePage(id, 40);
      expect(finished, isFalse);
      expect((await book(id)).currentPage, 40);
      final log = await entries(id);
      expect(log, hasLength(1));
      expect(log.single.page, 40);
      expect(log.single.pagesAdded, 30);
    });

    test('a page past the end becomes the last page and finishes the book',
        () async {
      final id = await repo.addBook(title: 'A', totalPages: 300, currentPage: 10);
      final finished = await repo.updatePage(id, 9999);
      expect(finished, isTrue);
      final b = await book(id);
      expect(b.currentPage, 300);
      expect(b.status, BookStatus.finished);
      expect(b.finishedAt, isNotNull);
    });

    test('a negative page becomes page 0', () async {
      final id = await repo.addBook(title: 'A', totalPages: 300, currentPage: 10);
      await repo.updatePage(id, -4);
      expect((await book(id)).currentPage, 0);
      expect((await entries(id)).single.pagesAdded, -10);
    });

    test('the same page changes nothing and logs nothing', () async {
      final id = await repo.addBook(title: 'A', totalPages: 300, currentPage: 10);
      await repo.updatePage(id, 10);
      expect(await entries(id), isEmpty);
    });

    test('a wanted book becomes reading', () async {
      final id = await repo.addBook(title: 'A', status: BookStatus.wantToRead);
      await repo.updatePage(id, 5);
      final b = await book(id);
      expect(b.status, BookStatus.reading);
      expect(b.startedAt, isNotNull);
    });

    test('a book without a total never finishes on its own', () async {
      final id = await repo.addBook(title: 'A');
      expect(await repo.updatePage(id, 5000), isFalse);
      expect((await book(id)).status, BookStatus.reading);
    });

    test('a missing book is ignored', () async {
      expect(await repo.updatePage(999, 5), isFalse);
    });
  });

  group('finishing and moving between shelves', () {
    test('markFinished jumps to the last page and logs it', () async {
      final id = await repo.addBook(title: 'A', totalPages: 200, currentPage: 50);
      await repo.markFinished(id);
      final b = await book(id);
      expect(b.status, BookStatus.finished);
      expect(b.currentPage, 200);
      expect((await entries(id)).single.pagesAdded, 150);
    });

    test('markFinished on a finished book keeps its finish date', () async {
      final id = await repo.addBook(
        title: 'A',
        totalPages: 200,
        status: BookStatus.finished,
        finishedAt: DateTime(2023, 1, 2),
      );
      await repo.markFinished(id);
      expect((await book(id)).finishedAt, DateTime(2023, 1, 2));
    });

    test('moving a finished book back to reading keeps its page', () async {
      final id = await repo.addBook(title: 'A', totalPages: 200, currentPage: 50);
      await repo.markFinished(id);
      await repo.moveToStatus(id, BookStatus.reading);
      final b = await book(id);
      expect(b.status, BookStatus.reading);
      expect(b.currentPage, 200);
      expect(b.finishedAt, isNull);
    });

    test('moving a reading book to want to read keeps its page', () async {
      final id = await repo.addBook(title: 'A', totalPages: 200, currentPage: 120);
      await repo.moveToStatus(id, BookStatus.wantToRead);
      final b = await book(id);
      expect(b.status, BookStatus.wantToRead);
      expect(b.currentPage, 120);
      // No page change, so nothing is logged.
      expect(await entries(id), isEmpty);
    });

    test('moving back and forth never inflates the week', () async {
      final id = await repo.addBook(title: 'A', totalPages: 400, currentPage: 400);
      await repo.moveToStatus(id, BookStatus.reading);
      await repo.markFinished(id);
      final week = await repo.watchThisWeek().first;
      expect(week.pages, 0);
    });

    test('a finished book follows a new total', () async {
      final id = await repo.addBook(title: 'A', totalPages: 200, currentPage: 50);
      await repo.markFinished(id);
      await repo.updateDetails(id, title: 'A', totalPages: 150);
      expect((await book(id)).currentPage, 150);
    });

    test('a reading book can not get a total below its page', () async {
      final id = await repo.addBook(title: 'A', totalPages: 200, currentPage: 50);
      expect(
        () => repo.updateDetails(id, title: 'A', totalPages: 40),
        throwsArgumentError,
      );
      expect((await book(id)).totalPages, 200);
    });
  });

  group('library', () {
    test('deleteBook removes the book and its history', () async {
      final id = await repo.addBook(title: 'A', totalPages: 100);
      await repo.updatePage(id, 10);
      await repo.deleteBook(id);
      expect(await db.select(db.books).get(), isEmpty);
      expect(await db.select(db.progressEntries).get(), isEmpty);
    });

    test('hasSimilarBook ignores case and spaces', () async {
      await repo.addBook(title: 'Dune', author: 'Frank Herbert');
      expect(
        await repo.hasSimilarBook(title: ' dune ', author: 'FRANK HERBERT'),
        isTrue,
      );
      expect(await repo.hasSimilarBook(title: 'Dune'), isFalse);
    });

    test('handles a large library', () async {
      for (var i = 0; i < 500; i++) {
        await repo.addBook(title: 'Book $i', totalPages: 300, currentPage: i % 300);
      }
      final all = await repo.watchAll().first;
      expect(all, hasLength(500));
    });

    test('the week counts forward pages only, from Monday', () async {
      final id = await repo.addBook(title: 'A', totalPages: 500);
      final monday = BookRepository.weekStartOf(DateTime.now());
      await repo.updatePage(id, 50, at: monday.subtract(const Duration(days: 1)));
      await repo.updatePage(id, 80, at: monday.add(const Duration(hours: 9)));
      await repo.updatePage(id, 70, at: monday.add(const Duration(hours: 10)));
      final week = await repo.watchThisWeek().first;
      expect(week.pages, 30);
      expect(week.days, {DateTime.monday});
    });
  });

  group('backup', () {
    Future<String> sampleBackup() async {
      final a = await repo.addBook(title: 'A', author: 'X', totalPages: 300);
      await repo.updatePage(a, 120);
      await repo.addBook(title: 'B', status: BookStatus.wantToRead);
      return repo.exportBackupJson();
    }

    test('a backup restores exactly what was saved', () async {
      final json = await sampleBackup();
      final before = await db.select(db.books).get();
      final entriesBefore = await db.select(db.progressEntries).get();

      await repo.eraseAll();
      expect(await db.select(db.books).get(), isEmpty);

      final preview = await repo.peekBackupJson(json);
      expect(preview.bookCount, 2);
      await repo.importBackupJson(json);

      expect(await db.select(db.books).get(), before);
      expect(await db.select(db.progressEntries).get(), entriesBefore);
    });

    test('restoring replaces the library instead of merging', () async {
      final json = await sampleBackup();
      await repo.addBook(title: 'Added later');
      await repo.importBackupJson(json);
      final titles = (await db.select(db.books).get()).map((b) => b.title);
      expect(titles, unorderedEquals(['A', 'B']));
    });

    Future<void> expectRejected(String json) async {
      final before = await db.select(db.books).get();
      await expectLater(
        repo.importBackupJson(json),
        throwsA(isA<BackupFormatException>()),
      );
      await expectLater(
        repo.peekBackupJson(json),
        throwsA(isA<BackupFormatException>()),
      );
      // A rejected file never touches the library.
      expect(await db.select(db.books).get(), before);
    }

    Map<String, dynamic> edit(String json) =>
        jsonDecode(json) as Map<String, dynamic>;

    test('rejects files that are not backups', () async {
      await sampleBackup();
      await expectRejected('not json at all');
      await expectRejected('[]');
      await expectRejected('{"app":"something-else"}');
    });

    test('rejects a backup from a newer version of the app', () async {
      final map = edit(await sampleBackup())..['schemaVersion'] = 99;
      await expectRejected(jsonEncode(map));
    });

    test('rejects a page past the end of the book', () async {
      final map = edit(await sampleBackup());
      (map['books'] as List).first['currentPage'] = 999;
      await expectRejected(jsonEncode(map));
    });

    test('rejects an unknown status, bad date or empty title', () async {
      final json = await sampleBackup();
      for (final change in <void Function(Map<String, dynamic>)>[
        (b) => b['status'] = 'abandoned',
        (b) => b['addedAt'] = 'yesterday',
        (b) => b['title'] = '   ',
        (b) => b['totalPages'] = 0,
        (b) => b['tagColor'] = 42,
        (b) => b['id'] = 'one',
      ]) {
        final map = edit(json);
        change((map['books'] as List).first as Map<String, dynamic>);
        await expectRejected(jsonEncode(map));
      }
    });

    test('rejects history for a book that is not in the file', () async {
      final map = edit(await sampleBackup());
      (map['progressEntries'] as List).first['bookId'] = 12345;
      await expectRejected(jsonEncode(map));
    });

    test('rejects two books with the same id', () async {
      final map = edit(await sampleBackup());
      final books = map['books'] as List;
      books.add(Map<String, dynamic>.from(books.first as Map));
      await expectRejected(jsonEncode(map));
    });

    test('drops a cover picture that is not on this device', () async {
      final map = edit(await sampleBackup());
      (map['books'] as List).first['coverPath'] = '/nowhere/cover.jpg';
      await repo.importBackupJson(jsonEncode(map));
      final covers = (await db.select(db.books).get()).map((b) => b.coverPath);
      expect(covers, everyElement(isNull));
    });
  });

  test('foreign keys are enforced', () async {
    await expectLater(
      db.into(db.progressEntries).insert(
            ProgressEntriesCompanion.insert(
              bookId: 999,
              page: 1,
              pagesAdded: 1,
              loggedAt: DateTime.now(),
            ),
          ),
      throwsA(isA<SqliteException>()),
    );
  });
}
