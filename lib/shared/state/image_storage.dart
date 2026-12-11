import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'photo_recovery.dart';

/// Copies a picked photo into the app's own storage, so it survives even if
/// the original is moved or deleted, and returns the saved path.
///
/// Photos live in a covers folder inside the app's private application
/// support directory, never anywhere shared or synced.
class ImageStorage {
  ImageStorage._();

  static final ImagePicker _picker = ImagePicker();

  /// Opens the system photo picker and saves the chosen image on this
  /// device. Returns null if the reader cancels or picking fails.
  ///
  /// draft is what the reader typed on the screen asking for the photo. It
  /// is kept while the picker is open, so if Android closes the app in the
  /// meantime, PhotoRecovery can open that screen again with the photo.
  static Future<String?> pickAndSave({
    required String prefix,
    PickDraft? draft,
  }) async {
    if (draft != null) await PhotoRecovery.saveDraft(draft);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return null;
      return await _saveCopy(picked, prefix: prefix);
    } catch (error) {
      debugPrint('ImageStorage: could not pick an image ($error)');
      return null;
    } finally {
      // The picker came back, so this screen is still here. Reaching this
      // line is exactly what does not happen when Android closes the app.
      if (draft != null) await PhotoRecovery.clearDraft();
    }
  }

  /// Saves a photo the picker handed over after the app was restarted.
  /// Returns null when it can not be saved. Never throws.
  static Future<String?> saveRecovered(
    XFile file, {
    required String prefix,
  }) async {
    try {
      return await _saveCopy(file, prefix: prefix);
    } catch (error) {
      debugPrint('ImageStorage: could not save a recovered photo ($error)');
      return null;
    }
  }

  static Future<Directory> _coversDir() async {
    final directory = await getApplicationSupportDirectory();
    return Directory(p.join(directory.path, 'covers'));
  }

  static Future<String> _saveCopy(
    XFile file, {
    required String prefix,
  }) async {
    final coversDir = await _coversDir();
    if (!await coversDir.exists()) {
      await coversDir.create(recursive: true);
    }
    final extension = p.extension(file.path).isEmpty
        ? '.jpg'
        : p.extension(file.path);
    final name =
        '$prefix-${DateTime.now().microsecondsSinceEpoch}$extension';
    final destination = p.join(coversDir.path, name);
    await File(file.path).copy(destination);
    return destination;
  }

  /// Deletes the whole covers folder, which holds every cover picture and the
  /// profile photo. Used by Erase all data.
  static Future<void> deleteAll() async {
    final coversDir = await _coversDir();
    if (await coversDir.exists()) {
      await coversDir.delete(recursive: true);
    }
  }

  /// Deletes a saved photo, if it exists. Safe to call with an old path that
  /// is about to be replaced, and never throws.
  /// Only files inside the covers folder are ever deleted, so a path from
  /// anywhere else, such as one read from an edited backup file, can never
  /// remove the library or any other file of the app.
  static Future<void> deleteIfExists(String? path) async {
    if (path == null) return;
    try {
      if (!await isSavedPhoto(path)) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('ImageStorage: could not delete a photo ($error)');
    }
  }

  /// Whether a saved photo is still on this device. False for a null path
  /// and for any file outside the covers folder.
  static Future<bool> exists(String? path) async {
    if (path == null || path.isEmpty) return false;
    try {
      if (!await isSavedPhoto(path)) return false;
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  /// Whether path points inside the covers folder, where every cover and the
  /// profile photo are saved. Never throws.
  static Future<bool> isSavedPhoto(String path) async {
    try {
      final coversDir = await _coversDir();
      return p.isWithin(p.normalize(coversDir.path), p.normalize(path));
    } catch (_) {
      return false;
    }
  }

  /// Deletes every photo in the covers folder that is not in keep. Removes
  /// pictures left behind by a deleted book, a restore, or a photo that was
  /// picked and then not saved. Never throws.
  static Future<void> deleteAllExcept(Set<String> keep) async {
    try {
      final coversDir = await _coversDir();
      if (!await coversDir.exists()) return;
      final wanted = {for (final path in keep) p.normalize(path)};
      await for (final item in coversDir.list()) {
        if (item is! File) continue;
        if (wanted.contains(p.normalize(item.path))) continue;
        await deleteIfExists(item.path);
      }
    } catch (error) {
      debugPrint('ImageStorage: could not tidy the covers folder ($error)');
    }
  }
}
