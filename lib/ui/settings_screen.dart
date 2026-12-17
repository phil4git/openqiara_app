import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_settings.dart';
import '../providers/app_providers.dart';
import '../services/openqiara_client.dart';

/// Formulaire de réglages réutilisable (intégré dans l'onglet Réglages ou un écran dédié).
class SettingsForm extends ConsumerStatefulWidget {
  final VoidCallback? onSaved;

  const SettingsForm({super.key, this.onSaved});

  @override
  ConsumerState<SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<SettingsForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _streamUrlCtrl;
  bool _obscurePassword = true;
  bool _backgroundMonitoring = true;
  bool _hydrated = false;
  bool _systemBusy = false;

  @override
  void initState() {
    super.initState();
    final current = ref.read(settingsProvider).valueOrNull;
    _hydrated = current != null;
    final initial = current ?? const AppSettings.empty();
    _baseUrlCtrl = TextEditingController(text: initial.baseUrl);
    _passwordCtrl = TextEditingController(text: initial.adminPassword);
    _streamUrlCtrl = TextEditingController(text: initial.streamUrl);
    _backgroundMonitoring = initial.backgroundMonitoring;
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _passwordCtrl.dispose();
    _streamUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final next = AppSettings(
      baseUrl: _baseUrlCtrl.text.trim(),
      adminPassword: _passwordCtrl.text,
      streamUrl: _streamUrlCtrl.text.trim(),
      backgroundMonitoring: _backgroundMonitoring,
    );
    await ref.read(settingsProvider.notifier).updateSettings(next);
    if (!mounted) return;
    if (widget.onSaved != null) {
      widget.onSaved!();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paramètres enregistrés. Reconnexion en cours...'),
        ),
      );
    }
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
          ? 'Mises à jour automatiques activées.'
          : 'Mises à jour automatiques désactivées.',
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
          _passwordCtrl.text = newPassword;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final appState = ref.watch(openQiaraProvider);
    final isConfigured = appState.connection != ConnectionStatus.unconfigured;

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final loaded = next.valueOrNull;
      if (!_hydrated && loaded != null) {
        _hydrated = true;
        _baseUrlCtrl.text = loaded.baseUrl;
        _passwordCtrl.text = loaded.adminPassword;
        _streamUrlCtrl.text = loaded.streamUrl;
        setState(() => _backgroundMonitoring = loaded.backgroundMonitoring);
      }
    });

    final inputFill =
        isDark ? const Color(0xFF12151E) : scheme.surfaceContainerLowest;
    final borderColor =
        isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: borderColor),
    );
    final buttonBg = isDark ? const Color(0xFF151822) : null;
    final buttonBorderColor =
        isDark ? const Color(0xFF2B3143) : scheme.outlineVariant;

    final canUseSystemActions = isConfigured && !_systemBusy;

    return Form(
      key: _formKey,
      child: ListView(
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
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _baseUrlCtrl,
                    decoration: InputDecoration(
                      labelText: 'URL du serveur OpenQiara',
                      hintText: 'http://192.168.1.50',
                      filled: true,
                      fillColor: inputFill,
                      border: inputBorder,
                      enabledBorder: inputBorder,
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'URL requise' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Mot de passe admin (optionnel)',
                      helperText: 'Stocké de manière chiffrée sur l\'appareil',
                      filled: true,
                      fillColor: inputFill,
                      border: inputBorder,
                      enabledBorder: inputBorder,
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility
                              : Icons.visibility_off,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _streamUrlCtrl,
                    decoration: InputDecoration(
                      labelText: 'URL du flux vidéo (RTSP ou HLS)',
                      hintText: 'Vide = HLS natif (/stream/HLS_TEST.m3u8)',
                      filled: true,
                      fillColor: inputFill,
                      border: inputBorder,
                      enabledBorder: inputBorder,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _backgroundMonitoring,
                    onChanged: (v) => setState(() => _backgroundMonitoring = v),
                    title: const Text('Surveillance en arrière-plan (Android)'),
                    subtitle: const Text(
                      'Maintient la connexion SSE active pour recevoir les alertes alarme même écran verrouillé',
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _save,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.save),
                    label: const Text(
                      'Enregistrer et reconnecter',
                      style: TextStyle(fontWeight: FontWeight.w600),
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
                        'Caméra & système',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: appState.autoUpdateEnabled ?? false,
                        onChanged:
                            canUseSystemActions ? _toggleAutoUpdate : null,
                        title: const Text(
                          'Activer les mises à jour automatiques',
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
                            ? _showChangeAdminPasswordDialog
                            : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          backgroundColor: buttonBg,
                          foregroundColor: scheme.primary,
                          side: BorderSide(color: buttonBorderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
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
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          backgroundColor: buttonBg,
                          foregroundColor: isDark
                              ? const Color(0xFFF27474)
                              : scheme.error,
                          side: BorderSide(color: buttonBorderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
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
      ),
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
