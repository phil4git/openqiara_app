class AppSettings {
  final String baseUrl;
  final String adminPassword;
  final String streamUrl;
  final bool backgroundMonitoring;

  const AppSettings({
    required this.baseUrl,
    required this.adminPassword,
    required this.streamUrl,
    this.backgroundMonitoring = true,
  });

  const AppSettings.empty()
      : baseUrl = '',
        adminPassword = '',
        streamUrl = '',
        backgroundMonitoring = true;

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
    bool? backgroundMonitoring,
  }) {
    return AppSettings(
      baseUrl: baseUrl ?? this.baseUrl,
      adminPassword: adminPassword ?? this.adminPassword,
      streamUrl: streamUrl ?? this.streamUrl,
      backgroundMonitoring: backgroundMonitoring ?? this.backgroundMonitoring,
    );
  }
}