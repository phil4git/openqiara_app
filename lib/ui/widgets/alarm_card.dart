import 'package:material_ui/material_ui.dart';
import '../../models/openqiara_models.dart';

class AlarmCard extends StatelessWidget {
  final AlarmStatus? alarm;
  final bool commandInProgress;
  final ValueChanged<AlarmCommand> onCommand;

  const AlarmCard({
    super.key,
    required this.alarm,
    required this.commandInProgress,
    required this.onCommand,
  });

  Color _accentColor(BuildContext context, AlarmStateValue state) {
    switch (state) {
      case AlarmStateValue.disarmed:
      case AlarmStateValue.armedAway:
      case AlarmStateValue.armedNight:
        return Theme.of(context).colorScheme.primary;
      case AlarmStateValue.arming:
      case AlarmStateValue.pending:
        return Colors.amber;
      case AlarmStateValue.triggered:
        return Colors.redAccent;
      case AlarmStateValue.unknown:
        return Theme.of(context).colorScheme.outline;
    }
  }

  IconData _stateIcon(AlarmStateValue state) {
    switch (state) {
      case AlarmStateValue.triggered:
        return Icons.gpp_bad_outlined;
      case AlarmStateValue.pending:
      case AlarmStateValue.arming:
        return Icons.shield_outlined;
      case AlarmStateValue.armedNight:
        return Icons.verified_user_outlined;
      case AlarmStateValue.armedAway:
      case AlarmStateValue.disarmed:
      case AlarmStateValue.unknown:
        return Icons.verified_user_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final state = alarm?.state ?? AlarmStateValue.unknown;
    final accent = _accentColor(context, state);

    final isArmedOrActive = state == AlarmStateValue.armedAway ||
        state == AlarmStateValue.armedNight ||
        state == AlarmStateValue.arming ||
        state == AlarmStateValue.pending ||
        state == AlarmStateValue.triggered;

    final stateTitle = alarm?.timerRemaining != null
        ? '${state.label} (${alarm!.timerRemaining}s)'
        : state.label;

    final cardBg = isDark ? const Color(0xFF191C26) : scheme.surface;
    final borderColor = isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(_stateIcon(state), size: 30, color: accent),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Alarme',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                stateTitle,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _AlarmActionButton(
                            label: 'Armer total',
                            highlighted: !isArmedOrActive,
                            disabled: commandInProgress,
                            onPressed: () => onCommand(AlarmCommand.armAway),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _AlarmActionButton(
                            label: 'Armer nuit',
                            highlighted: false,
                            disabled: commandInProgress,
                            onPressed: () => onCommand(AlarmCommand.armNight),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _AlarmActionButton(
                            label: 'Désarmer',
                            highlighted: isArmedOrActive,
                            disabled: commandInProgress,
                            onPressed: () => onCommand(AlarmCommand.disarm),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlarmActionButton extends StatelessWidget {
  final String label;
  final bool highlighted;
  final bool disabled;
  final VoidCallback onPressed;

  const _AlarmActionButton({
    required this.label,
    required this.highlighted,
    required this.disabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );

    final child = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        label,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
      ),
    );

    if (highlighted) {
      return FilledButton(
        onPressed: disabled ? null : onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          shape: shape,
        ),
        child: child,
      );
    }

    return OutlinedButton(
      onPressed: disabled ? null : onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        shape: shape,
        backgroundColor: isDark ? const Color(0xFF151822) : null,
        foregroundColor: scheme.onSurface,
        side: BorderSide(
          color: isDark ? const Color(0xFF2B3143) : scheme.outlineVariant,
        ),
      ),
      child: child,
    );
  }
}
