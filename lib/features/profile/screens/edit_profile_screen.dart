import 'package:material_ui/material_ui.dart';

import '../../../shared/state/image_storage.dart';
import '../../../shared/state/photo_recovery.dart';
import '../models/user_profile.dart';
import '../state/profile_store.dart';
import '../widgets/goal_stepper.dart';
import '../widgets/monogram_avatar.dart';
import '../widgets/sub_screen_scaffold.dart';

/// Edit the local profile: name, optional photo, yearly reading goal.
/// Everything is saved on this device only.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, this.recovered});

  /// Fills the screen in again after Android closed the app while the photo
  /// picker was open, see PhotoRecovery.
  final RecoveredPick? recovered;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _store = ProfileStore.instance;

  late final TextEditingController _name;
  late int _goal;
  String? _photoPath;
  String? _originalPhotoPath;
  bool _pickingPhoto = false;
  String? _nameError;

  /// True once Save was tapped. A second tap does nothing, and a photo picked
  /// here that was not saved is deleted when the screen closes.
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    final profile = _store.profile.value;
    _name = TextEditingController(text: profile.name);
    _goal = profile.yearlyGoal;
    _photoPath = profile.photoPath;
    _originalPhotoPath = profile.photoPath;

    final recovered = widget.recovered;
    if (recovered != null) {
      final draft = recovered.draft;
      if (draft.name.trim().isNotEmpty) _name.text = draft.name;
      final goal = draft.goal;
      if (goal != null) {
        _goal = goal.clamp(UserProfile.minGoal, UserProfile.maxGoal).toInt();
      }
      _photoPath = recovered.photoPath ?? draft.photoPath ?? _photoPath;
    }
  }

  @override
  void dispose() {
    // Closed without saving: a photo picked here belongs to nothing.
    if (!_saved && _photoPath != _originalPhotoPath) {
      ImageStorage.deleteIfExists(_photoPath);
    }
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() => _pickingPhoto = true);
    final path = await ImageStorage.pickAndSave(
      prefix: 'profile',
      draft: PickDraft(
        kind: PickKind.profile,
        savedAt: DateTime.now(),
        name: _name.text,
        goal: _goal,
        photoPath: _photoPath,
      ),
    );
    if (!mounted) {
      // The screen closed while the picker was open.
      await ImageStorage.deleteIfExists(path);
      return;
    }
    setState(() => _pickingPhoto = false);
    if (path == null) return;
    final previous = _photoPath;
    setState(() => _photoPath = path);
    // A photo picked earlier on this screen is replaced and can go. The photo
    // the profile already had is kept until the change is saved.
    if (previous != null && previous != path && previous != _originalPhotoPath) {
      await ImageStorage.deleteIfExists(previous);
    }
  }

  Future<void> _removePhoto() async {
    final previous = _photoPath;
    setState(() => _photoPath = null);
    if (previous != _originalPhotoPath) {
      await ImageStorage.deleteIfExists(previous);
    }
  }

  void _save() {
    if (_saved) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Add a name to show on your profile.');
      return;
    }
    _saved = true;
    // ProfileStore saves to this device automatically on every change.
    _store.profile.value = _store.profile.value.copyWith(
      name: name,
      yearlyGoal: _goal,
      photoPath: _photoPath,
      clearPhoto: _photoPath == null,
    );
    if (_photoPath != _originalPhotoPath) {
      ImageStorage.deleteIfExists(_originalPhotoPath);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final finished = _store.progress.value.finished;

    return SubScreenScaffold(
      title: 'Edit profile',
      bottom: FilledButton(
        onPressed: _save,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        child: const Text('Save changes'),
      ),
      children: [
        // Avatar + photo actions
        Column(
          children: [
            ListenableBuilder(
              listenable: _name,
              builder: (context, _) => MonogramAvatar(
                size: 112,
                initial: UserProfile.initialFor(_name.text),
                photoPath: _photoPath,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _pickingPhoto ? null : _pickPhoto,
                  icon: _pickingPhoto
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.image_outlined, size: 18),
                  label: Text(_pickingPhoto ? 'Choosing...' : 'Choose photo'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.onSurface,
                    side: BorderSide(color: colors.outline),
                    shape: const StadiumBorder(),
                  ),
                ),
                TextButton(
                  onPressed: _photoPath == null ? null : _removePhoto,
                  child: const Text('Use my initial'),
                ),
              ],
            ),
          ],
        ),

        // Name
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          maxLength: 30,
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'Name',
            helperText: 'Shown on your profile. Stays on this device.',
            errorText: _nameError,
            counterText: '',
            border: _border(colors.outline, 1),
            enabledBorder: _border(colors.outline, 1),
            focusedBorder: _border(colors.primary, 2),
            errorBorder: _border(colors.error, 1),
            focusedErrorBorder: _border(colors.error, 2),
          ),
        ),

        // Yearly goal
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Yearly reading goal',
                      style: textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$finished finished in ${DateTime.now().year} so far',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              GoalStepper(
                value: _goal,
                onChanged: (value) => setState(() => _goal = value),
              ),
            ],
          ),
        ),
      ],
    );
  }

  OutlineInputBorder _border(Color color, double width) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}
