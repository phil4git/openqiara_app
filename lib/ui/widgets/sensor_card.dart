import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../models/openqiara_models.dart';
import '../../services/openqiara_client.dart';

class SensorCard extends StatefulWidget {
  final Sensor sensor;
  final Future<void> Function(bool value) onToggleNightAllowed;
  final Future<void> Function(bool value) onToggleInstant;
  final Future<void> Function(String newLabel) onRename;
  final Future<void> Function() onDelete;
  final Future<void> Function()? onTestSiren;

  const SensorCard({
    super.key,
    required this.sensor,
    required this.onToggleNightAllowed,
    required this.onToggleInstant,
    required this.onRename,
    required this.onDelete,
    this.onTestSiren,
  });

  @override
  State<SensorCard> createState() => _SensorCardState();
}

class _SensorCardState extends State<SensorCard> {
  bool _expanded = false;
  bool _busy = false;

  IconData _sensorIcon(Sensor s) {
    switch (s.type.toUpperCase()) {
      case 'DWS':
        return s.open == true
            ? Icons.sensor_door_outlined
            : Icons.door_front_door_outlined;
      case 'PIR':
        return s.motion == true ? Icons.directions_run : Icons.wifi;
      case 'SRN':
        return Icons.notifications_active_outlined;
      case 'KPD':
        return Icons.dialpad_outlined;
      default:
        return Icons.sensors;
    }
  }

  IconData _batteryIcon(Sensor s) {
    if (s.isBatteryLow) return Icons.battery_alert;
    if (!s.hasKnownBattery) return Icons.battery_unknown;
    final level = s.battery!;
    if (level >= 90) return Icons.battery_full;
    if (level >= 70) return Icons.battery_5_bar;
    if (level >= 45) return Icons.battery_3_bar;
    return Icons.battery_2_bar;
  }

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

  Future<void> _showRenameDialog() async {
    final currentLabel =
        widget.sensor.raw['label']?.toString() ?? widget.sensor.label;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameSensorDialog(initialLabel: currentLabel),
    );

    if (result == null || !mounted) return;
    await _runAction(() => widget.onRename(result));
  }

  Future<void> _showDeleteDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer le capteur ?'),
        content: Text(
          'Voulez-vous vraiment supprimer « ${widget.sensor.label} » ?\n\n'
          'Il ne sera plus suivi par OpenQiara (pour qu\'il cesse d\'émettre, '
          'réinitialisez physiquement le capteur).',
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

    if (confirmed != true || !mounted) return;
    await _runAction(widget.onDelete);
  }

  Future<void> _testSiren() async {
    final handler = widget.onTestSiren;
    if (handler == null) return;
    await _runAction(() async {
      await handler();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Test de la sirène lancé (son discret).'),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sensor;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final isUnreachable = s.reachable == false;
    final statePillText =
        isUnreachable ? 'Dernier état · ${s.stateLabel}' : s.stateLabel;

    final iconBoxBg =
        isDark ? const Color(0xFF12151E) : scheme.surfaceContainerHighest;
    final pillBg =
        isDark ? const Color(0xFF10131C) : scheme.surfaceContainerHighest;
    final dividerColor =
        isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;
    final buttonBg = isDark ? const Color(0xFF151822) : null;
    final buttonBorderColor =
        isDark ? const Color(0xFF2B3143) : scheme.outlineVariant;

    final batteryColor = s.isBatteryLow
        ? const Color(0xFFF5B74F)
        : scheme.onSurfaceVariant;

    final batteryText = s.isBatteryLow
        ? 'Pile faible · ${s.batteryLabel}'
        : 'Batterie · ${s.batteryLabel}';
    final isSiren = s.type.toUpperCase() == 'SRN';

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
                      _sensorIcon(s),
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
                          s.label,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.typeLabel,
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
                          statePillText,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: s.isAlertState
                                ? Colors.orangeAccent
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (isUnreachable)
                        const Text(
                          'Injoignable',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF27474),
                          ),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _batteryIcon(s),
                            size: 14,
                            color: batteryColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            batteryText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: s.isBatteryLow
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: batteryColor,
                            ),
                          ),
                        ],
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
                  if (!isSiren) ...[
                    const SizedBox(height: 8),
                    _SensorOptionCheckbox(
                      value: s.nightAllowed,
                      title: 'Autoriser en mode nuit',
                      subtitle: 'Ne déclenche pas l\'alarme en mode nuit',
                      enabled: !_busy,
                      onChanged: (next) =>
                          _runAction(() => widget.onToggleNightAllowed(next)),
                    ),
                    const SizedBox(height: 6),
                    _SensorOptionCheckbox(
                      value: s.instant,
                      title: 'Déclenchement instantané',
                      subtitle:
                          'Sonne sans délai d\'entrée, pour une fenêtre par exemple',
                      enabled: !_busy,
                      onChanged: (next) =>
                          _runAction(() => widget.onToggleInstant(next)),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (isSiren)
                        OutlinedButton(
                          onPressed: (_busy || widget.onTestSiren == null)
                              ? null
                              : _testSiren,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            backgroundColor: buttonBg,
                            foregroundColor: scheme.primary,
                            side: BorderSide(color: buttonBorderColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'Tester la sirène',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      OutlinedButton(
                        onPressed: _busy ? null : _showRenameDialog,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          backgroundColor: buttonBg,
                          foregroundColor: scheme.primary,
                          side: BorderSide(color: buttonBorderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Renommer',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: _busy ? null : _showDeleteDialog,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          backgroundColor: buttonBg,
                          foregroundColor: isDark
                              ? const Color(0xFFF27474)
                              : scheme.error,
                          side: BorderSide(color: buttonBorderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Supprimer',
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

class _RenameSensorDialog extends StatefulWidget {
  final String initialLabel;

  const _RenameSensorDialog({required this.initialLabel});

  @override
  State<_RenameSensorDialog> createState() => _RenameSensorDialogState();
}

class _RenameSensorDialogState extends State<_RenameSensorDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialLabel);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Renommer le capteur'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Nom du capteur',
          hintText: 'Ex. Porte d\'entrée',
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

class _SensorOptionCheckbox extends StatelessWidget {
  final bool value;
  final String title;
  final String subtitle;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _SensorOptionCheckbox({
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
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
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
