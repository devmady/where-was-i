import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wherewasi/core/database/app_database.dart';
import 'package:wherewasi/features/library/state/book_repository.dart';
import 'package:wherewasi/shared/state/image_storage.dart';

/// Photos are only ever deleted or trusted inside the covers folder, so a
/// path from an edited backup file can never remove another file of the app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory support;
  late File inside;
  late File outside;
  late AppDatabase db;
  late BookRepository repo;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('wwi_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => support.path);
    inside = File('${support.path}/covers/cover-1.jpg');
    await inside.create(recursive: true);
    outside = File('${support.path}/where_was_i.sqlite');
    await outside.writeAsString('library');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = BookRepository(db);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
    await support.delete(recursive: true);
  });

  test('a photo in the covers folder counts as saved', () async {
    expect(await ImageStorage.exists(inside.path), isTrue);
    expect(await ImageStorage.isSavedPhoto(inside.path), isTrue);
  });

  test('a file outside the covers folder never counts as a photo', () async {
    expect(await ImageStorage.exists(outside.path), isFalse);
    expect(
      await ImageStorage.isSavedPhoto('${support.path}/covers/../where_was_i.sqlite'),
      isFalse,
    );
  });

  test('deleting a path outside the covers folder leaves the file', () async {
    await ImageStorage.deleteIfExists(outside.path);
    expect(await outside.exists(), isTrue);
    await ImageStorage.deleteIfExists(inside.path);
    expect(await inside.exists(), isFalse);
  });

  Future<String> backupWithCover(String cover) async {
    await repo.addBook(title: 'Dune', totalPages: 100);
    final map = jsonDecode(await repo.exportBackupJson()) as Map<String, dynamic>;
    (map['books'] as List).first['coverPath'] = cover;
    return jsonEncode(map);
  }

  test('a restore keeps a cover that is in the covers folder', () async {
    await repo.importBackupJson(await backupWithCover(inside.path));
    final book = (await db.select(db.books).get()).single;
    expect(book.coverPath, inside.path);
  });

  test('a restore drops a cover outside the covers folder, and deleting '
      'that book leaves the file', () async {
    await repo.importBackupJson(await backupWithCover(outside.path));
    final book = (await db.select(db.books).get()).single;
    expect(book.coverPath, isNull);
    await repo.deleteBook(book.id);
    expect(await outside.exists(), isTrue);
  });
}
