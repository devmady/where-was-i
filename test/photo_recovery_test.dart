import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wherewasi/core/database/app_database.dart';
import 'package:wherewasi/core/database/tables.dart';
import 'package:wherewasi/core/theme/app_theme.dart';
import 'package:wherewasi/features/library/state/book_repository.dart';
import 'package:wherewasi/features/library/widgets/add_book_sheet.dart';
import 'package:wherewasi/shared/state/photo_recovery.dart';

void main() {
  group('PickDraft', () {
    final savedAt = DateTime(2026, 3, 4, 10, 30);

    test('survives being saved and read back', () {
      final draft = PickDraft(
        kind: PickKind.editBook,
        savedAt: savedAt,
        bookId: 7,
        title: 'Dune',
        author: 'Frank Herbert',
        totalPages: '412',
        currentPage: '',
        status: 'reading',
        tag: 2,
        finishedOn: DateTime(2026, 3, 1),
        photoPath: '/covers/cover-1.jpg',
      );
      final back = PickDraft.fromJson(jsonDecode(jsonEncode(draft.toJson())))!;
      expect(back.kind, PickKind.editBook);
      expect(back.savedAt, savedAt);
      expect(back.bookId, 7);
      expect(back.title, 'Dune');
      expect(back.author, 'Frank Herbert');
      expect(back.totalPages, '412');
      expect(back.status, 'reading');
      expect(back.tag, 2);
      expect(back.finishedOn, DateTime(2026, 3, 1));
      expect(back.photoPath, '/covers/cover-1.jpg');
    });

    test('keeps No color as no color', () {
      final draft = PickDraft(kind: PickKind.newBook, savedAt: savedAt);
      final back = PickDraft.fromJson(jsonDecode(jsonEncode(draft.toJson())))!;
      expect(back.tag, isNull);
    });

    test('a profile draft keeps the name and goal', () {
      final draft = PickDraft(
        kind: PickKind.profile,
        savedAt: savedAt,
        name: 'Sam',
        goal: 24,
      );
      final back = PickDraft.fromJson(jsonDecode(jsonEncode(draft.toJson())))!;
      expect(back.name, 'Sam');
      expect(back.goal, 24);
    });

    test('anything unexpected reads as no draft', () {
      expect(PickDraft.fromJson(null), isNull);
      expect(PickDraft.fromJson('text'), isNull);
      expect(PickDraft.fromJson({'kind': 'camera', 'savedAt': '2026-01-01'}), isNull);
      expect(PickDraft.fromJson({'kind': 'newBook', 'savedAt': 'soon'}), isNull);
      // Editing needs to know which book.
      expect(
        PickDraft.fromJson({'kind': 'editBook', 'savedAt': '2026-01-01T10:00'}),
        isNull,
      );
    });

    test('a draft from hours ago, or from the future, is dropped', () {
      final draft = PickDraft(kind: PickKind.newBook, savedAt: savedAt);
      expect(draft.isExpired(savedAt.add(const Duration(minutes: 5))), isFalse);
      expect(draft.isExpired(savedAt.add(const Duration(hours: 7))), isTrue);
      expect(draft.isExpired(savedAt.subtract(const Duration(hours: 1))), isTrue);
    });
  });

  group('reopened add sheet', () {
    late AppDatabase db;
    late Directory temp;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      BookRepository.instance = BookRepository(db);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      return db.close();
    });

    Future<String> fakePhoto(WidgetTester tester) async {
      return (await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('wwi_recovery');
        // The app support folder is the temporary folder, so the photo sits
        // in the covers folder like a real saved photo.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
        final file = File('${temp.path}/covers/cover-recovered.jpg');
        await file.create(recursive: true);
        await file.writeAsBytes(const [0, 1, 2, 3]);
        return file.path;
      }))!;
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 600));
      }
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, RecoveredPick recovered) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showAddBookSheet(context, recovered: recovered),
                child: const Text('Host'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Host'));
      await settle(tester);
    }

    RecoveredPick pick(String photo) => RecoveredPick(
          draft: PickDraft(
            kind: PickKind.newBook,
            savedAt: DateTime.now(),
            title: 'Dune',
            author: 'Frank Herbert',
            totalPages: '412',
            currentPage: '20',
            status: 'reading',
          ),
          photoPath: photo,
        );

    testWidgets('comes back filled in, and saves with the photo',
        (tester) async {
      final photo = await fakePhoto(tester);
      await open(tester, pick(photo));

      expect(find.widgetWithText(TextField, 'Dune'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Frank Herbert'), findsOneWidget);
      expect(find.widgetWithText(TextField, '412'), findsOneWidget);
      expect(find.widgetWithText(TextField, '20'), findsOneWidget);
      // The cover section is open, so the photo shows.
      expect(find.text('Cover photo'), findsOneWidget);

      await tester.ensureVisible(find.text('Add book'));
      await tester.tap(find.text('Add book'));
      await settle(tester);

      final book = (await tester.runAsync(() => db.select(db.books).get()))!
          .single;
      expect(book.title, 'Dune');
      expect(book.currentPage, 20);
      expect(book.status, BookStatus.reading);
      expect(book.coverPath, photo);
      expect(await tester.runAsync(() => File(photo).exists()), isTrue);
      await tester.runAsync(() => temp.delete(recursive: true));
    });

    testWidgets('closing it without saving deletes the recovered photo',
        (tester) async {
      final photo = await fakePhoto(tester);
      await open(tester, pick(photo));

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await settle(tester);

      expect(await tester.runAsync(() => File(photo).exists()), isFalse);
      expect(await tester.runAsync(() => db.select(db.books).get()), isEmpty);
      await tester.runAsync(() => temp.delete(recursive: true));
    });
  });
}
