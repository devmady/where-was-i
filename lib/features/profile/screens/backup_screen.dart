import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_fonts.dart';
import '../../../shared/state/data_eraser.dart';
import '../../../shared/state/storage_cleanup.dart';
import '../../library/state/book_repository.dart';
import '../state/profile_store.dart';
import '../widgets/settings_widgets.dart';
import '../widgets/sub_screen_scaffold.dart';

/// Back up, restore and erase.
///
/// A backup is one JSON file with every book and all reading progress (see
/// BookRepository.exportBackupJson). It is saved wherever the reader picks
/// on this phone, through the system's own save screen, and never sent
/// anywhere. ProfileStore.lastBackup is set only once the file was saved.
///
/// Cover images are not part of the backup file. A restore brings back
/// every book and all reading progress, but not the cover pictures
/// themselves — the UI says this before a restore happens.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  /// Backups are a few hundred kilobytes even for a big library. Anything
  /// far larger is not a backup, and is not read into memory.
  static const int _maxBackupBytes = 20 * 1024 * 1024;

  bool _working = false;

  void _say(ScaffoldMessengerState messenger, String text) {
    messenger.showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _createBackup() async {
    if (_working) return;
    setState(() => _working = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      final json = await BookRepository.instance.exportBackupJson();
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final name = 'where-was-i-backup-${now.year}-${two(now.month)}-'
          '${two(now.day)}-${two(now.hour)}${two(now.minute)}.json';

      // The system save screen lets the reader choose a folder on this phone.
      // Null means they backed out, so nothing was saved.
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save your backup',
        fileName: name,
        bytes: utf8.encode(json),
        mimeType: 'application/json',
      );
      if (saved == null) return;

      ProfileStore.instance.lastBackup.value = DateTime.now();
      if (!mounted) return;
      _say(messenger, 'Backup saved.');
    } catch (error) {
      debugPrint('BackupScreen: could not create a backup ($error)');
      if (!mounted) return;
      _say(messenger, 'Could not save the backup. Please try again.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreBackup() async {
    if (_working) return;
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _working = true);

    try {
      // Any file can be picked. Many apps save a backup without marking it as
      // JSON, and a filter would grey it out. The file is checked below.
      final files = await FilePicker.pickFiles(type: FileType.any);
      final path = files.isEmpty ? null : files.first.path;
      if (path == null) return;

      final file = File(path);
      if (await file.length() > _maxBackupBytes) {
        throw BackupFormatException('That file is not a Where Was I? backup.');
      }
      final String json;
      try {
        json = await file.readAsString();
      } on FileSystemException {
        throw BackupFormatException('That file is not a Where Was I? backup.');
      }
      final preview = await BookRepository.instance.peekBackupJson(json);

      if (!mounted) return;
      final proceed = await _confirmRestore(context, preview);
      if (proceed != true) return;

      await BookRepository.instance.importBackupJson(json);
      // Covers of the books that were replaced are no longer needed.
      await StorageCleanup.removeUnusedPhotos();

      if (!mounted) return;
      _say(messenger, 'Backup restored.');
    } on BackupFormatException catch (error) {
      if (!mounted) return;
      _say(messenger, error.message);
    } catch (error) {
      debugPrint('BackupScreen: could not restore ($error)');
      if (!mounted) return;
      _say(
        messenger,
        'Could not restore that backup. Your library was not changed.',
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<bool?> _confirmRestore(BuildContext context, BackupPreview preview) {
    final colors = Theme.of(context).colorScheme;
    final exportedAt = preview.exportedAt;
    final whenText = exportedAt == null
        ? ''
        : ' made on ${MaterialLocalizations.of(context).formatShortMonthDay(exportedAt)}';
    final bookWord = preview.bookCount == 1 ? 'book' : 'books';

    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore from a backup?'),
        content: Text(
          'This backup$whenText has ${preview.bookCount} $bookWord. '
          'Restoring replaces every book and all reading progress '
          'currently in the app with what is in this file. Cover images '
          "are not included in backups, so they won't come back with a "
          'restore. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SubScreenScaffold(
      title: 'Data & backup',
      children: [
        const _BackupStatus(),
        SettingsGroup(
          children: [
            SettingsRow(
              icon: Icons.download_outlined,
              title: 'Create a backup',
              subtitle: 'Saves your books and progress as a file on this phone',
              onTap: _working ? null : _createBackup,
            ),
            SettingsRow(
              icon: Icons.upload_outlined,
              title: 'Restore from a backup',
              subtitle: 'Replaces what is in the app right now',
              onTap: _working ? null : _restoreBackup,
            ),
          ],
        ),
        SettingsSection(
          label: 'Start over',
          footnote: 'Back up first. Erasing cannot be undone. Backup files you '
              'saved or shared stay where you put them.',
          child: SettingsGroup(
            children: [
              SettingsRow(
                icon: Icons.delete_outline,
                title: 'Erase all data',
                subtitle: 'Deletes everything the app has saved',
                destructive: true,
                trailing: SettingsTrailing.none,
                onTap: _working ? null : () => _confirmErase(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Erasing takes three steps. First a warning that says what will be lost
  /// and when the last backup was. Then a five second countdown that can be
  /// stopped at any moment. When the countdown has run all the way down, a
  /// final confirmation asks once more. Only a tap on its erase button erases.
  Future<void> _confirmErase(BuildContext context) async {
    final proceed = await _showEraseWarning(context);
    if (proceed != true || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _EraseCountdownDialog(),
    );

    if (confirmed != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _working = true);

    final List<String> leftovers;
    try {
      leftovers = await DataEraser.eraseEverything();
    } catch (error) {
      debugPrint('BackupScreen: could not erase ($error)');
      if (mounted) setState(() => _working = false);
      _say(messenger, 'Could not erase everything. Please try again.');
      return;
    }

    // The app is back at its first launch, so go back to the first screen.
    navigator.popUntil((route) => route.isFirst);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          leftovers.isEmpty
              ? 'Everything was erased.'
              : 'Erased, but could not remove: ${leftovers.join(', ')}.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<bool?> _showEraseWarning(BuildContext context) async {
    int? count;
    try {
      count = (await BookRepository.instance.watchAll().first).length;
    } catch (_) {
      count = null;
    }
    if (!context.mounted) return null;

    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lastBackup = ProfileStore.instance.lastBackup.value;
    final booksText = switch (count) {
      null || 0 => 'every book',
      1 => '1 book',
      _ => '$count books',
    };
    final backupText = lastBackup == null
        ? 'You have never made a backup.'
        : 'Your last backup was ${MaterialLocalizations.of(context).formatShortMonthDay(lastBackup)}.';

    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.warning_amber_rounded, size: 40, color: colors.error),
        title: const Text('Erase all data?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This permanently deletes $booksText, your reading progress, '
              'your name and photo, your settings and every cover picture '
              'from this device. The app goes back to how it was on the '
              'first day. There is no way to get it back. Backup files you '
              'saved or shared stay where you put them.',
            ),
            const SizedBox(height: 12),
            Text(
              backupText,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.error,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Continue'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}

/// The last two steps before erasing, shown in the same dialog. First a ring
/// empties over five seconds with the seconds left in the middle. Stop, the
/// back button, or leaving the app all cancel it. When the ring has emptied
/// completely nothing is erased yet. The dialog switches to a final
/// confirmation, and only a tap on its erase button closes with true, which
/// erases. Keep my data sits where Stop was, so a late tap on Stop can never
/// erase.
class _EraseCountdownDialog extends StatefulWidget {
  const _EraseCountdownDialog();

  @override
  State<_EraseCountdownDialog> createState() => _EraseCountdownDialogState();
}

class _EraseCountdownDialogState extends State<_EraseCountdownDialog>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const int _seconds = 5;

  late final AnimationController _controller;
  bool _closed = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: _seconds),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });
    _controller.forward();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  /// Leaving the app mid countdown cancels it, so the timer can never finish
  /// while the reader is not looking at the screen. Once the countdown is over
  /// the final confirmation simply waits, because nothing is erased without a
  /// tap on it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_finished) return;
    if (state != AppLifecycleState.resumed) _close(false);
  }

  /// The countdown reached zero. Moves on to the final confirmation.
  void _finish() {
    if (_closed || _finished || !mounted) return;
    setState(() => _finished = true);
  }

  void _close(bool erase) {
    if (_closed || !mounted) return;
    _closed = true;
    _controller.stop();
    Navigator.of(context).pop(erase);
  }

  Widget _buildFinalConfirmation(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, size: 40, color: colors.error),
      title: const Text('Erase everything now?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The timer has ended and nothing has been erased yet. Tap Erase '
            'everything to permanently delete everything the app has saved '
            'on this device.',
          ),
          const SizedBox(height: 12),
          Text(
            'This cannot be undone.',
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.error,
            ),
          ),
        ],
      ),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: () => _close(true),
          child: const Text('Erase everything'),
        ),
        TextButton(
          onPressed: () => _close(false),
          child: const Text('Keep my data'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return _buildFinalConfirmation(context);

    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, size: 40, color: colors.error),
      title: const Text('Erasing everything'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final left = (_seconds * (1 - _controller.value))
                  .ceil()
                  .clamp(0, _seconds);
              return SizedBox(
                width: 104,
                height: 104,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: 1 - _controller.value,
                        strokeWidth: 8,
                        color: colors.error,
                        backgroundColor: colors.errorContainer,
                      ),
                    ),
                    Text(
                      '$left',
                      style: AppFonts.serifStyle(
                        size: 40,
                        height: 1.2,
                        color: colors.error,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Text(
            'When the timer ends you will be asked one last time. Tap Stop '
            'to keep your data.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => _close(false),
          child: const Text('Stop, keep my data'),
        ),
      ],
    );
  }
}

/// Big plain-language status: No backup yet / Backed up Sep 12.
class _BackupStatus extends StatelessWidget {
  const _BackupStatus();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<DateTime?>(
      valueListenable: ProfileStore.instance.lastBackup,
      builder: (context, last, _) {
        final headline = last == null
            ? 'No backup yet'
            : 'Backed up ${MaterialLocalizations.of(context).formatShortMonthDay(last)}';

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                headline,
                style: AppFonts.serifStyle(
                  size: 28,
                  height: 1.2,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Your library lives only on this device. The app never backs it '
                'up by itself, so a backup happens only when you make one. '
                'Keep the backup file somewhere safe, such as your computer, '
                'before you change phones. Backup files do not include cover '
                'images.',
                style: textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  height: 1.45,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
