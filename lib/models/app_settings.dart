import '../services/ip_resolver_client.dart';

/// Mode de connexion à la caméra OpenQiara choisi lors du parcours d'association.
enum CameraConnectionMode {
  /// Réseau local uniquement : `http://<IP LOCALE>` (port 80).
  localOnly('local_only'),

  /// Accès extérieur par IP publique fixe : `http://<IP FIXE>:8353`.
  fixedPublicIp('fixed_public_ip'),

  /// Accès extérieur par nom de domaine : `http://<NOM DE DOMAINE>:8353`.
  domainName('domain_name'),

  /// Accès extérieur par IP publique dynamique détectée et mise à jour automatiquement au domicile.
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

/// Configuration persistée d'une caméra secondaire (flux vidéo HLS + cache objectif + mot de passe admin).
class SecondaryCameraConfig {
  final String id;
  final String name;
  final String serverId;
  final String adminPassword;
  final CameraConnectionMode connectionMode;
  final String directBaseUrl;
  final String localCameraIp;
  final int? externalPort;
  final bool? autoUpdate;

  const SecondaryCameraConfig({
    required this.id,
    required this.name,
    required this.serverId,
    required this.adminPassword,
    this.connectionMode = CameraConnectionMode.localOnly,
    this.directBaseUrl = '',
    this.localCameraIp = '',
    this.externalPort,
    this.autoUpdate,
  });

  bool get usesDynamicDirectory =>
      connectionMode == CameraConnectionMode.dynamicIdIpOq;

  /// Indique si cette caméra secondaire n'a pas encore le mot de passe
  /// de référence de la caméra principale et doit être synchronisée dès qu'elle répond.
  bool needsPasswordSync(String primaryAdminPassword) =>
      primaryAdminPassword.isNotEmpty &&
      adminPassword != primaryAdminPassword;

  /// Indique si le paramètre mises à jour automatiques de cette caméra secondaire
  /// diffère de celui de la caméra principale et doit être synchronisé.
  bool needsAutoUpdateSync(bool? primaryAutoUpdate) =>
      primaryAutoUpdate != null && autoUpdate != primaryAutoUpdate;

  String get normalizedServerId => IpResolverClient.normalizeServerId(serverId);

  String get knownLocalCameraIp {
    final stored = IpResolverClient.extractCleanHost(localCameraIp);
    if (stored.isNotEmpty) return stored;
    if (connectionMode == CameraConnectionMode.localOnly &&
        directBaseUrl.trim().isNotEmpty) {
      return IpResolverClient.extractCleanHost(directBaseUrl);
    }
    return '';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'serverId': normalizedServerId,
        'adminPassword': adminPassword,
        'connectionMode': connectionMode.storageValue,
        'directBaseUrl': directBaseUrl.trim(),
        'localCameraIp': knownLocalCameraIp,
        if (externalPort != null) 'externalPort': externalPort,
        if (autoUpdate != null) 'autoUpdate': autoUpdate,
      };

  factory SecondaryCameraConfig.fromJson(Map<String, dynamic> json) {
    final rawServerId = json['serverId']?.toString() ?? '';
    final normalizedId = IpResolverClient.normalizeServerId(rawServerId);
    final rawId = json['id']?.toString().trim() ?? '';
    return SecondaryCameraConfig(
      id: rawId.isNotEmpty ? rawId : normalizedId,
      name: (json['name']?.toString().trim().isNotEmpty == true)
          ? json['name'].toString().trim()
          : 'Caméra secondaire',
      serverId: normalizedId,
      adminPassword: json['adminPassword']?.toString() ?? '',
      connectionMode:
          CameraConnectionMode.fromStorage(json['connectionMode']?.toString()),
      directBaseUrl: json['directBaseUrl']?.toString() ?? '',
      localCameraIp: json['localCameraIp']?.toString() ?? '',
      externalPort: (json['externalPort'] as num?)?.toInt(),
      autoUpdate:
          json['autoUpdate'] is bool ? json['autoUpdate'] as bool : null,
    );
  }

  SecondaryCameraConfig copyWith({
    String? id,
    String? name,
    String? serverId,
    String? adminPassword,
    CameraConnectionMode? connectionMode,
    String? directBaseUrl,
    String? localCameraIp,
    int? externalPort,
    bool? autoUpdate,
  }) {
    return SecondaryCameraConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      serverId: serverId ?? this.serverId,
      adminPassword: adminPassword ?? this.adminPassword,
      connectionMode: connectionMode ?? this.connectionMode,
      directBaseUrl: directBaseUrl ?? this.directBaseUrl,
      localCameraIp: localCameraIp ?? this.localCameraIp,
      externalPort: externalPort ?? this.externalPort,
      autoUpdate: autoUpdate ?? this.autoUpdate,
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
  final bool? autoUpdate;
  final List<SecondaryCameraConfig> secondaryCameras;

  const AppSettings({
    required this.serverId,
    required this.adminPassword,
    this.backgroundMonitoring = true,
    this.connectionMode = CameraConnectionMode.dynamicIdIpOq,
    this.directBaseUrl = '',
    this.localCameraIp = '',
    this.autoUpdate,
    this.secondaryCameras = const [],
  });

  const AppSettings.empty()
      : serverId = '',
        adminPassword = '',
        backgroundMonitoring = true,
        connectionMode = CameraConnectionMode.dynamicIdIpOq,
        directBaseUrl = '',
        localCameraIp = '',
        autoUpdate = null,
        secondaryCameras = const [];

  bool get usesDynamicDirectory =>
      connectionMode == CameraConnectionMode.dynamicIdIpOq;

  bool get hasDynamicPublicIpCamera =>
      usesDynamicDirectory ||
      secondaryCameras.any((c) => c.usesDynamicDirectory);

  bool get isConfigured => directBaseUrl.trim().isNotEmpty;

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

  bool get hasPendingSecondaryPasswordSync =>
      adminPassword.isNotEmpty &&
      secondaryCameras.any((c) => c.needsPasswordSync(adminPassword));

  bool get hasPendingSecondaryAutoUpdateSync =>
      autoUpdate != null &&
      secondaryCameras.any((c) => c.needsAutoUpdateSync(autoUpdate));

  bool get hasPendingSecondarySync =>
      hasPendingSecondaryPasswordSync || hasPendingSecondaryAutoUpdateSync;

  /// Retourne le premier port externe libre après 8353 (8354, 8355, ...).
  /// Le port 8353 est toujours réservé à la caméra principale.
  int nextAvailableSecondaryExternalPort() {
    final usedPorts = <int>{IpResolverClient.openQiaraPort};
    for (final cam in secondaryCameras) {
      if (cam.externalPort != null &&
          cam.externalPort! > IpResolverClient.openQiaraPort) {
        usedPorts.add(cam.externalPort!);
      }
    }
    var candidate = IpResolverClient.openQiaraPort + 1;
    while (usedPorts.contains(candidate)) {
      candidate++;
    }
    return candidate;
  }

  /// Génère le prochain nom par défaut disponible pour une caméra secondaire (`Caméra 2`, `Caméra 3`, ...).
  String nextSecondaryCameraDefaultName() {
    final existingNames = secondaryCameras
        .map((c) => c.name.trim().toLowerCase())
        .toSet();
    var index = 2;
    while (existingNames.contains('caméra $index')) {
      index++;
    }
    return 'Caméra $index';
  }

  /// Ensemble des identifiants normalisés déjà associés.
  Set<String> associatedServerIds({bool includePrimary = true}) {
    final ids = <String>{};
    if (includePrimary && normalizedServerId.isNotEmpty) {
      ids.add(normalizedServerId);
    }
    for (final cam in secondaryCameras) {
      if (cam.normalizedServerId.isNotEmpty) {
        ids.add(cam.normalizedServerId);
      }
    }
    return ids;
  }

  /// Ensemble des IPs locales déjà associées.
  Set<String> associatedLocalIps({bool includePrimary = true}) {
    final ips = <String>{};
    if (includePrimary && knownLocalCameraIp.isNotEmpty) {
      ips.add(knownLocalCameraIp.toLowerCase());
    }
    for (final cam in secondaryCameras) {
      if (cam.knownLocalCameraIp.isNotEmpty) {
        ips.add(cam.knownLocalCameraIp.toLowerCase());
      }
    }
    return ips;
  }

  AppSettings copyWith({
    String? serverId,
    String? adminPassword,
    bool? backgroundMonitoring,
    CameraConnectionMode? connectionMode,
    String? directBaseUrl,
    String? localCameraIp,
    bool? autoUpdate,
    List<SecondaryCameraConfig>? secondaryCameras,
  }) {
    return AppSettings(
      serverId: serverId ?? this.serverId,
      adminPassword: adminPassword ?? this.adminPassword,
      backgroundMonitoring: backgroundMonitoring ?? this.backgroundMonitoring,
      connectionMode: connectionMode ?? this.connectionMode,
      directBaseUrl: directBaseUrl ?? this.directBaseUrl,
      localCameraIp: localCameraIp ?? this.localCameraIp,
      autoUpdate: autoUpdate ?? this.autoUpdate,
      secondaryCameras: secondaryCameras ?? this.secondaryCameras,
    );
  }
}
