import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../models/openqiara_models.dart';
import '../../services/openqiara_client.dart';

class CameraSensorCard extends StatefulWidget {
  final CameraSensorState camera;
  final Future<void> Function(bool allowed)? onToggleNightAllowed;
  final Future<void> Function(bool manual)? onToggleManualShutter;
  final Future<void> Function()? onOpenShutter;
  final Future<void> Function()? onCloseShutter;

  const CameraSensorCard({
    super.key,
    required this.camera,
    required this.onToggleNightAllowed,
    this.onToggleManualShutter,
    this.onOpenShutter,
    this.onCloseShutter,
  });

  @override
  State<CameraSensorCard> createState() => _CameraSensorCardState();
}

class _CameraSensorCardState extends State<CameraSensorCard> {
  bool _expanded = false;
  bool _busy = false;

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on DioException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(OpenQiaraClient.formatDioError(e))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cam = widget.camera;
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

    final canEditNight =
        !_busy && widget.onToggleNightAllowed != null && !cam.isManualShutter;
    final canEditManual = !_busy && widget.onToggleManualShutter != null;
    final canManualOpen =
        !_busy && cam.isManualShutter && widget.onOpenShutter != null;
    final canManualClose =
        !_busy && cam.isManualShutter && widget.onCloseShutter != null;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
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
                      cam.shutterOpen == false
                          ? Icons.videocam_off_outlined
                          : Icons.videocam_outlined,
                      size: 22,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Caméra',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Détecteur de mouvement',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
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
                          cam.motionLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cam.motion == true
                                ? Colors.orangeAccent
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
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
                          cam.shutterLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Divider(height: 1, color: dividerColor),
                  const SizedBox(height: 8),
                  _CameraOptionCheckbox(
                    value: cam.nightAllowed,
                    title: 'Autoriser en mode nuit',
                    subtitle: 'Ne déclenche pas l\'alarme en mode nuit',
                    enabled: canEditNight,
                    onChanged: (next) =>
                        _runAction(() => widget.onToggleNightAllowed!(next)),
                  ),
                  const SizedBox(height: 6),
                  _CameraOptionCheckbox(
                    value: cam.isManualShutter,
                    title: 'Mode manuel du cache objectif',
                    subtitle: 'Le cache ne suit plus automatiquement l\'alarme',
                    enabled: canEditManual,
                    onChanged: (next) =>
                        _runAction(() => widget.onToggleManualShutter!(next)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: canManualOpen
                            ? () => _runAction(widget.onOpenShutter!)
                            : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          backgroundColor: buttonBg,
                          foregroundColor: scheme.primary,
                          side: BorderSide(
                            color: canManualOpen
                                ? buttonBorderColor
                                : buttonBorderColor.withValues(alpha: 0.4),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Ouvrir',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: canManualClose
                            ? () => _runAction(widget.onCloseShutter!)
                            : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          backgroundColor: buttonBg,
                          foregroundColor: scheme.primary,
                          side: BorderSide(
                            color: canManualClose
                                ? buttonBorderColor
                                : buttonBorderColor.withValues(alpha: 0.4),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Fermer',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CameraOptionCheckbox extends StatelessWidget {
  final bool value;
  final String title;
  final String subtitle;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _CameraOptionCheckbox({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final disabledColor = scheme.onSurface.withValues(alpha: 0.38);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                onChanged: enabled
                    ? (next) {
                        if (next != null) onChanged(next);
                      }
                    : null,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: enabled ? null : disabledColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: enabled ? scheme.onSurfaceVariant : disabledColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
