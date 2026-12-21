import '../services/ip_resolver_client.dart';

/// Mode de connexion à la caméra OpenQiara choisi lors du parcours d'association.
enum CameraConnectionMode {
  /// Réseau local uniquement : `http://<IP LOCALE>` (port 80).
  localOnly('local_only'),

  /// Accès extérieur par IP publique fixe : `http://<IP FIXE>:8353`.
  fixedPublicIp('fixed_public_ip'),

  /// Accès extérieur par nom de domaine : `http://<NOM DE DOMAINE>:8353`.
  domainName('domain_name'),

  /// Accès extérieur via l'annuaire dynamique ID-IP-OQ (`GET /api/ip/{id}`).
  dynamicIdIpOq('dynamic_id_ip_oq');

  final String storageValue;
  const CameraConnectionMode(this.storageValue);

  static CameraConnectionMode fromStorage(String? value) {
    return CameraConnectionMode.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => CameraConnectionMode.dynamicIdIpOq,
    );
  }
}

class AppSettings {
  final String serverId;
  final String adminPassword;
  final bool backgroundMonitoring;
  final CameraConnectionMode connectionMode;
  final String directBaseUrl;
  final String localCameraIp;

  const AppSettings({
    required this.serverId,
    required this.adminPassword,
    this.backgroundMonitoring = true,
    this.connectionMode = CameraConnectionMode.dynamicIdIpOq,
    this.directBaseUrl = '',
    this.localCameraIp = '',
  });

  const AppSettings.empty()
      : serverId = '',
        adminPassword = '',
        backgroundMonitoring = true,
        connectionMode = CameraConnectionMode.dynamicIdIpOq,
        directBaseUrl = '',
        localCameraIp = '';

  bool get usesDynamicDirectory =>
      connectionMode == CameraConnectionMode.dynamicIdIpOq;

  bool get isConfigured => usesDynamicDirectory
      ? IpResolverClient.isValidServerId(serverId)
      : directBaseUrl.trim().isNotEmpty;

  String get normalizedServerId => IpResolverClient.normalizeServerId(serverId);

  /// Retourne l'IP locale connue de la caméra (si enregistrée ou issue du mode local).
  String get knownLocalCameraIp {
    final stored = IpResolverClient.extractCleanHost(localCameraIp);
    if (stored.isNotEmpty) return stored;
    if (connectionMode == CameraConnectionMode.localOnly &&
        directBaseUrl.trim().isNotEmpty) {
      return IpResolverClient.extractCleanHost(directBaseUrl);
    }
    return '';
  }

  AppSettings copyWith({
    String? serverId,
    String? adminPassword,
    bool? backgroundMonitoring,
    CameraConnectionMode? connectionMode,
    String? directBaseUrl,
    String? localCameraIp,
  }) {
    return AppSettings(
      serverId: serverId ?? this.serverId,
      adminPassword: adminPassword ?? this.adminPassword,
      backgroundMonitoring: backgroundMonitoring ?? this.backgroundMonitoring,
      connectionMode: connectionMode ?? this.connectionMode,
      directBaseUrl: directBaseUrl ?? this.directBaseUrl,
      localCameraIp: localCameraIp ?? this.localCameraIp,
    );
  }
}
