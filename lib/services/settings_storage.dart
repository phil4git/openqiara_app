import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/app_settings.dart';

class SettingsStorage {
  static const _keyServerId = 'openqiara_server_id';
  static const _keyPassword = 'openqiara_admin_password';
  static const _keyBackgroundMonitoring = 'openqiara_background_monitoring';
  static const _keyConnectionMode = 'openqiara_connection_mode';
  static const _keyDirectBaseUrl = 'openqiara_direct_base_url';
  static const _keyLocalCameraIp = 'openqiara_local_camera_ip';
  static const _keyAutoUpdate = 'openqiara_auto_update';
  static const _keySecondaryCameras = 'openqiara_secondary_cameras';

  final FlutterSecureStorage _storage;

  SettingsStorage()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
          iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
        );

  Future<AppSettings> load() async {
    final values = await Future.wait([
      _storage.read(key: _keyServerId),
      _storage.read(key: _keyPassword),
      _storage.read(key: _keyBackgroundMonitoring),
      _storage.read(key: _keyConnectionMode),
      _storage.read(key: _keyDirectBaseUrl),
      _storage.read(key: _keyLocalCameraIp),
      _storage.read(key: _keySecondaryCameras),
      _storage.read(key: _keyAutoUpdate),
    ]);

    final secondaryCameras = _decodeSecondaryCameras(values[6]);
    final rawAutoUpdate = values[7];
    final autoUpdate = rawAutoUpdate == 'true'
        ? true
        : rawAutoUpdate == 'false'
            ? false
            : null;

    return AppSettings(
      serverId: values[0] ?? '',
      adminPassword: values[1] ?? '',
      backgroundMonitoring: values[2] != 'false',
      connectionMode: CameraConnectionMode.fromStorage(values[3]),
      directBaseUrl: values[4] ?? '',
      localCameraIp: values[5] ?? '',
      autoUpdate: autoUpdate,
      secondaryCameras: secondaryCameras,
    );
  }

  List<SecondaryCameraConfig> _decodeSecondaryCameras(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(
            (item) => SecondaryCameraConfig.fromJson(
              Map<String, dynamic>.from(item),
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(AppSettings settings) async {
    final encodedSecondary = jsonEncode(
      settings.secondaryCameras.map((c) => c.toJson()).toList(),
    );
    await Future.wait([
      _storage.write(
        key: _keyServerId,
        value: settings.normalizedServerId,
      ),
      _storage.write(key: _keyPassword, value: settings.adminPassword),
      _storage.write(
        key: _keyBackgroundMonitoring,
        value: settings.backgroundMonitoring ? 'true' : 'false',
      ),
      _storage.write(
        key: _keyConnectionMode,
        value: settings.connectionMode.storageValue,
      ),
      _storage.write(
        key: _keyDirectBaseUrl,
        value: settings.directBaseUrl.trim(),
      ),
      _storage.write(
        key: _keyLocalCameraIp,
        value: settings.knownLocalCameraIp,
      ),
      _storage.write(
        key: _keySecondaryCameras,
        value: encodedSecondary,
      ),
      if (settings.autoUpdate != null)
        _storage.write(
          key: _keyAutoUpdate,
          value: settings.autoUpdate! ? 'true' : 'false',
        ),
    ]);
  }

  Future<void> clear() => _storage.deleteAll();
}
