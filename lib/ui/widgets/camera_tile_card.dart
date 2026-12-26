import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'camera_startup_countdown.dart';

/// État de connexion affiché dans la pilule d'en-tête d'une tuile Caméra
/// (même style que la pilule d'état des tuiles capteurs).
enum CameraTileConnectionStatus {
  connected('Connectée'),
  connecting('Connexion...'),
  unreachable('Injoignable'),
  paused('En pause'),
  unconfigured('Non configurée');

  final String label;
  const CameraTileConnectionStatus(this.label);
}

/// Tuile Caméra repliable/dépliable partagée par la caméra principale
/// et les caméras secondaires dans l'onglet "Caméras".
class CameraTileCard extends StatelessWidget {
  final String cameraKey;
  final String name;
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
  final VoidCallback? onRenamePressed;
  final VoidCallback? onDeletePressed;
  final Future<void> Function() onPlay;
  final Future<void> Function() onStop;
  final VoidCallback? onFullscreen;
  final String? footerHint;
  final List<Widget> extraActions;

  const CameraTileCard({
    super.key,
    required this.cameraKey,
    required this.name,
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
    this.onRenamePressed,
    this.onDeletePressed,
    required this.onPlay,
    required this.onStop,
    this.onFullscreen,
    this.footerHint,
    this.extraActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final iconBoxBg =
        isDark ? const Color(0xFF12151E) : scheme.surfaceContainerHighest;
    final pillBg =
        isDark ? const Color(0xFF10131C) : scheme.surfaceContainerHighest;
    final dividerColor =
        isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;
    final buttonBg = isDark ? const Color(0xFF151822) : null;
    final buttonBorderColor =
        isDark ? const Color(0xFF2B3143) : scheme.outlineVariant;

    final isUnreachable =
        connectionStatus == CameraTileConnectionStatus.unreachable;
    final statusTextColor = switch (connectionStatus) {
      CameraTileConnectionStatus.connected => Colors.green,
      CameraTileConnectionStatus.unreachable =>
        isDark ? const Color(0xFFF27474) : scheme.error,
      CameraTileConnectionStatus.connecting ||
      CameraTileConnectionStatus.paused ||
      CameraTileConnectionStatus.unconfigured =>
        scheme.onSurfaceVariant,
    };

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: iconBoxBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isUnreachable
                          ? Icons.videocam_off_outlined
                          : Icons.videocam_outlined,
                      size: 22,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      connectionStatus.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: statusTextColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            if (actionInProgress || upsideDownBusy)
              const LinearProgressIndicator(minHeight: 2),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(height: 1, color: dividerColor),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            color: Colors.black,
                            child: activeVideoController != null
                                ? Video(
                                    key: ValueKey('video_$cameraKey'),
                                    controller: activeVideoController!,
                                    controls: NoVideoControls,
                                  )
                                : const Center(
                                    child: Icon(
                                      Icons.videocam_outlined,
                                      color: Colors.white38,
                                      size: 36,
                                    ),
                                  ),
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: isLoadingStream
                                    ? const CameraStartupCountdown(
                                        key: ValueKey(
                                          'camera_startup_countdown',
                                        ),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey('camera_startup_idle'),
                                      ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: IconButton.filledTonal(
                              tooltip: 'Plein écran',
                              icon: const Icon(Icons.fullscreen),
                              onPressed: (activeVideoController != null &&
                                      !isLoadingStream)
                                  ? onFullscreen
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (actionInProgress ||
                                  isPlaying ||
                                  isLoadingStream)
                              ? null
                              : onPlay,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            backgroundColor: buttonBg,
                            foregroundColor: scheme.primary,
                            side: BorderSide(
                              color: (!actionInProgress &&
                                      !isPlaying &&
                                      !isLoadingStream)
                                  ? buttonBorderColor
                                  : buttonBorderColor.withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text(
                            'Lire',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: actionInProgress ? null : onStop,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            backgroundColor: buttonBg,
                            foregroundColor: scheme.primary,
                            side: BorderSide(
                              color: !actionInProgress
                                  ? buttonBorderColor
                                  : buttonBorderColor.withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(Icons.stop_rounded),
                          label: const Text(
                            'Stop',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (footerHint != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      footerHint!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _UpsideDownToggleButton(
                          value: upsideDown,
                          enabled: onToggleUpsideDown != null &&
                              !actionInProgress &&
                              !upsideDownBusy &&
                              !isPlaying &&
                              !isLoadingStream,
                          backgroundColor: buttonBg,
                          borderColor: buttonBorderColor,
                          onPressed: () {
                            if (onToggleUpsideDown != null) {
                              onToggleUpsideDown!(!upsideDown);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: (onRenamePressed == null ||
                                  actionInProgress ||
                                  isPlaying ||
                                  isLoadingStream)
                              ? null
                              : onRenamePressed,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            backgroundColor: buttonBg,
                            foregroundColor: scheme.primary,
                            side: BorderSide(
                              color: (onRenamePressed != null &&
                                      !actionInProgress &&
                                      !isPlaying &&
                                      !isLoadingStream)
                                  ? buttonBorderColor
                                  : buttonBorderColor.withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Renommer',
                              maxLines: 1,
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: (onDeletePressed == null ||
                                  actionInProgress ||
                                  isPlaying ||
                                  isLoadingStream)
                              ? null
                              : onDeletePressed,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            backgroundColor: buttonBg,
                            foregroundColor:
                                isDark ? const Color(0xFFF27474) : scheme.error,
                            side: BorderSide(
                              color: (onDeletePressed != null &&
                                      !actionInProgress &&
                                      !isPlaying &&
                                      !isLoadingStream)
                                  ? buttonBorderColor
                                  : buttonBorderColor.withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Supprimer',
                              maxLines: 1,
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (extraActions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: extraActions,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UpsideDownToggleButton extends StatelessWidget {
  final bool value;
  final bool enabled;
  final Color? backgroundColor;
  final Color borderColor;
  final VoidCallback onPressed;

  const _UpsideDownToggleButton({
    required this.value,
    required this.enabled,
    required this.backgroundColor,
    required this.borderColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );

    const label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        'Retourner',
        maxLines: 1,
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
    );

    final Widget button = value
        ? FilledButton(
            key: const ValueKey('camera_upside_down_button'),
            onPressed: enabled ? onPressed : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              side: BorderSide(
                color: enabled
                    ? scheme.primary
                    : borderColor.withValues(alpha: 0.4),
                width: 1.5,
              ),
              shape: shape,
            ),
            child: label,
          )
        : OutlinedButton(
            key: const ValueKey('camera_upside_down_button'),
            onPressed: enabled ? onPressed : null,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              backgroundColor: backgroundColor,
              foregroundColor: scheme.primary,
              side: BorderSide(
                color:
                    enabled ? borderColor : borderColor.withValues(alpha: 0.4),
              ),
              shape: shape,
            ),
            child: label,
          );

    return Tooltip(
      message: 'Caméra montée à l\'envers',
      child: Semantics(
        toggled: value,
        button: true,
        child: button,
      ),
    );
  }
}
