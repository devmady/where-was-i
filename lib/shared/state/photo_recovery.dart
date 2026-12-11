import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'image_storage.dart';

/// Which screen a photo was being picked for.
enum PickKind { newBook, editBook, profile }

/// What the reader had typed when the photo picker opened, so the same sheet
/// can be opened again, filled in, if Android closes the app while the
/// picker is showing.
///
/// Only one draft exists at a time. It is saved right before the picker
/// opens and removed as soon as the picker returns, so it outlives that
/// moment only when the app was closed in between. It is temporary, kept
/// apart from the library and never part of a backup.
@immutable
class PickDraft {
  const PickDraft({
    required this.kind,
    required this.savedAt,
    this.bookId,
    this.title = '',
    this.author = '',
    this.totalPages = '',
    this.currentPage = '',
    this.status,
    this.tag,
    this.finishedOn,
    this.photoPath,
    this.name = '',
    this.goal,
  });

  final PickKind kind;
  final DateTime savedAt;

  /// The book being edited. Only for editBook.
  final int? bookId;

  // The add and edit book sheet. Page fields are kept as typed.
  final String title;
  final String author;
  final String totalPages;
  final String currentPage;

  /// The shelf picked for a new book, by its name.
  final String? status;

  /// The color tag index. Null means No color.
  final int? tag;
  final DateTime? finishedOn;

  /// The cover, or the profile photo, shown when the picker opened.
  final String? photoPath;

  // The edit profile screen.
  final String name;
  final int? goal;

  /// A draft older than this is from an earlier day and is dropped rather
  /// than reopening a sheet the reader has long forgotten.
  static const Duration maxAge = Duration(hours: 6);

  bool isExpired(DateTime now) =>
      now.difference(savedAt) > maxAge || now.isBefore(savedAt);

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'savedAt': savedAt.toIso8601String(),
        'bookId': bookId,
        'title': title,
        'author': author,
        'totalPages': totalPages,
        'currentPage': currentPage,
        'status': status,
        'tag': tag,
        'finishedOn': finishedOn?.toIso8601String(),
        'photoPath': photoPath,
        'name': name,
        'goal': goal,
      };

  /// Reads a saved draft. Returns null for anything unexpected, since a draft
  /// is only ever a convenience.
  static PickDraft? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final kind = PickKind.values.where((k) => k.name == json['kind']).firstOrNull;
    final savedAt = json['savedAt'] is String
        ? DateTime.tryParse(json['savedAt'] as String)
        : null;
    if (kind == null || savedAt == null) return null;

    String text(String key) => json[key] is String ? json[key] as String : '';
    int? number(String key) => json[key] is int ? json[key] as int : null;
    final finishedRaw = json['finishedOn'];

    final draft = PickDraft(
      kind: kind,
      savedAt: savedAt,
      bookId: number('bookId'),
      title: text('title'),
      author: text('author'),
      totalPages: text('totalPages'),
      currentPage: text('currentPage'),
      status: json['status'] is String ? json['status'] as String : null,
      tag: number('tag'),
      finishedOn: finishedRaw is String ? DateTime.tryParse(finishedRaw) : null,
      photoPath: json['photoPath'] is String ? json['photoPath'] as String : null,
      name: text('name'),
      goal: number('goal'),
    );
    if (kind == PickKind.editBook && draft.bookId == null) return null;
    return draft;
  }
}

/// A sheet to reopen after Android closed the app during a photo pick.
@immutable
class RecoveredPick {
  const RecoveredPick({required this.draft, this.photoPath});

  final PickDraft draft;

  /// The photo that was picked, saved in the covers folder, or null when it
  /// could not be got back (the reader cancelled, or Android lost it too).
  final String? photoPath;
}

/// Brings back a photo pick that Android interrupted by closing the app.
///
/// On a phone short of memory, Android may close the app while the photo
/// picker is open. The picked photo is then handed to the next start of the
/// app instead, and the sheet it was meant for is gone. The draft saved
/// before picking says which sheet that was and what was typed in it.
class PhotoRecovery {
  PhotoRecovery._();

  static const String _key = 'photoPick.draft';

  static final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  static Future<RecoveredPick?>? _recovering;
  static bool _taken = false;

  /// Saves what the reader typed, right before the picker opens. Never throws.
  static Future<void> saveDraft(PickDraft draft) async {
    if (!_supported) return;
    try {
      await _prefs.setString(_key, jsonEncode(draft.toJson()));
    } catch (error) {
      debugPrint('PhotoRecovery: could not save the draft ($error)');
    }
  }

  /// Removes the draft once the picker has returned. Never throws.
  static Future<void> clearDraft() async {
    if (!_supported) return;
    try {
      await _prefs.remove(_key);
    } catch (error) {
      debugPrint('PhotoRecovery: could not remove the draft ($error)');
    }
  }

  /// Starts looking for an interrupted pick. Call once at startup. Safe to
  /// call again; later calls wait for the same result.
  static Future<RecoveredPick?> start() => _recovering ??= _recover();

  /// The interrupted pick, handed out once, or null when there is none.
  /// The screen that receives it opens the matching sheet.
  static Future<RecoveredPick?> take() async {
    final result = await start();
    if (_taken) return null;
    _taken = true;
    return result;
  }

  /// Photos that belong to a recovered sheet, so the startup tidy-up does
  /// not delete them while that sheet is open or about to open. If the
  /// reader then closes the sheet, the sheet deletes its own photo.
  static Future<Set<String>> pendingPhotos() async {
    final result = await start();
    if (result == null) return const <String>{};
    return {
      if (result.photoPath != null) result.photoPath!,
      if (result.draft.photoPath != null) result.draft.photoPath!,
    };
  }

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<RecoveredPick?> _recover() async {
    if (!_supported) return null;
    try {
      final raw = await _prefs.getString(_key);
      if (raw == null) return null;
      await _prefs.remove(_key);

      final draft = PickDraft.fromJson(_decode(raw));
      if (draft == null || draft.isExpired(DateTime.now())) {
        // Still collect the lost photo, so it does not wait for next time.
        await ImagePicker().retrieveLostData();
        return null;
      }

      String? photo;
      final lost = await ImagePicker().retrieveLostData();
      final file = lost.file;
      if (!lost.isEmpty && file != null) {
        photo = await ImageStorage.saveRecovered(
          file,
          prefix: draft.kind == PickKind.profile ? 'profile' : 'cover',
        );
      }
      return RecoveredPick(draft: draft, photoPath: photo);
    } catch (error) {
      debugPrint('PhotoRecovery: could not recover a photo pick ($error)');
      return null;
    }
  }

  static Object? _decode(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }
}
