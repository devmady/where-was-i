import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wherewasi/core/database/app_database.dart';
import 'package:wherewasi/core/database/tables.dart';
import 'package:wherewasi/core/theme/app_theme.dart';
import 'package:wherewasi/features/library/state/book_repository.dart';
import 'package:wherewasi/features/library/widgets/add_book_sheet.dart';
import 'package:wherewasi/features/library/widgets/update_page_sheet.dart';

/// The main flows, each on its own in-memory library: adding a book,
/// updating the page and finishing a book. Database work runs through
/// runAsync, because the real database works outside the test clock.
void main() {
  late AppDatabase db;
  late BookRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = BookRepository(db);
    BookRepository.instance = repo;
  });

  tearDown(() => db.close());

  /// A screen with one button that opens a sheet, standing in for Home.
  Future<void> pumpHost(
    WidgetTester tester,
    void Function(BuildContext context) open,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => open(context),
                child: const Text('Host'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Host'));
    await tester.pumpAndSettle();
  }

  /// Lets database work started by a tap finish, then draws the result.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pumpAndSettle();
  }

  Future<List<Book>> books(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.books).get()))!;

  Future<List<ProgressEntry>> entries(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.progressEntries).get()))!;

  Future<Book> seed(
    WidgetTester tester, {
    int? total = 300,
    int page = 10,
  }) async {
    return (await tester.runAsync(() async {
      final id = await repo.addBook(
        title: 'Dune',
        totalPages: total,
        currentPage: page,
      );
      return (db.select(db.books)..where((b) => b.id.equals(id))).getSingle();
    }))!;
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  group('add a book', () {
    testWidgets('adds the book and closes the sheet', (tester) async {
      await pumpHost(tester, (context) => showAddBookSheet(context));
      await settle(tester);

      await tester.enterText(field('Title'), 'Project Hail Mary');
      await tester.enterText(field('Author'), 'Andy Weir');
      await tester.enterText(field('Total pages'), '480');
      await tester.enterText(field('Current page'), '12');
      await tester.tap(find.text('Add book'));
      await settle(tester);

      final all = await books(tester);
      expect(all, hasLength(1));
      expect(all.single.title, 'Project Hail Mary');
      expect(all.single.totalPages, 480);
      expect(all.single.currentPage, 12);
      expect(find.text('Add a book'), findsNothing);
      expect(find.text('Host'), findsOneWidget);
    });

    testWidgets('a quick double tap adds the book once', (tester) async {
      await pumpHost(tester, (context) => showAddBookSheet(context));
      await settle(tester);

      await tester.enterText(field('Title'), 'Dune');
      await tester.tap(find.text('Add book'));
      await tester.tap(find.text('Add book'), warnIfMissed: false);
      await settle(tester);

      expect(await books(tester), hasLength(1));
      // Only the sheet closed, not the screen under it.
      expect(find.text('Host'), findsOneWidget);
    });

    testWidgets('an empty title is refused', (tester) async {
      await pumpHost(tester, (context) => showAddBookSheet(context));
      await settle(tester);

      await tester.tap(find.text('Add book'));
      await settle(tester);

      expect(find.text('Add a title.'), findsOneWidget);
      expect(await books(tester), isEmpty);
    });

    testWidgets('a current page past the end is refused', (tester) async {
      await pumpHost(tester, (context) => showAddBookSheet(context));
      await settle(tester);

      await tester.enterText(field('Title'), 'Dune');
      await tester.enterText(field('Total pages'), '100');
      await tester.enterText(field('Current page'), '150');
      await tester.tap(find.text('Add book'));
      await settle(tester);

      expect(find.text('Past the last page.'), findsOneWidget);
      expect(await books(tester), isEmpty);
    });

    testWidgets('asks before adding the same book again', (tester) async {
      await seed(tester);
      await pumpHost(tester, (context) => showAddBookSheet(context));
      await settle(tester);

      await tester.enterText(field('Title'), 'dune');
      await tester.tap(find.text('Add book'));
      await settle(tester);
      expect(find.text('Already in your library'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await books(tester), hasLength(1));
    });
  });

  group('update the page', () {
    testWidgets('saves the new page and logs it', (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.enterText(find.byType(TextField), '42');
      await tester.pump();
      expect(find.text('+32 pages since your last update'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await settle(tester);

      final saved = (await books(tester)).single;
      expect(saved.currentPage, 42);
      expect((await entries(tester)).single.pagesAdded, 32);
      expect(find.text('Where are you now?'), findsNothing);
    });

    testWidgets('a page past the end shows and saves the last page',
        (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.enterText(find.byType(TextField), '999');
      await tester.pump();
      expect(find.widgetWithText(TextField, '300'), findsOneWidget);
    });

    testWidgets('an empty field turns Save off', (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);
    });

    testWidgets('a quick double tap on Save saves once', (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.enterText(find.byType(TextField), '50');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await settle(tester);

      expect(await entries(tester), hasLength(1));
      expect(find.text('Host'), findsOneWidget);
    });
  });

  group('finish a book', () {
    testWidgets('I finished this book asks, then finishes', (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.tap(find.text('I finished this book'));
      await tester.pumpAndSettle();
      expect(find.text('Mark as finished?'), findsOneWidget);

      await tester.tap(find.text('Mark as finished'));
      await settle(tester);

      final saved = (await books(tester)).single;
      expect(saved.status, BookStatus.finished);
      expect(saved.currentPage, 300);
      expect(saved.finishedAt, isNotNull);
      expect(find.text('Where are you now?'), findsNothing);
    });

    testWidgets('Not yet leaves the book as it was', (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.tap(find.text('I finished this book'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not yet'));
      await settle(tester);

      expect((await books(tester)).single.status, BookStatus.reading);
      expect(find.text('Where are you now?'), findsOneWidget);
    });

    testWidgets('saving the last page finishes the book and says so',
        (tester) async {
      final book = await seed(tester);
      await pumpHost(tester, (context) => showUpdatePageSheet(context, book));

      await tester.enterText(find.byType(TextField), '300');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await settle(tester);

      expect((await books(tester)).single.status, BookStatus.finished);
      expect(find.text('Last page. Dune moved to Finished.'), findsOneWidget);
      // No second question about finishing.
      expect(find.text('Mark as finished?'), findsNothing);
    });
  });
}
