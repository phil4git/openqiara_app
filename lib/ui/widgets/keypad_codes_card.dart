import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/openqiara_models.dart';
import '../../providers/app_providers.dart';
import '../../services/openqiara_client.dart';

class KeypadCodesCard extends ConsumerStatefulWidget {
  const KeypadCodesCard({super.key});

  @override
  ConsumerState<KeypadCodesCard> createState() => _KeypadCodesCardState();
}

class _KeypadCodesCardState extends ConsumerState<KeypadCodesCard> {
  static const int _maxCodes = 10;

  final _codeCtrl = TextEditingController();
  final _labelCtrl = TextEditingController();

  List<KpdCode> _codes = [];
  int? _selectedSensorId;
  bool _loading = false;
  bool _saving = false;
  bool _revealCodes = false;
  String? _errorText;
  String? _formError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initAndLoad());
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _labelCtrl.dispose();
    super.dispose();
  }

  List<Sensor> _keypadSensors() {
    final sensors = ref.read(openQiaraProvider).sensors;
    return sensors.where((s) => s.type.toUpperCase() == 'KPD').toList();
  }

  Future<void> _initAndLoad() async {
    final connection = ref.read(openQiaraProvider).connection;
    if (connection == ConnectionStatus.unconfigured) {
      if (mounted) {
        setState(() {
          _loading = false;
          _errorText = 'Configurez le serveur OpenQiara dans Réglages.';
        });
      }
      return;
    }

    final keypads = _keypadSensors();
    if (keypads.length > 1 && _selectedSensorId == null) {
      final firstId = keypads.first.id;
      if (firstId is int) {
        _selectedSensorId = firstId;
      } else if (firstId != null) {
        _selectedSensorId = int.tryParse(firstId.toString());
      }
    }
    await _loadCodes();
  }

  Future<void> _loadCodes() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _errorText = null;
    });

    try {
      final res = await ref
          .read(openQiaraProvider.notifier)
          .fetchKpdCodes(sensorId: _selectedSensorId);
      if (!mounted) return;
      setState(() {
        _selectedSensorId = res.sensorId ?? _selectedSensorId;
        _codes = List<KpdCode>.from(res.codes);
        _loading = false;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      String message = OpenQiaraClient.formatDioError(e);
      if (status == 404) {
        message = 'Aucun clavier (KPD) n\'est appairé sur ce serveur.';
      } else if (status == 409) {
        message = 'Plusieurs claviers sont appairés : sélectionnez-en un ci-dessus.';
      }
      setState(() {
        _errorText = message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _addCode() async {
    final code = _codeCtrl.text.trim();
    final label = _labelCtrl.text.trim();

    if (_codes.length >= _maxCodes) {
      setState(() => _formError = 'Limite de $_maxCodes codes atteinte.');
      return;
    }
    if (!RegExp(r'^\d{4}$').hasMatch(code)) {
      setState(() => _formError = 'Le code doit contenir exactement 4 chiffres.');
      return;
    }
    if (_codes.any((c) => c.password == code)) {
      setState(() => _formError = 'Ce code existe déjà dans la liste.');
      return;
    }

    setState(() => _formError = null);

    final nextCodes = [
      ..._codes,
      KpdCode(password: code, label: label.isEmpty ? null : label),
    ];

    final ok = await _persistCodes(nextCodes);
    if (ok && mounted) {
      _codeCtrl.clear();
      _labelCtrl.clear();
    }
  }

  Future<void> _deleteCode(int index) async {
    final nextCodes = [..._codes]..removeAt(index);

    if (nextCodes.isEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Supprimer le dernier code ?'),
          content: const Text(
            'Sans aucun code, le clavier ne pourra plus ni armer ni désarmer '
            'l\'alarme.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Confirmer'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    await _persistCodes(nextCodes);
  }

  Future<bool> _persistCodes(List<KpdCode> nextCodes) async {
    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      await ref
          .read(openQiaraProvider.notifier)
          .saveKpdCodes(nextCodes, sensorId: _selectedSensorId);
      if (!mounted) return false;
      setState(() {
        _codes = nextCodes;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Codes enregistrés. Actifs au prochain réveil du clavier.',
          ),
        ),
      );
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      setState(() {
        _saving = false;
        _errorText = OpenQiaraClient.formatDioError(e);
      });
      return false;
    } catch (e) {
      if (!mounted) return false;
      setState(() {
        _saving = false;
        _errorText = e.toString();
      });
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    ref.listen<ConnectionStatus>(
      openQiaraProvider.select((s) => s.connection),
      (prev, next) {
        if (prev != ConnectionStatus.connected &&
            next == ConnectionStatus.connected) {
          _initAndLoad();
        }
      },
    );

    final keypads = ref
        .watch(openQiaraProvider)
        .sensors
        .where((s) => s.type.toUpperCase() == 'KPD')
        .toList();

    final inputFill = isDark ? const Color(0xFF12151E) : scheme.surfaceContainerLowest;
    final inputBorderColor = isDark ? const Color(0xFF282D3D) : scheme.outlineVariant;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: inputBorderColor),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Codes du clavier',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (_codes.isNotEmpty)
                  IconButton(
                    tooltip: _revealCodes
                        ? 'Masquer les codes'
                        : 'Afficher les codes',
                    icon: Icon(
                      _revealCodes ? Icons.visibility_off : Icons.visibility,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _revealCodes = !_revealCodes),
                  ),
                IconButton(
                  tooltip: 'Recharger les codes',
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed: _loading || _saving ? null : _loadCodes,
                ),
              ],
            ),

            if (keypads.length > 1) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: _selectedSensorId,
                decoration: InputDecoration(
                  labelText: 'Clavier sélectionné',
                  filled: true,
                  fillColor: inputFill,
                  border: inputBorder,
                  enabledBorder: inputBorder,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                items: keypads
                    .map((k) {
                      final id = k.id is int
                          ? k.id as int
                          : int.tryParse(k.id.toString());
                      if (id == null) return null;
                      return DropdownMenuItem<int>(
                        value: id,
                        child: Text('${k.label} (ID $id)'),
                      );
                    })
                    .whereType<DropdownMenuItem<int>>()
                    .toList(),
                onChanged: (nextId) {
                  setState(() => _selectedSensorId = nextId);
                  _loadCodes();
                },
              ),
            ],

            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 8),

            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_codes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  'Aucun code configuré : le clavier ne peut ni armer ni désarmer',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Column(
                children: List.generate(_codes.length, (index) {
                  final item = _codes[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: inputFill,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: inputBorderColor),
                      ),
                      child: Row(
                        children: [
                          Text(
                            _revealCodes ? item.password : '••••',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 3,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              item.label?.isNotEmpty == true
                                  ? item.label!
                                  : 'Sans libellé',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Supprimer',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: _saving ? null : () => _deleteCode(index),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),

            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1),
            ),

            Text(
              'Ajouter un code',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Code (4 chiffres)',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _codeCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: '1234',
                          filled: true,
                          fillColor: inputFill,
                          border: inputBorder,
                          enabledBorder: inputBorder,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Libellé',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _labelCtrl,
                        decoration: InputDecoration(
                          hintText: 'Moi, Invité...',
                          filled: true,
                          fillColor: inputFill,
                          border: inputBorder,
                          enabledBorder: inputBorder,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed:
                      (_saving || _codes.length >= _maxCodes) ? null : _addCode,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text(
                          'Ajouter',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                ),
              ],
            ),

            if (_formError != null) ...[
              const SizedBox(height: 8),
              Text(
                _formError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                ),
              ),
            ],

            const SizedBox(height: 10),
            Text(
              'Jusqu\'à $_maxCodes codes. Ils sont actifs au prochain réveil du clavier (appui sur une touche).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
