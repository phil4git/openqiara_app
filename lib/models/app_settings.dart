class AppSettings {
  final String baseUrl;
  final String adminPassword;
  final String streamUrl;

  const AppSettings({
    required this.baseUrl,
    required this.adminPassword,
    required this.streamUrl,
  });

  const AppSettings.empty()
      : baseUrl = '',
        adminPassword = '',
        streamUrl = '';

  bool get isConfigured => baseUrl.trim().isNotEmpty;

  String get normalizedBaseUrl =>
      baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get effectiveStreamUrl =>
      streamUrl.trim().isNotEmpty
          ? streamUrl.trim()
          : '$normalizedBaseUrl/stream/HLS_TEST.m3u8';

  AppSettings copyWith({
    String? baseUrl,
    String? adminPassword,
    String? streamUrl,
  }) {
    return AppSettings(
      baseUrl: baseUrl ?? this.baseUrl,
      adminPassword: adminPassword ?? this.adminPassword,
      streamUrl: streamUrl ?? this.streamUrl,
    );
  }
}