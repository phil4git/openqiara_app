import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/app_settings.dart';

class SettingsStorage {
  static const _keyServerId = 'openqiara_server_id';
  static const _keyPassword = 'openqiara_admin_password';
  static const _keyBackgroundMonitoring = 'openqiara_background_monitoring';
  static const _keyConnectionMode = 'openqiara_connection_mode';
  static const _keyDirectBaseUrl = 'openqiara_direct_base_url';
  static const _keyLocalCameraIp = 'openqiara_local_camera_ip';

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
    ]);

    return AppSettings(
      serverId: values[0] ?? '',
      adminPassword: values[1] ?? '',
      backgroundMonitoring: values[2] != 'false',
      connectionMode: CameraConnectionMode.fromStorage(values[3]),
      directBaseUrl: values[4] ?? '',
      localCameraIp: values[5] ?? '',
    );
  }

  Future<void> save(AppSettings settings) async {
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
    ]);
  }

  Future<void> clear() => _storage.deleteAll();
}
