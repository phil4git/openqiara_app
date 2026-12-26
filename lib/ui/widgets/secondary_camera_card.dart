import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../models/app_settings.dart';
import 'camera_tile_card.dart';

class SecondaryCameraCard extends StatelessWidget {
  final SecondaryCameraConfig camera;
  final CameraTileConnectionStatus connectionStatus;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final VideoController? activeVideoController;
  final bool isPlaying;
  final bool isLoadingStream;
  final bool actionInProgress;
  final bool upsideDown;
  final bool upsideDownBusy;
  final Future<void> Function(bool value)? onToggleUpsideDown;
  final Future<void> Function() onPlay;
  final Future<void> Function() onStop;
  final VoidCallback? onFullscreen;
  final Future<void> Function(String newName) onRename;
  final Future<void> Function() onDelete;

  const SecondaryCameraCard({
    super.key,
    required this.camera,
    required this.connectionStatus,
    required this.expanded,
    required this.onToggleExpand,
    required this.activeVideoController,
    this.isPlaying = false,
    this.isLoadingStream = false,
    required this.actionInProgress,
    this.upsideDown = false,
    this.upsideDownBusy = false,
    this.onToggleUpsideDown,
    required this.onPlay,
    required this.onStop,
    this.onFullscreen,
    required this.onRename,
    required this.onDelete,
  });

  Future<void> _showRenameDialog(BuildContext context) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameSecondaryCameraDialog(
        initialName: camera.name,
      ),
    );
    if (result == null || result.isEmpty) return;
    await onRename(result);
  }

  Future<void> _showDeleteDialog(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer la caméra ?'),
        content: Text(
          'Voulez-vous vraiment supprimer « ${camera.name} » de l\'application ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await onDelete();
  }

  @override
  Widget build(BuildContext context) {
    return CameraTileCard(
      cameraKey: camera.id,
      name: camera.name,
      connectionStatus: connectionStatus,
      expanded: expanded,
      onToggleExpand: onToggleExpand,
      activeVideoController: activeVideoController,
      isPlaying: isPlaying,
      isLoadingStream: isLoadingStream,
      actionInProgress: actionInProgress,
      upsideDown: upsideDown,
      upsideDownBusy: upsideDownBusy,
      onToggleUpsideDown: onToggleUpsideDown,
      onRenamePressed: () => _showRenameDialog(context),
      onDeletePressed: () => _showDeleteDialog(context),
      onPlay: onPlay,
      onStop: onStop,
      onFullscreen: onFullscreen,
    );
  }
}

class _RenameSecondaryCameraDialog extends StatefulWidget {
  final String initialName;

  const _RenameSecondaryCameraDialog({required this.initialName});

  @override
  State<_RenameSecondaryCameraDialog> createState() =>
      _RenameSecondaryCameraDialogState();
}

class _RenameSecondaryCameraDialogState
    extends State<_RenameSecondaryCameraDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Renommer la caméra'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Nom de la caméra',
          hintText: 'Ex. Garage',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (val) => Navigator.of(context).pop(val.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
