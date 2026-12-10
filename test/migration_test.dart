import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wherewasi/core/database/app_database.dart';

import 'generated_migrations/schema.dart';

/// Checks that a fresh database matches every saved schema snapshot, and that
/// upgrading from each older version lands on the current one. When the
/// schema changes, dump the new version (see app_database.dart) and add a
/// test that upgrades from the old version with real rows in it.
void main() {
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  test('version 1 creates the expected tables', () async {
    final connection = await verifier.startAt(1);
    final db = AppDatabase.forTesting(connection);
    await verifier.migrateAndValidate(db, 1);
    await db.close();
  });
}
