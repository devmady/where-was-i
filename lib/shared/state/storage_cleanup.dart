import 'package:flutter/foundation.dart';

import '../../features/library/state/book_repository.dart';
import '../../features/profile/state/profile_store.dart';
import 'image_storage.dart';
import 'photo_recovery.dart';

/// Removes photo files that nothing points at any more: the cover of a
/// deleted book, pictures replaced by a restore, or a photo that was picked
/// and then not saved because the app was closed. Never throws.
class StorageCleanup {
  StorageCleanup._();

  static Future<void> removeUnusedPhotos() async {
    try {
      await ProfileStore.instance.load();
      final keep = await BookRepository.instance.coverPaths();
      final photo = ProfileStore.instance.profile.value.photoPath;
      if (photo != null) keep.add(photo);
      // A photo got back after Android closed the app during a pick waits
      // for its sheet to open, which then owns it.
      keep.addAll(await PhotoRecovery.pendingPhotos());
      await ImageStorage.deleteAllExcept(keep);
    } catch (error) {
      debugPrint('StorageCleanup: could not tidy photos ($error)');
    }
  }
}
