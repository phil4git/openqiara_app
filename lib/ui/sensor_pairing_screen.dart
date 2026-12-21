import 'dart:async';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_providers.dart';
import '../services/openqiara_client.dart';

class SensorPairingScreen extends ConsumerStatefulWidget {
  const SensorPairingScreen({super.key});

  @override
  ConsumerState<SensorPairingScreen> createState() =>
      _SensorPairingScreenState();
}

class _SensorPairingScreenState extends ConsumerState<SensorPairingScreen> {
  static const List<({String code, String label})> _types = [
    (code: 'DWS', label: 'DWS - Ouverture porte/fenêtre'),
    (code: 'PIR', label: 'PIR - Détecteur de mouvement'),
    (code: 'SRN', label: 'SRN - Sirène'),
    (code: 'KPD', label: 'KPD - Clavier'),
  ];

  String _selectedType = 'DWS';
  String? _sessionId;
  Timer? _pollTimer;
  bool _pairing = false;
  String? _statusMessage;
  String? _errorText;

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (_sessionId != null) {
      ref.read(openQiaraProvider.notifier).cancelSensorPairing(_sessionId!);
    }
    super.dispose();
  }

  Future<void> _startPairing() async {
    setState(() {
      _pairing = true;
      _errorText = null;
      _statusMessage = 'Démarrage de la session d\'appairage...';
    });

    try {
      final session = await ref
          .read(openQiaraProvider.notifier)
          .startSensorPairing(_selectedType);
      if (!mounted) return;
      if (session.isEmpty) {
        setState(() {
          _pairing = false;
          _errorText = 'Session d\'appairage invalide reçue du serveur.';
        });
        return;
      }
      setState(() {
        _sessionId = session;
        _statusMessage =
            'Appairage en cours : passez le capteur ($_selectedType) en mode appairage...';
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _pollPairing(),
      );
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _pairing = false;
        _errorText = OpenQiaraClient.formatDioError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pairing = false;
        _errorText = e.toString();
      });
    }
  }

  Future<void> _pollPairing() async {
    final session = _sessionId;
    if (session == null || !_pairing) return;

    try {
      final data = await ref
          .read(openQiaraProvider.notifier)
          .pollSensorPairing(session);
      if (!mounted) return;
      if (data['done'] == true) {
        _pollTimer?.cancel();
        _sessionId = null;
        await ref.read(openQiaraProvider.notifier).refreshSensors();
        if (!mounted) return;
        setState(() {
          _pairing = false;
          _statusMessage = 'Capteur appairé avec succès.';
        });
      }
    } on DioException catch (e) {
      if (!mounted) return;
      _pollTimer?.cancel();
      setState(() {
        _pairing = false;
        _errorText = OpenQiaraClient.formatDioError(e);
      });
    }
  }

  Future<void> _cancelPairing() async {
    _pollTimer?.cancel();
    final session = _sessionId;
    _sessionId = null;
    if (session != null) {
      try {
        await ref.read(openQiaraProvider.notifier).cancelSensorPairing(session);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _pairing = false;
      _statusMessage = 'Appairage annulé.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final inputFill =
        isDark ? const Color(0xFF12151E) : scheme.surfaceContainerLowest;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isDark ? const Color(0xFF282D3D) : scheme.outlineVariant,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('OpenQiara')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Appairage',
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ajouter un capteur',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Type de capteur',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: _selectedType,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: inputFill,
                      border: inputBorder,
                      enabledBorder: inputBorder,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    items: _types
                        .map(
                          (t) => DropdownMenuItem<String>(
                            value: t.code,
                            child: Text(t.label),
                          ),
                        )
                        .toList(),
                    onChanged: _pairing
                        ? null
                        : (val) {
                            if (val != null) {
                              setState(() => _selectedType = val);
                            }
                          },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: _pairing ? null : _startPairing,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Démarrer l\'appairage',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (_pairing) ...[
                        const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: _cancelPairing,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text('Annuler'),
                        ),
                      ],
                    ],
                  ),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (_pairing) ...[
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            _statusMessage!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _errorText!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
