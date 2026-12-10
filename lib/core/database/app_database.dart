import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// The library database, stored only on this device.
///
/// Changing the tables:
/// 1. Change tables.dart and bump [schemaVersion].
/// 2. Add a step for the new version in [migration]'s onUpgrade.
/// 3. Run `dart run drift_dev schema dump lib/core/database/app_database.dart drift_schemas/`
///    and `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`
///    so the migration test checks the upgrade from every older version.
@DriftDatabase(tables: [Books, ProgressEntries])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// Opens a database on the given executor. Used by tests, which run on an
  /// in-memory database.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          // Version 1 is the first released schema. Each later version adds
          // its own step here, run in order, for example:
          // if (from < 2) await m.addColumn(books, books.someNewColumn);
          if (from > to) {
            throw StateError(
              'The library was saved by a newer version of the app '
              '(schema $from). This version understands schema $to.',
            );
          }
        },
        beforeOpen: (details) async {
          // SQLite leaves foreign keys off unless asked. With them on, a
          // progress entry can never point at a book that does not exist.
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}

QueryExecutor _openConnection() {
  return driftDatabase(name: 'where_was_i');
}
