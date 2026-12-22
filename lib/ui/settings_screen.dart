import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_settings.dart';
import '../models/openqiara_models.dart';
import '../providers/app_providers.dart';
import '../services/ip_resolver_client.dart';
import '../services/openqiara_client.dart';
import 'qr_scanner_screen.dart';

/// Formulaire de réglages réutilisable (intégré dans l'onglet Réglages ou un écran dédié).
class SettingsForm extends ConsumerStatefulWidget {
  final VoidCallback? onSaved;

  const SettingsForm({super.key, this.onSaved});

  @override
  ConsumerState<SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<SettingsForm> {
  final _sirenFormKey = GlobalKey<FormState>();
  late final TextEditingController _armingDelayCtrl;
  late final TextEditingController _pendingDelayCtrl;
  late final TextEditingController _wailDurationCtrl;
  String _serverId = '';
  String _adminPassword = '';
  bool _backgroundMonitoring = true;
  CameraConnectionMode _connectionMode = CameraConnectionMode.dynamicIdIpOq;
  String _directBaseUrl = '';
  String _localCameraIp = '';
  bool _hydrated = false;
  bool _sirenHydrated = false;
  bool _systemBusy = false;

  @override
  void initState() {
    super.initState();
    final current = ref.read(settingsProvider).valueOrNull;
    _hydrated = current != null;
    final initial = current ?? const AppSettings.empty();
    _serverId = initial.serverId;
    _adminPassword = initial.adminPassword;
    _backgroundMonitoring = initial.backgroundMonitoring;
    _connectionMode = initial.connectionMode;
    _directBaseUrl = initial.directBaseUrl;
    _localCameraIp = initial.knownLocalCameraIp;

    final sirenCfg = ref.read(openQiaraProvider).sirenConfig;
    _sirenHydrated = sirenCfg.armingDelaySeconds != null ||
        sirenCfg.pendingDelaySeconds != null ||
        sirenCfg.wailDurationSeconds != null;
    _armingDelayCtrl = TextEditingController(
      text: sirenCfg.armingDelaySeconds?.toString() ?? '',
    );
    _pendingDelayCtrl = TextEditingController(
      text: sirenCfg.pendingDelaySeconds?.toString() ?? '',
    );
    _wailDurationCtrl = TextEditingController(
      text: sirenCfg.wailDurationSeconds?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _armingDelayCtrl.dispose();
    _pendingDelayCtrl.dispose();
    _wailDurationCtrl.dispose();
    super.dispose();
  }

  Future<void> _persistAndReconnect({
    String? serverId,
    String? adminPassword,
    bool? backgroundMonitoring,
    CameraConnectionMode? connectionMode,
    String? directBaseUrl,
    String? localCameraIp,
    String? feedbackMessage,
  }) async {
    final nextServerId = serverId != null
        ? IpResolverClient.normalizeServerId(serverId)
        : _serverId;
    final nextPassword = adminPassword ?? _adminPassword;
    final nextBg = backgroundMonitoring ?? _backgroundMonitoring;
    final nextMode = connectionMode ?? _connectionMode;
    final nextDirectUrl = directBaseUrl ?? _directBaseUrl;
    final nextLocalIp = localCameraIp ?? _localCameraIp;

    setState(() {
      _serverId = nextServerId;
      _adminPassword = nextPassword;
      _backgroundMonitoring = nextBg;
      _connectionMode = nextMode;
      _directBaseUrl = nextDirectUrl;
      _localCameraIp = nextLocalIp;
    });

    final next = AppSettings(
      serverId: nextServerId,
      adminPassword: nextPassword,
      backgroundMonitoring: nextBg,
      connectionMode: nextMode,
      directBaseUrl: nextDirectUrl,
      localCameraIp: nextLocalIp,
    );
    await ref.read(settingsProvider.notifier).updateSettings(next);
    if (!mounted) return;
    if (widget.onSaved != null) {
      widget.onSaved!();
    } else if (feedbackMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(feedbackMessage)),
      );
    }
  }

  Future<void> _startCameraAssociation() async {
    final result = await showCameraAssociationDialog(
      context,
      adminPassword: _adminPassword,
      initialLocalIp: _localCameraIp,
    );
    if (result == null || !mounted) return;
    await _persistAndReconnect(
      serverId: result.serverId,
      adminPassword: result.adminPassword,
      connectionMode: result.connectionMode,
      directBaseUrl: result.directBaseUrl,
      localCameraIp: result.localCameraIp,
      feedbackMessage: 'Association à la caméra OpenQiara terminée.',
    );
  }

  Future<void> _toggleBackgroundMonitoring(bool enabled) async {
    await _persistAndReconnect(
      backgroundMonitoring: enabled,
      feedbackMessage: enabled
          ? 'Exécution en arrière-plan activée.'
          : 'Exécution en arrière-plan désactivée.',
    );
  }

  Future<void> _runSystemAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    if (_systemBusy) return;
    setState(() => _systemBusy = true);
    try {
      await action();
      if (mounted && successMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(successMessage)),
        );
      }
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
      if (mounted) setState(() => _systemBusy = false);
    }
  }

  Future<void> _toggleAutoUpdate(bool enabled) async {
    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).setAutoUpdate(enabled),
      successMessage: enabled
          ? 'Mises à jour de la caméra activées.'
          : 'Mises à jour de la caméra désactivées.',
    );
  }

  Future<void> _toggleCameraUpsideDown(bool upsideDown) async {
    await _runSystemAction(
      () => ref
          .read(openQiaraProvider.notifier)
          .setCameraUpsideDown(upsideDown),
      successMessage: upsideDown
          ? 'Image de la caméra retournée (180°).'
          : 'Orientation normale de la caméra rétablie.',
    );
  }

  Future<void> _toggleHomeKit(bool currentlyEnabled) async {
    final nextEnabled = !currentlyEnabled;
    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).setHomeKitEnabled(nextEnabled),
      successMessage: nextEnabled ? 'HomeKit activé.' : 'HomeKit désactivé.',
    );
  }

  Future<void> _saveSirenTimings() async {
    if (!_sirenFormKey.currentState!.validate()) return;
    final arming = int.parse(_armingDelayCtrl.text.trim());
    final pending = int.parse(_pendingDelayCtrl.text.trim());
    final wail = int.parse(_wailDurationCtrl.text.trim());

    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).updateSirenTimings(
            armingDelaySeconds: arming,
            pendingDelaySeconds: pending,
            wailDurationSeconds: wail,
          ),
      successMessage: 'Délais et durée de la sirène enregistrés.',
    );
  }

  Future<void> _toggleSirenDelayBeeps(bool enabled) async {
    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).setSirenDelayBeeps(enabled),
      successMessage: enabled
          ? 'Bips pendant les délais activés.'
          : 'Bips pendant les délais désactivés.',
    );
  }

  Future<void> _toggleSirenDisabled(bool disabled) async {
    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).setSirenDisabled(disabled),
      successMessage: disabled ? 'Sirène désactivée.' : 'Sirène réactivée.',
    );
  }

  Future<void> _testSiren() async {
    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).testSiren(),
      successMessage: 'Test de la sirène lancé (son discret).',
    );
  }

  Future<void> _showChangeAdminPasswordDialog() async {
    final newPassword = await showDialog<String>(
      context: context,
      builder: (_) => const _ChangeAdminPasswordDialog(),
    );
    if (newPassword == null || !mounted) return;

    await _runSystemAction(
      () async {
        await ref
            .read(openQiaraProvider.notifier)
            .changeAdminPassword(newPassword);
        if (mounted) {
          _adminPassword = newPassword;
        }
      },
      successMessage:
          'Mot de passe admin de la caméra mis à jour. Reconnexion en cours...',
    );
  }

  Future<void> _confirmRebootCamera() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Redémarrer la caméra ?'),
        content: const Text(
          'La caméra et la surveillance SSE seront brièvement interrompues '
          'pendant le redémarrage.',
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
            child: const Text('Redémarrer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _runSystemAction(
      () => ref.read(openQiaraProvider.notifier).rebootCamera(),
      successMessage: 'Commande de redémarrage envoyée à la caméra.',
    );
  }

  /// Formate l'ID en minuscules sur une seule ligne.
  String _formatIdSingleLine(String id) {
    final trimmed = id.trim().toLowerCase();
    return trimmed.isEmpty ? 'Non configuré' : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final appState = ref.watch(openQiaraProvider);
    final isConfigured = appState.connection != ConnectionStatus.unconfigured;

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final loaded = next.valueOrNull;
      if (loaded == null) return;
      final loadedLocalIp = loaded.knownLocalCameraIp;
      final changed = !_hydrated ||
          _serverId != loaded.serverId ||
          _adminPassword != loaded.adminPassword ||
          _backgroundMonitoring != loaded.backgroundMonitoring ||
          _connectionMode != loaded.connectionMode ||
          _directBaseUrl != loaded.directBaseUrl ||
          _localCameraIp != loadedLocalIp;
      if (changed) {
        _hydrated = true;
        setState(() {
          _serverId = loaded.serverId;
          _adminPassword = loaded.adminPassword;
          _backgroundMonitoring = loaded.backgroundMonitoring;
          _connectionMode = loaded.connectionMode;
          _directBaseUrl = loaded.directBaseUrl;
          _localCameraIp = loadedLocalIp;
        });
      }
    });

    ref.listen<SirenConfigState>(
      openQiaraProvider.select((s) => s.sirenConfig),
      (_, next) {
        final hasValues = next.armingDelaySeconds != null ||
            next.pendingDelaySeconds != null ||
            next.wailDurationSeconds != null;
        if (!_sirenHydrated && hasValues) {
          _sirenHydrated = true;
          _armingDelayCtrl.text = next.armingDelaySeconds?.toString() ?? '';
          _pendingDelayCtrl.text = next.pendingDelaySeconds?.toString() ?? '';
          _wailDurationCtrl.text = next.wailDurationSeconds?.toString() ?? '';
        }
      },
    );

    final sirenCfg = appState.sirenConfig;
    final isSirenLocked =
        SirenConfigState.isLockedForAlarmState(appState.alarm?.state);

    final inputFill =
        isDark ? const Color(0xFF12151E) : scheme.surfaceContainerLowest;
    final borderColor =
        isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: borderColor),
    );
    final buttonBg =
        isDark ? const Color(0xFF151822) : scheme.surfaceContainerLow;
    final buttonBorderColor =
        isDark ? const Color(0xFF2B3143) : scheme.outlineVariant;
    const dangerRed = Color(0xFFE53935);

    ButtonStyle settingsButtonStyle({
      required bool enabled,
      bool danger = false,
      EdgeInsetsGeometry? padding,
    }) {
      return OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: padding,
        backgroundColor: buttonBg,
        foregroundColor: danger ? dangerRed : scheme.onSurface,
        side: BorderSide(
          color: enabled
              ? buttonBorderColor
              : buttonBorderColor.withValues(alpha: 0.4),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      );
    }

    final canUseSystemActions = isConfigured && !_systemBusy;
    final hasServerId = _serverId.trim().isNotEmpty;
    final cameraUrl = (appState.resolvedBaseUrl != null &&
            appState.resolvedBaseUrl!.trim().isNotEmpty)
        ? appState.resolvedBaseUrl!.trim()
        : _directBaseUrl.trim();
    final hasCameraUrl = cameraUrl.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Réglages',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Connexion OpenQiara',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'ID de la caméra OpenQiara',
                    filled: true,
                    fillColor: inputFill,
                    border: inputBorder,
                    enabledBorder: inputBorder,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.center,
                      child: Text(
                        _formatIdSingleLine(_serverId),
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: hasServerId ? 'monospace' : null,
                          fontSize: 16,
                          fontWeight:
                              hasServerId ? FontWeight.w600 : FontWeight.w400,
                          color: hasServerId
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'URL de la caméra OpenQiara',
                    filled: true,
                    fillColor: inputFill,
                    border: inputBorder,
                    enabledBorder: inputBorder,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.center,
                      child: Text(
                        hasCameraUrl ? cameraUrl : 'Non configurée',
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: hasCameraUrl ? 'monospace' : null,
                          fontSize: 16,
                          fontWeight:
                              hasCameraUrl ? FontWeight.w600 : FontWeight.w400,
                          color: hasCameraUrl
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _startCameraAssociation,
                  style: settingsButtonStyle(
                    enabled: true,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: const Icon(Icons.link, size: 18),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Associer la caméra OpenQiara',
                      maxLines: 1,
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_systemBusy) const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Caméra',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: appState.cameraUpsideDown ?? false,
                      onChanged: canUseSystemActions
                          ? _toggleCameraUpsideDown
                          : null,
                      title: const Text('Caméra montée à l\'envers'),
                      subtitle: const Text(
                        'Retourne l\'image de 180° sur tous les flux',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_systemBusy) const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _sirenFormKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Sirène',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _armingDelayCtrl,
                              enabled: canUseSystemActions,
                              keyboardType: TextInputType.number,
                              maxLength: 3,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                counterText: '',
                                labelText: 'Délai de sortie',
                                helperText: '0 à 255 s',
                                suffixText: 's',
                                filled: true,
                                fillColor: inputFill,
                                border: inputBorder,
                                enabledBorder: inputBorder,
                              ),
                              validator: (v) {
                                final n = int.tryParse(v?.trim() ?? '');
                                if (n == null || n < 0 || n > 255) {
                                  return '0 à 255 s';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _pendingDelayCtrl,
                              enabled: canUseSystemActions,
                              keyboardType: TextInputType.number,
                              maxLength: 3,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                counterText: '',
                                labelText: 'Délai d\'entrée',
                                helperText: '0 à 255 s',
                                suffixText: 's',
                                filled: true,
                                fillColor: inputFill,
                                border: inputBorder,
                                enabledBorder: inputBorder,
                              ),
                              validator: (v) {
                                final n = int.tryParse(v?.trim() ?? '');
                                if (n == null || n < 0 || n > 255) {
                                  return '0 à 255 s';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _wailDurationCtrl,
                        enabled: canUseSystemActions,
                        keyboardType: TextInputType.number,
                        maxLength: 3,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: InputDecoration(
                          counterText: '',
                          labelText: 'Durée de l\'alarme',
                          helperText: '1 à 510 s (comptée par pas de 2 s)',
                          suffixText: 's',
                          filled: true,
                          fillColor: inputFill,
                          border: inputBorder,
                          enabledBorder: inputBorder,
                        ),
                        validator: (v) {
                          final n = int.tryParse(v?.trim() ?? '');
                          if (n == null || n < 1 || n > 510) {
                            return '1 à 510 s';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed:
                            canUseSystemActions ? _saveSirenTimings : null,
                        style: settingsButtonStyle(
                          enabled: canUseSystemActions,
                        ),
                        icon: const Icon(Icons.timer_outlined, size: 18),
                        label: const Text(
                          'Enregistrer les délais',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Divider(height: 1, color: borderColor),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: sirenCfg.delayBeeps,
                        onChanged: (canUseSystemActions &&
                                !isSirenLocked &&
                                !sirenCfg.sirenDisabled)
                            ? _toggleSirenDelayBeeps
                            : null,
                        title: const Text('Bip délais'),
                        subtitle: const Text(
                          'Active les bips pendant les délais d\'entrée et de sortie',
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: sirenCfg.sirenDisabled,
                        onChanged: (canUseSystemActions && !isSirenLocked)
                            ? _toggleSirenDisabled
                            : null,
                        title: const Text('Désactiver la sirène'),
                        subtitle: const Text(
                          'Désactive complètement la sirène (bips et alarme)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: (canUseSystemActions && !isSirenLocked)
                            ? _testSiren
                            : null,
                        style: settingsButtonStyle(
                          enabled: canUseSystemActions && !isSirenLocked,
                        ),
                        icon: const Icon(Icons.volume_up_outlined),
                        label: const Text(
                          'Tester la sirène',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (isSirenLocked) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Désarmez l\'alarme pour modifier ces options ou tester la sirène.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_systemBusy) const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Système',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Version d\'openqiarad',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            appState.status?.version ?? '—',
                            textAlign: TextAlign.end,
                            softWrap: true,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _backgroundMonitoring,
                      onChanged: _toggleBackgroundMonitoring,
                      title: const Text('Exécution en arrière-plan (Android)'),
                      subtitle: const Text(
                        'Réception des alarmes même écran verrouillé',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: appState.autoUpdateEnabled ?? false,
                      onChanged:
                          canUseSystemActions ? _toggleAutoUpdate : null,
                      title: const Text(
                        'Activer les mises à jour de la caméra',
                      ),
                      subtitle: const Text(
                        'Vérifie toutes les 6 h et installe uniquement alarme désarmée',
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: borderColor),
                    ),
                    OutlinedButton.icon(
                      onPressed: canUseSystemActions
                          ? () =>
                              _toggleHomeKit(appState.homeKitEnabled == true)
                          : null,
                      style: settingsButtonStyle(
                        enabled: canUseSystemActions,
                        danger: true,
                      ),
                      icon: const Icon(Icons.home_outlined),
                      label: Text(
                        appState.homeKitEnabled == true
                            ? 'Désactiver HomeKit'
                            : 'Activer HomeKit',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: canUseSystemActions
                          ? _showChangeAdminPasswordDialog
                          : null,
                      style: settingsButtonStyle(
                        enabled: canUseSystemActions,
                        danger: true,
                      ),
                      icon: const Icon(Icons.lock_reset),
                      label: const Text(
                        'Changer le mot de passe admin',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed:
                          canUseSystemActions ? _confirmRebootCamera : null,
                      style: settingsButtonStyle(
                        enabled: canUseSystemActions,
                        danger: true,
                      ),
                      icon: const Icon(Icons.restart_alt),
                      label: const Text(
                        'Redémarrer la caméra',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class CameraAssociationResult {
  final String serverId;
  final String adminPassword;
  final CameraConnectionMode connectionMode;
  final String directBaseUrl;
  final String localCameraIp;

  const CameraAssociationResult({
    required this.serverId,
    required this.adminPassword,
    required this.connectionMode,
    required this.directBaseUrl,
    required this.localCameraIp,
  });
}

/// Indique si le parcours d'association doit être lancé automatiquement au démarrage
/// (aucune URL de caméra configurée ni résoluble).
bool shouldLaunchAssociationOnStartup(AppSettings settings) =>
    !settings.isConfigured;

/// Ouvre la popup du parcours d'association de la caméra OpenQiara.
Future<CameraAssociationResult?> showCameraAssociationDialog(
  BuildContext context, {
  String adminPassword = '',
  String initialLocalIp = '',
}) {
  return showDialog<CameraAssociationResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AssociateCameraDialog(
      adminPassword: adminPassword,
      initialLocalIp: initialLocalIp,
    ),
  );
}

enum _AssociationStep {
  enterId,
  checkCameraConnection,
  adminPassword,
  connectionMode,
  natPortForwarding,
  declareId,
}

class _AssociateCameraDialog extends ConsumerStatefulWidget {
  final String adminPassword;
  final String initialLocalIp;

  const _AssociateCameraDialog({
    required this.adminPassword,
    this.initialLocalIp = '',
  });

  @override
  ConsumerState<_AssociateCameraDialog> createState() =>
      _AssociateCameraDialogState();
}

class _AssociateCameraDialogState
    extends ConsumerState<_AssociateCameraDialog> {
  static const String _defaultLocalUrl = 'http://openqiara.local';

  final _fixedIpCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  late final TextEditingController _localIpCtrl = TextEditingController(
    text: IpResolverClient.extractCleanHost(widget.initialLocalIp),
  );
  final _step3FormKey = GlobalKey<FormState>();
  final _newAdminPasswordCtrl = TextEditingController();
  final _confirmAdminPasswordCtrl = TextEditingController();
  final _existingAdminPasswordCtrl = TextEditingController();

  _AssociationStep _step = _AssociationStep.enterId;
  bool _cancelled = false;

  // Étape 1 : ID caméra
  String _validatedId = '';

  // Étape 2 : vérification de connectivité locale
  bool _step2Busy = false;
  String? _step2Error;
  String? _localIpValidationError;
  String _validatedLocalCameraIp = '';
  String _validatedLocalCameraUrl = '';

  // Étape 3 : mot de passe admin (création si absent, saisie si configuré)
  bool _step3CreatePasswordMode = false;
  bool _step3Busy = false;
  String? _step3Error;
  bool _obscureNewAdminPassword = true;
  bool _obscureConfirmAdminPassword = true;
  bool _obscureExistingAdminPassword = true;
  late String _validatedAdminPassword = widget.adminPassword;

  // Étape 4 : choix du mode de connexion (4 options)
  CameraConnectionMode? _selectedMode;

  // Étape 6 : déclaration OpenQiara / finalisation
  bool _step4Busy = false;
  bool _step4Success = false;
  String? _step4Error;
  CameraConnectionMode _finalMode = CameraConnectionMode.dynamicIdIpOq;
  String _finalDirectBaseUrl = '';

  bool get _isIdValid => IpResolverClient.isValidServerId(_idCtrl.text);

  bool get _isStep4ModeValid => switch (_selectedMode) {
        CameraConnectionMode.localOnly => true,
        CameraConnectionMode.fixedPublicIp =>
          IpResolverClient.isValidIpAddress(_fixedIpCtrl.text),
        CameraConnectionMode.domainName =>
          IpResolverClient.isValidDomainName(_domainCtrl.text),
        CameraConnectionMode.dynamicIdIpOq => true,
        null => false,
      };

  @override
  void dispose() {
    _cancelled = true;
    _fixedIpCtrl.dispose();
    _domainCtrl.dispose();
    _idCtrl.dispose();
    _localIpCtrl.dispose();
    _newAdminPasswordCtrl.dispose();
    _confirmAdminPasswordCtrl.dispose();
    _existingAdminPasswordCtrl.dispose();
    super.dispose();
  }

  void _cancelFlow() {
    _cancelled = true;
    Navigator.of(context).pop();
  }

  Future<void> _scanQrCodeInStep1() async {
    final scannedId = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (scannedId == null || !mounted || _cancelled) return;
    final normalized = IpResolverClient.normalizeServerId(scannedId);
    setState(() {
      _idCtrl.text = normalized;
      _idCtrl.selection = TextSelection.collapsed(offset: normalized.length);
    });
  }

  void _validateStep1Id() {
    if (!_isIdValid) return;
    setState(() {
      _validatedId = IpResolverClient.normalizeServerId(_idCtrl.text);
      _step = _AssociationStep.checkCameraConnection;
      _step2Busy = false;
      _step2Error = null;
      _localIpValidationError = null;
    });
  }

  Future<void> _checkCameraConnection() async {
    if (_step2Busy) return;

    final rawManualIp = _localIpCtrl.text.trim();
    String targetUrl;
    if (rawManualIp.isNotEmpty) {
      targetUrl = OpenQiaraClient.normalizeLocalCameraUrl(rawManualIp);
      final uri = Uri.tryParse(targetUrl);
      if (uri == null || uri.host.isEmpty) {
        setState(() {
          _localIpValidationError =
              'Adresse IP invalide (ex. 192.168.1.50).';
        });
        return;
      }
    } else {
      targetUrl = _defaultLocalUrl;
    }

    setState(() {
      _step2Busy = true;
      _step2Error = null;
      _localIpValidationError = null;
    });

    try {
      final probe = ref.read(localCameraProbeProvider);
      final result = await probe(
        targetUrl,
        adminPassword: widget.adminPassword,
      );
      if (!mounted || _cancelled) return;
      final resolvedLocalIp = IpResolverClient.extractCleanHost(result.cameraIp);
      if (resolvedLocalIp.isNotEmpty) {
        await ref
            .read(settingsProvider.notifier)
            .saveLocalCameraIp(resolvedLocalIp);
      }
      if (!mounted || _cancelled) return;

      final localUrl = resolvedLocalIp.isNotEmpty
          ? IpResolverClient.buildLocalCameraBaseUrl(resolvedLocalIp)
          : targetUrl;

      setState(() {
        _step2Busy = false;
        _validatedLocalCameraIp = resolvedLocalIp;
        _validatedLocalCameraUrl = localUrl;
        _step3Busy = false;

        switch (result.authState) {
          case CameraAuthProbeState.authenticated:
            _validatedAdminPassword = widget.adminPassword;
            _step3Error = null;
            _step = _AssociationStep.connectionMode;
            break;
          case CameraAuthProbeState.noPasswordRequired:
            _step3CreatePasswordMode = true;
            _newAdminPasswordCtrl.clear();
            _confirmAdminPasswordCtrl.clear();
            _step3Error = null;
            _step = _AssociationStep.adminPassword;
            break;
          case CameraAuthProbeState.passwordRequired:
            _step3CreatePasswordMode = false;
            _existingAdminPasswordCtrl.clear();
            _step3Error = widget.adminPassword.isNotEmpty
                ? 'Le mot de passe enregistré a été refusé par la caméra.'
                : null;
            _step = _AssociationStep.adminPassword;
            break;
        }
      });
    } catch (e) {
      if (!mounted || _cancelled) return;
      final details = e is DioException
          ? OpenQiaraClient.formatDioError(e)
          : e.toString();
      setState(() {
        _step2Busy = false;
        _step2Error = targetUrl == _defaultLocalUrl
            ? 'L\'application n\'a pas pu trouver la caméra sur le réseau. '
                'Saisir l\'IP locale de la caméra'
            : 'Impossible de joindre $targetUrl/api/v1/status ($details). '
                'Vérifiez le réseau Wi-Fi et l\'IP locale de la caméra.';
      });
    }
  }

  Future<void> _validateStep3AdminPassword() async {
    if (_step3Busy) return;
    if (!(_step3FormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _step3Busy = true;
      _step3Error = null;
    });

    if (_step3CreatePasswordMode) {
      final newPassword = _newAdminPasswordCtrl.text;
      try {
        await ref.read(localCameraSetAdminPasswordProvider)(
          _validatedLocalCameraUrl,
          newPassword,
        );
        if (!mounted || _cancelled) return;
        setState(() {
          _step3Busy = false;
          _validatedAdminPassword = newPassword;
          _step = _AssociationStep.connectionMode;
        });
      } catch (e) {
        if (!mounted || _cancelled) return;
        final details = e is DioException
            ? OpenQiaraClient.formatDioError(e)
            : e.toString();
        setState(() {
          _step3Busy = false;
          _step3Error =
              'Impossible de configurer le mot de passe admin ($details).';
        });
      }
      return;
    }

    final candidatePassword = _existingAdminPasswordCtrl.text;
    try {
      final result = await ref.read(localCameraProbeProvider)(
        _validatedLocalCameraUrl,
        adminPassword: candidatePassword,
      );
      if (!mounted || _cancelled) return;

      if (result.authState == CameraAuthProbeState.passwordRequired) {
        setState(() {
          _step3Busy = false;
          _step3Error =
              'Mot de passe admin refusé par la caméra. Veuillez réessayer.';
        });
        return;
      }

      setState(() {
        _step3Busy = false;
        _validatedAdminPassword = candidatePassword;
        _step = _AssociationStep.connectionMode;
      });
    } catch (e) {
      if (!mounted || _cancelled) return;
      final details = e is DioException
          ? OpenQiaraClient.formatDioError(e)
          : e.toString();
      setState(() {
        _step3Busy = false;
        _step3Error = 'Erreur lors de la vérification du mot de passe ($details).';
      });
    }
  }

  void _validateStep4Mode() {
    if (!_isStep4ModeValid) return;
    if (_selectedMode == CameraConnectionMode.localOnly) {
      setState(() {
        _step = _AssociationStep.declareId;
      });
      unawaited(_runStep6Declaration());
      return;
    }
    setState(() {
      _step = _AssociationStep.natPortForwarding;
    });
  }

  void _validateStep5Nat() {
    setState(() {
      _step = _AssociationStep.declareId;
    });
    unawaited(_runStep6Declaration());
  }

  Future<void> _runStep6Declaration() async {
    if (_selectedMode == CameraConnectionMode.localOnly) {
      setState(() {
        _finalMode = CameraConnectionMode.localOnly;
        _finalDirectBaseUrl = IpResolverClient.buildLocalCameraBaseUrl(
          _validatedLocalCameraIp,
        );
        _step4Busy = false;
        _step4Success = true;
        _step4Error = null;
      });
      return;
    }

    if (_selectedMode == CameraConnectionMode.fixedPublicIp) {
      setState(() {
        _finalMode = CameraConnectionMode.fixedPublicIp;
        _finalDirectBaseUrl = IpResolverClient.buildExternalCameraBaseUrl(
          _fixedIpCtrl.text,
        );
        _step4Busy = false;
        _step4Success = true;
        _step4Error = null;
      });
      return;
    }

    if (_selectedMode == CameraConnectionMode.domainName) {
      setState(() {
        _finalMode = CameraConnectionMode.domainName;
        _finalDirectBaseUrl = IpResolverClient.buildExternalCameraBaseUrl(
          _domainCtrl.text,
        );
        _step4Busy = false;
        _step4Success = true;
        _step4Error = null;
      });
      return;
    }

    // Mode dynamique : déclaration via l'API ID-IP-OQ sur son IP fixe
    setState(() {
      _finalMode = CameraConnectionMode.dynamicIdIpOq;
      _finalDirectBaseUrl = '';
      _step4Busy = true;
      _step4Success = false;
      _step4Error = null;
    });

    try {
      await ref.read(ipResolverProvider).associateServerId(_validatedId);
      if (!mounted || _cancelled) return;
      setState(() {
        _step4Busy = false;
        _step4Success = true;
      });
    } catch (e) {
      if (!mounted || _cancelled) return;
      setState(() {
        _step4Busy = false;
        _step4Success = false;
        _step4Error = IpResolverClient.formatError(e);
      });
    }
  }

  String get _stepSubtitle => switch (_step) {
        _AssociationStep.enterId =>
          'Étape 1/6 — Identifiant de la caméra',
        _AssociationStep.checkCameraConnection =>
          'Étape 2/6 — Connexion à la caméra',
        _AssociationStep.adminPassword =>
          'Étape 3/6 — Mot de passe admin',
        _AssociationStep.connectionMode =>
          'Étape 4/6 — Mode de connexion',
        _AssociationStep.natPortForwarding =>
          'Étape 5/6 — Redirection de port (NAT)',
        _AssociationStep.declareId =>
          'Étape 6/6 — Déclaration OpenQiara',
      };

  Widget _buildStep3AdminPassword(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_step3CreatePasswordMode) {
      return Form(
        key: _step3FormKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Nouveau mot de passe de la caméra',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _newAdminPasswordCtrl,
              enabled: !_step3Busy,
              obscureText: _obscureNewAdminPassword,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Mot de passe admin',
                helperText: '8 caractères minimum',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureNewAdminPassword
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onPressed: () => setState(
                    () => _obscureNewAdminPassword = !_obscureNewAdminPassword,
                  ),
                ),
              ),
              validator: (v) {
                if (v == null || v.length < 8) {
                  return 'Minimum 8 caractères requis.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirmAdminPasswordCtrl,
              enabled: !_step3Busy,
              obscureText: _obscureConfirmAdminPassword,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Confirmation du mot de passe',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirmAdminPassword
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onPressed: () => setState(
                    () => _obscureConfirmAdminPassword =
                        !_obscureConfirmAdminPassword,
                  ),
                ),
              ),
              validator: (v) {
                if (v != _newAdminPasswordCtrl.text) {
                  return 'Les mots de passe ne correspondent pas.';
                }
                return null;
              },
              onFieldSubmitted: (_) => _validateStep3AdminPassword(),
            ),
            if (_step3Error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _step3Error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Form(
      key: _step3FormKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Saisir le mot de passe admin',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _existingAdminPasswordCtrl,
            enabled: !_step3Busy,
            obscureText: _obscureExistingAdminPassword,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'Mot de passe admin',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureExistingAdminPassword
                      ? Icons.visibility
                      : Icons.visibility_off,
                ),
                onPressed: () => setState(
                  () => _obscureExistingAdminPassword =
                      !_obscureExistingAdminPassword,
                ),
              ),
            ),
            validator: (v) {
              if (v == null || v.isEmpty) {
                return 'Veuillez saisir le mot de passe admin.';
              }
              return null;
            },
            onFieldSubmitted: (_) => _validateStep3AdminPassword(),
          ),
          if (_step3Error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.errorContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _step3Error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStep4Mode(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hintColor = scheme.onSurfaceVariant.withValues(alpha: 0.45);
    final fixedIpTrimmed = _fixedIpCtrl.text.trim();
    final domainTrimmed = _domainCtrl.text.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Gestion de l\'URL de la caméra. Choisir une des options :',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        RadioGroup<CameraConnectionMode>(
          groupValue: _selectedMode,
          onChanged: (value) {
            setState(() => _selectedMode = value);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const RadioListTile<CameraConnectionMode>(
                value: CameraConnectionMode.localOnly,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'Réseau local uniquement (sans accès depuis Internet)',
                ),
              ),
              const RadioListTile<CameraConnectionMode>(
                value: CameraConnectionMode.fixedPublicIp,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('Je possède une IP publique fixe'),
              ),
              if (_selectedMode == CameraConnectionMode.fixedPublicIp) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: _fixedIpCtrl,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'IP publique fixe',
                      hintText: '203.0.113.42',
                      hintStyle: TextStyle(color: hintColor),
                      errorText: fixedIpTrimmed.isNotEmpty &&
                              !IpResolverClient.isValidIpAddress(
                                fixedIpTrimmed,
                              )
                          ? 'Adresse IP invalide'
                          : null,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    onFieldSubmitted: (_) => _validateStep4Mode(),
                  ),
                ),
              ],
              const RadioListTile<CameraConnectionMode>(
                value: CameraConnectionMode.domainName,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('Je possède un nom de domaine'),
              ),
              if (_selectedMode == CameraConnectionMode.domainName) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: _domainCtrl,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Nom de domaine',
                      hintText: 'maison.exemple.fr',
                      hintStyle: TextStyle(color: hintColor),
                      errorText: domainTrimmed.isNotEmpty &&
                              !IpResolverClient.isValidDomainName(
                                domainTrimmed,
                              )
                          ? 'Nom de domaine invalide'
                          : null,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    onFieldSubmitted: (_) => _validateStep4Mode(),
                  ),
                ),
              ],
              const RadioListTile<CameraConnectionMode>(
                value: CameraConnectionMode.dynamicIdIpOq,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'Expérimental : l\'application OpenQiara enregistre automatiquement mon IP publique. '
                  'Dans le cas d\'une IP dynamique, renouveler l\'association avec la caméra quand l\'IP aura été modifiée par l\'opérateur.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStep1Id(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hintColor = scheme.onSurfaceVariant.withValues(alpha: 0.45);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Entrez l\'identifiant indiqué sous le pied de la caméra.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _scanQrCodeInStep1,
          icon: const Icon(Icons.qr_code_scanner, size: 18),
          label: const Text('Scanner le QR code'),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'ou saisie manuelle',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _idCtrl,
          maxLines: 2,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.none,
          inputFormatters: [ServerIdTextInputFormatter()],
          style: const TextStyle(fontFamily: 'monospace'),
          decoration: InputDecoration(
            labelText: 'ID de la caméra OpenQiara',
            hintText: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
            hintStyle: TextStyle(
              fontFamily: 'monospace',
              color: hintColor,
            ),
            helperText: '32 caractères hexadécimaux (8 blocs de 4)',
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
          onFieldSubmitted: (_) => _validateStep1Id(),
        ),
      ],
    );
  }

  Widget _buildStep2Connection(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hintColor = scheme.onSurfaceVariant.withValues(alpha: 0.45);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.wifi, color: scheme.primary, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Vérifiez que vous êtes bien connecté au même réseau Wi-Fi que la caméra OpenQiara.\n'
                'Si l\'adresse IP locale de la caméra (192.xxx.xxx.xxx) n\'est pas renseignée, '
                'l\'application essaiera de la rechercher automatiquement',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _localIpCtrl,
          enabled: !_step2Busy,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: 'IP locale de la caméra (optionnel)',
            floatingLabelBehavior: FloatingLabelBehavior.always,
            prefixText: 'http://',
            hintText: '192.168.1.50',
            hintStyle: TextStyle(color: hintColor),
            helperText: 'Exemple : 192.168.1.50',
            errorText: _localIpValidationError,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) {
            if (_localIpValidationError != null) {
              setState(() => _localIpValidationError = null);
            }
          },
          onFieldSubmitted: (_) => _checkCameraConnection(),
        ),
        if (_step2Error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.errorContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _step2Error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _step2Busy ? null : _checkCameraConnection,
          icon: _step2Busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_find, size: 18),
          label: Text(
            _step2Busy ? 'Vérification en cours...' : 'Connexion Caméra',
          ),
        ),
      ],
    );
  }

  Widget _buildStep4Nat(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final natInstructions =
        'Veuillez paramétrer la redirection de port (NAT, port forwarding) suivante dans votre routeur ou votre box opérateur :\n'
        '- Nom : openqiara\n'
        '- Port externe : 8353\n'
        '- Port interne : 80\n'
        '- Équipement : $_validatedLocalCameraIp\n'
        '- Protocole : TCP';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.router_outlined, color: scheme.primary, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Configuration de votre box ou routeur',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            natInstructions,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        ),
      ],
    );
  }

  Widget _buildStep5Declaration(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_step4Busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text(
              'Déclaration de la caméra auprès du service OpenQiara...',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    if (_step4Success) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_outline,
              color: Colors.green.shade500,
              size: 44,
            ),
            const SizedBox(height: 12),
            Text(
              'Association à la caméra OpenQiara terminée',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_finalDirectBaseUrl.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'URL configurée : $_finalDirectBaseUrl',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline,
            color: scheme.error,
            size: 44,
          ),
          const SizedBox(height: 12),
          Text(
            _step4Error ?? 'Échec de la déclaration de la caméra.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
          ),
          const SizedBox(height: 8),
          Text(
            'Le parcours d\'association a été annulé.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActions() {
    switch (_step) {
      case _AssociationStep.enterId:
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: _isIdValid ? _validateStep1Id : null,
            child: const Text('Valider'),
          ),
        ];
      case _AssociationStep.checkCameraConnection:
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Annuler'),
          ),
        ];
      case _AssociationStep.adminPassword:
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: _step3Busy ? null : _validateStep3AdminPassword,
            child: _step3Busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Valider'),
          ),
        ];
      case _AssociationStep.connectionMode:
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: _isStep4ModeValid ? _validateStep4Mode : null,
            child: const Text('Valider'),
          ),
        ];
      case _AssociationStep.natPortForwarding:
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: _validateStep5Nat,
            child: const Text('Valider'),
          ),
        ];
      case _AssociationStep.declareId:
        if (_step4Busy) {
          return [
            TextButton(
              onPressed: _cancelFlow,
              child: const Text('Annuler'),
            ),
          ];
        }
        if (_step4Success) {
          return [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(
                CameraAssociationResult(
                  serverId: _validatedId,
                  adminPassword: _validatedAdminPassword,
                  connectionMode: _finalMode,
                  directBaseUrl: _finalDirectBaseUrl,
                  localCameraIp: _validatedLocalCameraIp,
                ),
              ),
              child: const Text('Terminer'),
            ),
          ];
        }
        return [
          TextButton(
            onPressed: _cancelFlow,
            child: const Text('Fermer'),
          ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Associer la caméra OpenQiara'),
          const SizedBox(height: 4),
          Text(
            _stepSubtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: switch (_step) {
          _AssociationStep.enterId => _buildStep1Id(context),
          _AssociationStep.checkCameraConnection =>
            _buildStep2Connection(context),
          _AssociationStep.adminPassword => _buildStep3AdminPassword(context),
          _AssociationStep.connectionMode => _buildStep4Mode(context),
          _AssociationStep.natPortForwarding => _buildStep4Nat(context),
          _AssociationStep.declareId => _buildStep5Declaration(context),
        },
      ),
      actions: _buildActions(),
    );
  }
}

class _ChangeAdminPasswordDialog extends StatefulWidget {
  const _ChangeAdminPasswordDialog();

  @override
  State<_ChangeAdminPasswordDialog> createState() =>
      _ChangeAdminPasswordDialogState();
}

class _ChangeAdminPasswordDialogState
    extends State<_ChangeAdminPasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _newPassCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _newPassCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(_newPassCtrl.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Changer le mot de passe admin'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _newPassCtrl,
              obscureText: _obscureNew,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Nouveau mot de passe admin',
                helperText: '8 caractères minimum',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureNew ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscureNew = !_obscureNew),
                ),
              ),
              validator: (v) {
                if (v == null || v.length < 8) {
                  return 'Minimum 8 caractères requis.';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _confirmCtrl,
              obscureText: _obscureConfirm,
              decoration: InputDecoration(
                labelText: 'Confirmation',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirm ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                ),
              ),
              validator: (v) {
                if (v != _newPassCtrl.text) {
                  return 'Les mots de passe ne correspondent pas.';
                }
                return null;
              },
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Confirmer'),
        ),
      ],
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres OpenQiara')),
      body: SettingsForm(onSaved: () => Navigator.of(context).pop()),
    );
  }
}

/// Formateur automatique pour les IDs 32 caractères hexadécimaux (8 blocs de 4).
/// Insère `-` entre chaque groupe de 4 caractères et supprime automatiquement `-`
/// lors d'un effacement (Backspace ou Delete/Suppr).
class ServerIdTextInputFormatter extends TextInputFormatter {
  static const int _maxHexLength = 32;
  static final RegExp _nonHex = RegExp(r'[^0-9a-fA-F]');

  static String _onlyHexLower(String input) =>
      input.replaceAll(_nonHex, '').toLowerCase();

  static String _formatHex(String hex) {
    final limited =
        hex.length > _maxHexLength ? hex.substring(0, _maxHexLength) : hex;
    final buffer = StringBuffer();
    for (var i = 0; i < limited.length; i++) {
      if (i > 0 && i % 4 == 0) buffer.write('-');
      buffer.write(limited[i]);
    }
    return buffer.toString();
  }

  static int _hexCountBefore(String text, int offset) {
    final clamped = offset.clamp(0, text.length);
    return _onlyHexLower(text.substring(0, clamped)).length;
  }

  static int _formattedOffsetForHexIndex(int hexIndex, int formattedLength) {
    if (hexIndex <= 0) return 0;
    final offset = hexIndex + ((hexIndex - 1) ~/ 4);
    return offset.clamp(0, formattedLength);
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldHex = _onlyHexLower(oldValue.text);
    var newHex = _onlyHexLower(newValue.text);
    var hexCursor = _hexCountBefore(newValue.text, newValue.selection.end);

    // Gestion Backspace / Delete directement sur un tiret '-' :
    // supprime le caractère hexadécimal adjacent pour ne pas bloquer le curseur.
    if (newHex == oldHex &&
        newValue.text.length == oldValue.text.length - 1 &&
        oldValue.selection.isCollapsed &&
        newValue.selection.isCollapsed) {
      final oldOffset = oldValue.selection.end;
      final newOffset = newValue.selection.end;
      if (newOffset == oldOffset - 1 &&
          newOffset >= 0 &&
          newOffset < oldValue.text.length &&
          oldValue.text[newOffset] == '-') {
        // Backspace sur un '-' -> supprime le caractère hex juste avant
        if (hexCursor > 0 && hexCursor <= newHex.length) {
          newHex =
              newHex.substring(0, hexCursor - 1) + newHex.substring(hexCursor);
          hexCursor--;
        }
      } else if (newOffset == oldOffset &&
          oldOffset >= 0 &&
          oldOffset < oldValue.text.length &&
          oldValue.text[oldOffset] == '-') {
        // Delete (Suppr) devant un '-' -> supprime le caractère hex juste après
        if (hexCursor >= 0 && hexCursor < newHex.length) {
          newHex =
              newHex.substring(0, hexCursor) + newHex.substring(hexCursor + 1);
        }
      }
    }

    if (newHex.length > _maxHexLength) {
      newHex = newHex.substring(0, _maxHexLength);
    }
    hexCursor = hexCursor.clamp(0, newHex.length);

    final formatted = _formatHex(newHex);
    final cursorOffset =
        _formattedOffsetForHexIndex(hexCursor, formatted.length);

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
  }
}
