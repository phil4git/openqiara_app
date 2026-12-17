import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_settings.dart';
import '../providers/app_providers.dart';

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
  bool _hydrated = false;

  @override
  void initState() {
    super.initState();
    final current = ref.read(settingsProvider).valueOrNull;
    _hydrated = current != null;
    final initial = current ?? const AppSettings.empty();
    _baseUrlCtrl = TextEditingController(text: initial.baseUrl);
    _passwordCtrl = TextEditingController(text: initial.adminPassword);
    _streamUrlCtrl = TextEditingController(text: initial.streamUrl);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final loaded = next.valueOrNull;
      if (!_hydrated && loaded != null) {
        _hydrated = true;
        _baseUrlCtrl.text = loaded.baseUrl;
        _passwordCtrl.text = loaded.adminPassword;
        _streamUrlCtrl.text = loaded.streamUrl;
      }
    });

    final inputFill = isDark ? const Color(0xFF12151E) : scheme.surfaceContainerLowest;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isDark ? const Color(0xFF282D3D) : scheme.outlineVariant,
      ),
    );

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
                  const SizedBox(height: 24),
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
        ],
      ),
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
