import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/app_settings.dart';

class SettingsStorage {
  static const _keyBaseUrl = 'openqiara_base_url';
  static const _keyPassword = 'openqiara_admin_password';
  static const _keyStreamUrl = 'openqiara_stream_url';

  final FlutterSecureStorage _storage;

  SettingsStorage()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
          iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
        );

  Future<AppSettings> load() async {
    final values = await Future.wait([
      _storage.read(key: _keyBaseUrl),
      _storage.read(key: _keyPassword),
      _storage.read(key: _keyStreamUrl),
    ]);

    return AppSettings(
      baseUrl: values[0] ?? '',
      adminPassword: values[1] ?? '',
      streamUrl: values[2] ?? '',
    );
  }

  Future<void> save(AppSettings settings) async {
    await Future.wait([
      _storage.write(key: _keyBaseUrl, value: settings.baseUrl.trim()),
      _storage.write(key: _keyPassword, value: settings.adminPassword),
      _storage.write(key: _keyStreamUrl, value: settings.streamUrl.trim()),
    ]);
  }

  Future<void> clear() => _storage.deleteAll();
}