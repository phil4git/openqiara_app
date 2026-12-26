import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_settings.dart';
import '../models/openqiara_models.dart';
import '../services/ip_resolver_client.dart';
import '../services/notification_service.dart';
import '../services/openqiara_client.dart';
import '../services/settings_storage.dart';

final settingsStorageProvider = Provider<SettingsStorage>(
  (ref) => SettingsStorage(),
);

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService.instance,
);

final ipResolverProvider = Provider<IpResolverClient>(
  (ref) => IpResolverClient(),
);

enum CameraAuthProbeState {
  /// Caméra joignable sans mot de passe (aucun mot de passe admin défini).
  noPasswordRequired,

  /// Caméra joignable et authentifiée avec le mot de passe admin fourni.
  authenticated,

  /// Caméra joignable mais accès refusé (401/403) : mot de passe admin requis.
  passwordRequired,
}

class LocalCameraProbeResult {
  final ServerStatus? status;
  final String cameraIp;
  final CameraAuthProbeState authState;

  const LocalCameraProbeResult({
    this.status,
    required this.cameraIp,
    this.authState = CameraAuthProbeState.noPasswordRequired,
  });
}

typedef LocalCameraProbe = Future<LocalCameraProbeResult> Function(
  String baseUrl, {
  String adminPassword,
});

typedef LocalCameraSetAdminPassword = Future<void> Function(
  String baseUrl,
  String newPassword, {
  String currentPassword,
});

typedef LocalCameraSetAutoUpdate = Future<void> Function(
  String baseUrl,
  bool autoUpdate, {
  String adminPassword,
});

/// Sonde de connectivité locale vers `GET <baseUrl>/api/v1/status` d'openqiarad,
/// détecte si un mot de passe admin est exigé (401/403) ou absent, et résout l'IPv4 locale.
final localCameraProbeProvider = Provider<LocalCameraProbe>(
  (ref) => (String baseUrl, {String adminPassword = ''}) async {
    final host = Uri.tryParse(baseUrl)?.host ?? '';

    Future<String> resolveIp() async {
      var resolvedIp = host;
      final parsed = InternetAddress.tryParse(host);
      if (parsed != null) {
        resolvedIp = parsed.address;
      } else if (host.isNotEmpty) {
        try {
          final addrs = await InternetAddress.lookup(
            host,
            type: InternetAddressType.IPv4,
          );
          if (addrs.isNotEmpty) {
            resolvedIp = addrs.first.address;
          }
        } catch (_) {
          // Garde l'hôte en repli si la résolution IPv4 échoue
        }
      }
      return resolvedIp;
    }

    final client = OpenQiaraClient(
      baseUrl: baseUrl,
      adminPassword: adminPassword,
    );

    try {
      final status = await client.fetchStatus();
      final resolvedIp = await resolveIp();

      if (adminPassword.isEmpty) {
        return LocalCameraProbeResult(
          status: status,
          cameraIp: resolvedIp,
          authState: CameraAuthProbeState.noPasswordRequired,
        );
      }

      // Un mot de passe était déjà connu : vérifie si l'authentification est
      // activée côté caméra (sinon la caméra est ouverte et sans mot de passe).
      bool? passwordSet;
      try {
        passwordSet = await client.fetchAdminPasswordSet();
      } catch (_) {
        passwordSet = null;
      }

      return LocalCameraProbeResult(
        status: status,
        cameraIp: resolvedIp,
        authState: passwordSet == false
            ? CameraAuthProbeState.noPasswordRequired
            : CameraAuthProbeState.authenticated,
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        final resolvedIp = await resolveIp();
        return LocalCameraProbeResult(
          status: null,
          cameraIp: resolvedIp,
          authState: CameraAuthProbeState.passwordRequired,
        );
      }
      rethrow;
    }
  },
);

/// Configure un nouveau mot de passe admin sur une caméra locale (`PUT /api/v1/config/admin`).
final localCameraSetAdminPasswordProvider =
    Provider<LocalCameraSetAdminPassword>(
  (ref) => (
    String baseUrl,
    String newPassword, {
    String currentPassword = '',
  }) async {
    await OpenQiaraClient(
      baseUrl: baseUrl,
      adminPassword: currentPassword,
    ).setAdminPassword(newPassword);
  },
);

/// Configure les mises à jour automatiques sur une caméra locale (`PUT /api/v1/config/update`).
final localCameraSetAutoUpdateProvider = Provider<LocalCameraSetAutoUpdate>(
  (ref) => (
    String baseUrl,
    bool autoUpdate, {
    String adminPassword = '',
  }) async {
    await OpenQiaraClient(
      baseUrl: baseUrl,
      adminPassword: adminPassword,
    ).setAutoUpdate(autoUpdate);
  },
);

/// Charge et persiste la configuration dans flutter_secure_storage
class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    return ref.read(settingsStorageProvider).load();
  }

  Future<void> updateSettings(AppSettings next) async {
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Persiste immédiatement l'IP locale connue de la caméra principale (validée à l'étape 2),
  /// indépendamment du mode de connexion choisi ensuite (local ou Internet).
  Future<void> saveLocalCameraIp(String localIp) async {
    final cleanIp = IpResolverClient.extractCleanHost(localIp);
    if (cleanIp.isEmpty) return;
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    if (current.knownLocalCameraIp == cleanIp) return;
    final next = current.copyWith(localCameraIp: cleanIp);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Ajoute une caméra secondaire à la liste persistée.
  Future<void> addSecondaryCamera(SecondaryCameraConfig camera) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final next = current.copyWith(
      secondaryCameras: [...current.secondaryCameras, camera],
    );
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Renomme une caméra secondaire identifiée par [cameraId].
  Future<void> renameSecondaryCamera(String cameraId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final updated = current.secondaryCameras
        .map((c) => c.id == cameraId ? c.copyWith(name: trimmed) : c)
        .toList();
    final next = current.copyWith(secondaryCameras: updated);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Met à jour le mot de passe admin mémorisé d'une caméra secondaire.
  Future<void> updateSecondaryCameraPassword(
    String cameraId,
    String newPassword,
  ) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final updated = current.secondaryCameras
        .map((c) => c.id == cameraId ? c.copyWith(adminPassword: newPassword) : c)
        .toList();
    final next = current.copyWith(secondaryCameras: updated);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Supprime une caméra secondaire de la liste persistée.
  Future<void> removeSecondaryCamera(String cameraId) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final updated =
        current.secondaryCameras.where((c) => c.id != cameraId).toList();
    final next = current.copyWith(secondaryCameras: updated);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Persiste la valeur de référence `autoUpdate` de la caméra principale.
  Future<void> saveAutoUpdateReference(bool enabled) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    if (current.autoUpdate == enabled) return;
    final next = current.copyWith(autoUpdate: enabled);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Met à jour le paramètre `autoUpdate` mémorisé d'une caméra secondaire.
  Future<void> updateSecondaryCameraAutoUpdate(
    String cameraId,
    bool enabled,
  ) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final updated = current.secondaryCameras
        .map((c) => c.id == cameraId ? c.copyWith(autoUpdate: enabled) : c)
        .toList();
    final next = current.copyWith(secondaryCameras: updated);
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
  }

  /// Tente de synchroniser les paramètres partagés (mot de passe admin puis
  /// mises à jour automatiques) de toutes les caméras secondaires en attente
  /// pour les aligner sur ceux de la caméra principale.
  /// Retourne le nombre de caméras secondaires ayant eu au moins une mise à jour.
  Future<int> syncPendingSecondarySettings(
    SecondaryCameraController controller,
  ) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final primaryPassword = current.adminPassword;
    final primaryAutoUpdate = current.autoUpdate;
    if (!current.hasPendingSecondarySync) {
      return 0;
    }

    var syncedCameras = 0;
    final syncedPasswordsById = <String, String>{};
    final syncedAutoUpdateById = <String, bool>{};

    for (final cam in current.secondaryCameras) {
      var effectiveCam = cam;
      var cameraChanged = false;

      if (effectiveCam.needsPasswordSync(primaryPassword)) {
        final ok = await controller.syncPasswordWithPrimary(
          effectiveCam,
          primaryPassword,
        );
        if (ok) {
          syncedPasswordsById[cam.id] = primaryPassword;
          effectiveCam = effectiveCam.copyWith(adminPassword: primaryPassword);
          cameraChanged = true;
        } else {
          // Sans le bon mot de passe, inutile de tenter les autres réglages
          continue;
        }
      }

      if (effectiveCam.needsAutoUpdateSync(primaryAutoUpdate)) {
        final ok = await controller.syncAutoUpdateWithPrimary(
          effectiveCam,
          primaryAutoUpdate!,
        );
        if (ok) {
          syncedAutoUpdateById[cam.id] = primaryAutoUpdate;
          cameraChanged = true;
        }
      }

      if (cameraChanged) {
        syncedCameras++;
      }
    }

    if (syncedCameras > 0) {
      final latest = state.valueOrNull ?? current;
      final merged = latest.secondaryCameras.map((c) {
        var nextCam = c;
        if (syncedPasswordsById.containsKey(c.id)) {
          nextCam = nextCam.copyWith(adminPassword: syncedPasswordsById[c.id]);
        }
        if (syncedAutoUpdateById.containsKey(c.id)) {
          nextCam = nextCam.copyWith(autoUpdate: syncedAutoUpdateById[c.id]);
        }
        return nextCam;
      }).toList();
      final next = latest.copyWith(secondaryCameras: merged);
      await ref.read(settingsStorageProvider).save(next);
      state = AsyncData(next);
    }

    return syncedCameras;
  }

  /// Alias conservé pour synchroniser les caméras secondaires en attente.
  Future<int> syncPendingSecondaryPasswords(
    SecondaryCameraController controller,
  ) =>
      syncPendingSecondarySettings(controller);

  /// Vérifie si le téléphone est sur le réseau local du domicile (en sondant
  /// la caméra principale sur son IP locale). Si c'est le cas et qu'au moins une
  /// caméra utilise le mode IP publique dynamique, vérifie l'IPv4 publique
  /// courante et met automatiquement à jour les URLs si elle a changé.
  /// Retourne `true` si au moins une URL a été mise à jour.
  Future<bool> refreshDynamicPublicIpIfAtHome({
    required LocalCameraProbe probe,
    required IpResolverClient resolver,
  }) async {
    final current = state.valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    if (!current.hasDynamicPublicIpCamera) return false;

    final localIp = current.knownLocalCameraIp;
    final localUrl = localIp.isNotEmpty
        ? IpResolverClient.buildLocalCameraBaseUrl(localIp)
        : 'http://openqiara.local';

    try {
      final probeResult = await probe(
        localUrl,
        adminPassword: current.adminPassword,
      );
      if (probeResult.authState == CameraAuthProbeState.passwordRequired) {
        return false;
      }
    } catch (_) {
      // Hors du réseau local du domicile (4G/5G ou autre Wi-Fi) : ne rien modifier
      return false;
    }

    final String newPublicIp;
    try {
      newPublicIp = await resolver.fetchPublicIpv4();
    } catch (_) {
      return false;
    }
    if (!IpResolverClient.isValidIpv4Address(newPublicIp)) return false;

    final latest = state.valueOrNull ?? current;
    var changed = false;

    var nextPrimaryUrl = latest.directBaseUrl.trim();
    if (latest.usesDynamicDirectory) {
      final expectedPrimaryUrl = IpResolverClient.buildExternalCameraBaseUrl(
        newPublicIp,
        port: IpResolverClient.openQiaraPort,
      );
      if (expectedPrimaryUrl != nextPrimaryUrl) {
        nextPrimaryUrl = expectedPrimaryUrl;
        changed = true;
      }
    }

    final nextSecondaries = latest.secondaryCameras.map((cam) {
      if (!cam.usesDynamicDirectory) return cam;
      final port = cam.externalPort ?? (IpResolverClient.openQiaraPort + 1);
      final expectedUrl = IpResolverClient.buildExternalCameraBaseUrl(
        newPublicIp,
        port: port,
      );
      if (expectedUrl != cam.directBaseUrl.trim()) {
        changed = true;
        return cam.copyWith(directBaseUrl: expectedUrl);
      }
      return cam;
    }).toList();

    if (!changed) return false;

    final next = latest.copyWith(
      directBaseUrl: nextPrimaryUrl,
      secondaryCameras: nextSecondaries,
    );
    await ref.read(settingsStorageProvider).save(next);
    state = AsyncData(next);
    return true;
  }
}

/// Service léger pour les caméras secondaires (uniquement joignabilité,
/// flux vidéo HLS, cache objectif et mot de passe admin — jamais d'alarme ni SSE).
class SecondaryCameraController {
  SecondaryCameraController();

  Future<String> resolveBaseUrl(SecondaryCameraConfig camera) async {
    final direct = camera.directBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (direct.isEmpty) {
      throw StateError('URL de la caméra secondaire non configurée.');
    }
    return direct;
  }

  OpenQiaraClient _clientFor(String baseUrl, SecondaryCameraConfig camera) =>
      OpenQiaraClient(baseUrl: baseUrl, adminPassword: camera.adminPassword);

  /// Vérifie si la caméra secondaire est joignable (retourne `true` si l'URL répond).
  Future<bool> checkReachable(SecondaryCameraConfig camera) async {
    try {
      final baseUrl = await resolveBaseUrl(camera);
      await _clientFor(baseUrl, camera).fetchStatus();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ouvre le cache objectif, relance HLS et renvoie l'URL HLS prête à lire.
  Future<String> startStream(SecondaryCameraConfig camera) async {
    final baseUrl = await resolveBaseUrl(camera);
    await _clientFor(baseUrl, camera).startCameraStream();
    return '$baseUrl/stream/720p/HLS_TEST.m3u8';
  }

  /// Ferme le cache objectif d'une caméra secondaire (jamais armée).
  Future<void> closeShutter(SecondaryCameraConfig camera) async {
    final baseUrl = await resolveBaseUrl(camera);
    await _clientFor(baseUrl, camera).setShutter(open: false);
  }

  /// Lit le paramètre `upside_down` d'une caméra secondaire (`GET /api/v1/config/camera`).
  Future<bool> fetchUpsideDown(SecondaryCameraConfig camera) async {
    final baseUrl = await resolveBaseUrl(camera);
    return _clientFor(baseUrl, camera).fetchCameraUpsideDown();
  }

  /// Modifie le paramètre `upside_down` d'une caméra secondaire (`PUT /api/v1/config/camera`).
  Future<bool> setUpsideDown(
    SecondaryCameraConfig camera,
    bool upsideDown,
  ) async {
    final baseUrl = await resolveBaseUrl(camera);
    return _clientFor(baseUrl, camera).setCameraUpsideDown(upsideDown);
  }

  /// Modifie le mot de passe admin d'une caméra secondaire (`PUT /api/v1/config/admin`).
  Future<void> setAdminPassword(
    SecondaryCameraConfig camera,
    String newPassword,
  ) async {
    final baseUrl = await resolveBaseUrl(camera);
    await _clientFor(baseUrl, camera).setAdminPassword(newPassword);
  }

  /// Tente de synchroniser le mot de passe d'une caméra secondaire avec
  /// [primaryPassword]. Retourne `true` si la caméra est désormais synchronisée
  /// (mise à jour effectuée ou mot de passe déjà appliqué côté caméra), `false` sinon.
  Future<bool> syncPasswordWithPrimary(
    SecondaryCameraConfig camera,
    String primaryPassword,
  ) async {
    if (!camera.needsPasswordSync(primaryPassword)) return true;
    try {
      final baseUrl = await resolveBaseUrl(camera);
      try {
        await _clientFor(baseUrl, camera).setAdminPassword(primaryPassword);
        return true;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 401 || code == 403) {
          // Vérifie si la caméra possède déjà le mot de passe principal
          await OpenQiaraClient(
            baseUrl: baseUrl,
            adminPassword: primaryPassword,
          ).fetchStatus();
          return true;
        }
        return false;
      }
    } catch (_) {
      return false;
    }
  }

  /// Tente de synchroniser le paramètre `auto` (`PUT /api/v1/config/update`)
  /// d'une caméra secondaire avec [primaryAutoUpdate].
  Future<bool> syncAutoUpdateWithPrimary(
    SecondaryCameraConfig camera,
    bool primaryAutoUpdate,
  ) async {
    if (!camera.needsAutoUpdateSync(primaryAutoUpdate)) return true;
    try {
      final baseUrl = await resolveBaseUrl(camera);
      await _clientFor(baseUrl, camera).setAutoUpdate(primaryAutoUpdate);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final secondaryCameraControllerProvider = Provider<SecondaryCameraController>(
  (ref) => SecondaryCameraController(),
);

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

enum ConnectionStatus {
  unconfigured,
  connecting,
  connected,
  reconnecting,
  paused,
}

class OpenQiaraState {
  final ConnectionStatus connection;
  final String? resolvedBaseUrl;
  final ServerStatus? status;
  final AlarmStatus? alarm;
  final List<Sensor> sensors;
  final CameraSensorState camera;
  final SirenConfigState sirenConfig;
  final bool? autoUpdateEnabled;
  final bool? webUiEnabled;
  final bool? homeKitEnabled;
  final bool? cameraUpsideDown;
  final bool commandInProgress;
  final String? lastMessage;

  const OpenQiaraState({
    this.connection = ConnectionStatus.unconfigured,
    this.resolvedBaseUrl,
    this.status,
    this.alarm,
    this.sensors = const [],
    this.camera = const CameraSensorState(),
    this.sirenConfig = const SirenConfigState(),
    this.autoUpdateEnabled,
    this.webUiEnabled,
    this.homeKitEnabled,
    this.cameraUpsideDown,
    this.commandInProgress = false,
    this.lastMessage,
  });

  String? get effectiveStreamUrl => resolvedBaseUrl != null
      ? '$resolvedBaseUrl/stream/720p/HLS_TEST.m3u8'
      : null;

  OpenQiaraState copyWith({
    ConnectionStatus? connection,
    String? resolvedBaseUrl,
    ServerStatus? status,
    AlarmStatus? alarm,
    List<Sensor>? sensors,
    CameraSensorState? camera,
    SirenConfigState? sirenConfig,
    bool? autoUpdateEnabled,
    bool? webUiEnabled,
    bool? homeKitEnabled,
    bool? cameraUpsideDown,
    bool? commandInProgress,
    String? lastMessage,
  }) {
    return OpenQiaraState(
      connection: connection ?? this.connection,
      resolvedBaseUrl: resolvedBaseUrl ?? this.resolvedBaseUrl,
      status: status ?? this.status,
      alarm: alarm ?? this.alarm,
      sensors: sensors ?? this.sensors,
      camera: camera ?? this.camera,
      sirenConfig: sirenConfig ?? this.sirenConfig,
      autoUpdateEnabled: autoUpdateEnabled ?? this.autoUpdateEnabled,
      webUiEnabled: webUiEnabled ?? this.webUiEnabled,
      homeKitEnabled: homeKitEnabled ?? this.homeKitEnabled,
      cameraUpsideDown: cameraUpsideDown ?? this.cameraUpsideDown,
      commandInProgress: commandInProgress ?? this.commandInProgress,
      lastMessage: lastMessage ?? this.lastMessage,
    );
  }
}

/// Gère le cycle de vie SSE (résolution IP + reconnexion exponentielle 1s -> 30s) et les commandes
class OpenQiaraNotifier extends Notifier<OpenQiaraState> {
  AppSettings? _settings;
  OpenQiaraClient? _client;
  CancelToken? _sseCancelToken;
  StreamSubscription<SseMessage>? _sseSub;
  Timer? _reconnectTimer;
  int _retryAttempt = 0;
  int _sessionGen = 0;
  bool _isBackgrounded = false;
  bool _backgroundMonitoringEnabled = true;
  AlarmStatus? _lastAlarmBaseline;
  Map<String, dynamic>? _homeKitConfig;
  NotificationService? _notifications;

  @override
  OpenQiaraState build() {
    final notifications = ref.read(notificationServiceProvider);
    _notifications = notifications;

    ref.onDispose(() {
      _teardown();
      notifications.stopMonitorService();
    });

    final primarySnapshot = ref.watch(
      settingsProvider.select((async) {
        final s = async.valueOrNull;
        if (s == null) return null;
        return (
          serverId: s.serverId,
          adminPassword: s.adminPassword,
          backgroundMonitoring: s.backgroundMonitoring,
          connectionMode: s.connectionMode,
          directBaseUrl: s.directBaseUrl,
          localCameraIp: s.localCameraIp,
        );
      }),
    );
    final settings = primarySnapshot == null
        ? null
        : AppSettings(
            serverId: primarySnapshot.serverId,
            adminPassword: primarySnapshot.adminPassword,
            backgroundMonitoring: primarySnapshot.backgroundMonitoring,
            connectionMode: primarySnapshot.connectionMode,
            directBaseUrl: primarySnapshot.directBaseUrl,
            localCameraIp: primarySnapshot.localCameraIp,
          );

    _teardown();
    _lastAlarmBaseline = null;
    _client = null;

    if (settings == null || !settings.isConfigured) {
      _settings = null;
      _backgroundMonitoringEnabled = false;
      Future.microtask(notifications.stopMonitorService);
      return const OpenQiaraState(
        connection: ConnectionStatus.unconfigured,
        lastMessage: 'Configurez l\'ID du serveur OpenQiara dans les réglages.',
      );
    }

    _settings = settings;
    _isBackgrounded = false;
    _backgroundMonitoringEnabled = settings.backgroundMonitoring;
    final gen = ++_sessionGen;

    Future.microtask(() async {
      await notifications.requestPermissions();
      if (gen != _sessionGen) return;
      if (_backgroundMonitoringEnabled) {
        await notifications.startOrUpdateMonitorService(
          text: 'Connexion au serveur OpenQiara...',
        );
      } else {
        await notifications.stopMonitorService();
      }
      if (gen != _sessionGen) return;
      await _startSession(gen);
    });

    return const OpenQiaraState(
      connection: ConnectionStatus.connecting,
      lastMessage: 'Résolution de l\'adresse du serveur OpenQiara...',
    );
  }

  Future<void> _startSession(int gen) async {
    final settings = _settings;
    if (gen != _sessionGen || settings == null || _isBackgrounded) {
      return;
    }

    final resolvedUrl = settings.directBaseUrl.trim();
    if (resolvedUrl.isEmpty) {
      state = state.copyWith(
        connection: ConnectionStatus.unconfigured,
        lastMessage: 'URL de la caméra non configurée.',
      );
      return;
    }

    _client = OpenQiaraClient(
      baseUrl: resolvedUrl,
      adminPassword: settings.adminPassword,
    );
    state = state.copyWith(
      connection: ConnectionStatus.connecting,
      resolvedBaseUrl: resolvedUrl,
      lastMessage: 'Connexion à $resolvedUrl...',
    );

    await Future.wait([
      refreshStatus(),
      refreshAlarm(silent: _lastAlarmBaseline == null),
      refreshSensors(),
      refreshAlarmConfig(),
      refreshUpdateConfig(),
      refreshWebConfig(),
      refreshHomeKitConfig(),
      refreshCameraConfig(),
    ]);
    if (gen != _sessionGen || _isBackgrounded) return;
    await _connectSse(gen);
  }

  Future<void> _connectSse(int gen) async {
    if (gen != _sessionGen || _client == null || _isBackgrounded) return;

    _closeSseConnection();
    final cancelToken = CancelToken();
    _sseCancelToken = cancelToken;

    try {
      final stream = await _client!.openEventsStream(cancelToken);
      if (gen != _sessionGen || _isBackgrounded || cancelToken.isCancelled) {
        return;
      }

      _retryAttempt = 0;
      state = state.copyWith(
        connection: ConnectionStatus.connected,
        lastMessage: 'Flux SSE actif (/api/v1/events).',
      );
      _syncMonitorServiceBanner();

      _sseSub = stream.listen(
        (msg) => _onSseMessage(gen, msg),
        onError: (err) {
          if (gen != _sessionGen ||
              cancelToken.isCancelled ||
              (err is DioException && err.type == DioExceptionType.cancel)) {
            return;
          }
          _scheduleReconnect(gen, 'Erreur SSE : $err');
        },
        onDone: () {
          if (gen != _sessionGen || cancelToken.isCancelled) return;
          _scheduleReconnect(gen, 'Connexion SSE fermée.');
        },
        cancelOnError: true,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || gen != _sessionGen) return;
      _scheduleReconnect(gen, OpenQiaraClient.formatDioError(e));
    } catch (e) {
      if (gen != _sessionGen) return;
      _scheduleReconnect(gen, e.toString());
    }
  }

  void _onSseMessage(int gen, SseMessage msg) {
    if (gen != _sessionGen) return;
    try {
      final decoded = jsonDecode(msg.data);
      switch (msg.event) {
        case 'status':
          if (decoded is Map<String, dynamic>) {
            state = state.copyWith(
              status: ServerStatus.fromJson(decoded),
              camera: _mergeCameraJson(state.camera, decoded),
            );
          }
          break;
        case 'camera':
        case 'shutter':
          if (decoded is Map<String, dynamic>) {
            state = state.copyWith(
              camera: _mergeCameraJson(state.camera, decoded),
            );
          }
          break;
        case 'alarm':
          if (decoded is Map<String, dynamic>) {
            _handleAlarmUpdate(AlarmStatus.fromJson(decoded));
          }
          break;
        case 'sensor':
          if (decoded is Map<String, dynamic>) {
            _upsertSensor(decoded);
          }
          break;
        case 'sensors':
          refreshSensors();
          break;
      }
    } catch (_) {
      // Ignore les messages malformés
    }
  }

  void _upsertSensor(Map<String, dynamic> patch) {
    final id = patch['id'];
    final nextList = [...state.sensors];
    final idx = nextList.indexWhere((s) => s.id == id);
    if (idx >= 0) {
      nextList[idx] = nextList[idx].mergeJson(patch);
    } else {
      nextList.add(Sensor.fromJson(patch));
    }
    state = state.copyWith(sensors: nextList);
  }

  void _scheduleReconnect(int gen, String reason) {
    if (gen != _sessionGen || _isBackgrounded) return;
    _closeSseConnection();

    // Backoff exponentiel : 1s, 2s, 4s, 8s, 16s, plafonné à 30s
    final seconds = min(30, pow(2, _retryAttempt).toInt());
    _retryAttempt++;

    state = state.copyWith(
      connection: ConnectionStatus.reconnecting,
      lastMessage: '$reason — Nouvelle tentative dans ${seconds}s...',
    );
    _syncMonitorServiceBanner();

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      _startSession(gen);
    });
  }

  /// Appelé lorsque l'application passe en arrière-plan
  void pauseForBackground() {
    if (_settings == null || _isBackgrounded) return;
    _isBackgrounded = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeSseConnection('Mise en arrière-plan');

    state = state.copyWith(
      connection: ConnectionStatus.paused,
      lastMessage: 'Connexion en pause (arrière-plan).',
    );
  }

  /// Appelé au retour au premier plan : re-résout l'IP, resynchronise et rouvre le SSE
  void resumeFromBackground() {
    if (_settings == null || !_isBackgrounded) return;
    _isBackgrounded = false;
    _retryAttempt = 0;
    _reconnectTimer?.cancel();

    state = state.copyWith(
      connection: ConnectionStatus.connecting,
      lastMessage: 'Reconnexion au retour au premier plan...',
    );

    final gen = ++_sessionGen;
    _startSession(gen);
  }

  void forceReconnect() {
    if (_settings == null) return;
    _isBackgrounded = false;
    _retryAttempt = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final gen = ++_sessionGen;
    _closeSseConnection('Reconnexion manuelle');
    _startSession(gen);
  }

  void _handleAlarmUpdate(AlarmStatus nextAlarm, {bool silent = false}) {
    final payload = silent
        ? null
        : buildAlarmNotification(
            previous: _lastAlarmBaseline,
            next: nextAlarm,
            sensors: state.sensors,
          );
    _lastAlarmBaseline = nextAlarm;
    state = state.copyWith(alarm: nextAlarm);
    _syncMonitorServiceBanner();
    if (payload != null) {
      _notifications?.showAlarmNotification(payload);
    }
  }

  void _syncMonitorServiceBanner() {
    if (!_backgroundMonitoringEnabled) return;
    final statusText = switch (state.connection) {
      ConnectionStatus.connected =>
        'Surveillance active • ${state.alarm?.state.label ?? "Connecté"}',
      ConnectionStatus.reconnecting => 'Reconnexion à OpenQiara...',
      ConnectionStatus.connecting => 'Connexion à OpenQiara...',
      ConnectionStatus.paused => 'Surveillance en pause',
      ConnectionStatus.unconfigured => 'Non configuré',
    };
    _notifications?.startOrUpdateMonitorService(text: statusText);
  }

  Future<void> refreshAlarm({bool silent = false}) async {
    if (_client == null) return;
    try {
      final alarm = await _client!.fetchAlarm();
      if (alarm != null) {
        _handleAlarmUpdate(alarm, silent: silent);
      }
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> refreshSensors() async {
    if (_client == null) return;
    try {
      final list = await _client!.fetchSensors();
      state = state.copyWith(sensors: list);
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> updateSensor(
    dynamic sensorId, {
    String? label,
    bool? nightAllowed,
    bool? instant,
  }) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.updateSensor(
      sensorId,
      label: label,
      nightAllowed: nightAllowed,
      instant: instant,
    );
    final patch = <String, dynamic>{
      if (label != null) 'label': label,
      if (nightAllowed != null) 'night_allowed': nightAllowed,
      if (instant != null) 'instant': instant,
    };
    if (patch.isNotEmpty) {
      final nextList = state.sensors
          .map((s) => s.id == sensorId ? s.mergeJson(patch) : s)
          .toList();
      state = state.copyWith(sensors: nextList);
    }
  }

  Future<void> deleteSensor(dynamic sensorId) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.deleteSensor(sensorId);
    final nextList = state.sensors.where((s) => s.id != sensorId).toList();
    state = state.copyWith(sensors: nextList);
  }

  Future<void> testSiren() async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.testSiren();
  }

  Future<void> refreshStatus() async {
    if (_client == null) return;
    try {
      final status = await _client!.fetchStatus();
      state = state.copyWith(status: status);
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> refreshUpdateConfig() async {
    final client = _client;
    if (client == null) return;
    final gen = _sessionGen;
    try {
      final auto = await client.fetchAutoUpdate();
      if (gen != _sessionGen) return;
      state = state.copyWith(autoUpdateEnabled: auto);
      await ref.read(settingsProvider.notifier).saveAutoUpdateReference(auto);
    } on DioException catch (e) {
      if (gen != _sessionGen) return;
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  /// Modifie le paramètre mises à jour automatiques de la caméra principale puis
  /// de toutes les caméras secondaires associées. Si la caméra principale échoue,
  /// aucune caméra secondaire n'est modifiée. Les caméras secondaires injoignables
  /// conservent leur ancienne valeur et seront synchronisées dès qu'elles répondront.
  /// Retourne le nombre de caméras secondaires encore en attente de synchronisation.
  Future<int> setAutoUpdate(bool enabled) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    final actual = await _client!.setAutoUpdate(enabled);
    state = state.copyWith(autoUpdateEnabled: actual);

    final current = ref.read(settingsProvider).valueOrNull ??
        await ref.read(settingsStorageProvider).load();
    final secondaryController = ref.read(secondaryCameraControllerProvider);
    var pendingCount = 0;
    final updatedSecondaries = <SecondaryCameraConfig>[];

    for (final cam in current.secondaryCameras) {
      final synced =
          await secondaryController.syncAutoUpdateWithPrimary(cam, actual);
      if (synced) {
        updatedSecondaries.add(cam.copyWith(autoUpdate: actual));
      } else {
        updatedSecondaries.add(cam);
        pendingCount++;
      }
    }

    await ref.read(settingsProvider.notifier).updateSettings(
          current.copyWith(
            autoUpdate: actual,
            secondaryCameras: updatedSecondaries,
          ),
        );
    return pendingCount;
  }

  Future<void> refreshWebConfig() async {
    if (_client == null) return;
    try {
      final enabled = await _client!.fetchWebEnabled();
      state = state.copyWith(webUiEnabled: enabled);
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<bool> setWebUiEnabled(bool enabled) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    final restartRequired = await _client!.setWebEnabled(enabled);
    state = state.copyWith(webUiEnabled: enabled);
    return restartRequired;
  }

  Future<void> refreshHomeKitConfig() async {
    if (_client == null) return;
    try {
      final cfg = await _client!.fetchHomeKitConfig();
      _homeKitConfig = cfg;
      state = state.copyWith(homeKitEnabled: cfg['enabled'] == true);
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> setHomeKitEnabled(bool enabled) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    Map<String, dynamic>? cfg = _homeKitConfig;
    if (cfg == null) {
      try {
        cfg = await _client!.fetchHomeKitConfig();
      } catch (_) {
        cfg = null;
      }
    }
    await _client!.setHomeKitEnabled(enabled, currentConfig: cfg);
    _homeKitConfig = {
      if (cfg != null) ...cfg,
      'enabled': enabled,
    };
    state = state.copyWith(homeKitEnabled: enabled);
  }

  Future<void> refreshCameraConfig() async {
    if (_client == null) return;
    try {
      final upsideDown = await _client!.fetchCameraUpsideDown();
      state = state.copyWith(cameraUpsideDown: upsideDown);
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> setCameraUpsideDown(bool upsideDown) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    final actual = await _client!.setCameraUpsideDown(upsideDown);
    state = state.copyWith(cameraUpsideDown: actual);
  }

  /// Change le mot de passe admin de la caméra principale puis de toutes les
  /// caméras secondaires associées. Si la caméra principale échoue, aucune caméra
  /// secondaire n'est modifiée. Les caméras secondaires injoignables conservent
  /// leur ancien mot de passe et seront synchronisées dès qu'elles répondront.
  /// Retourne le nombre de caméras secondaires encore en attente de synchronisation.
  Future<int> changeAdminPassword(String newPassword) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.setAdminPassword(newPassword);

    final current = ref.read(settingsProvider).valueOrNull ??
        await ref.read(settingsStorageProvider).load();

    final secondaryController = ref.read(secondaryCameraControllerProvider);
    var pendingCount = 0;
    final updatedSecondaries = <SecondaryCameraConfig>[];
    for (final cam in current.secondaryCameras) {
      final synced =
          await secondaryController.syncPasswordWithPrimary(cam, newPassword);
      if (synced) {
        updatedSecondaries.add(cam.copyWith(adminPassword: newPassword));
      } else {
        updatedSecondaries.add(cam);
        pendingCount++;
      }
    }

    await ref.read(settingsProvider.notifier).updateSettings(
          current.copyWith(
            adminPassword: newPassword,
            secondaryCameras: updatedSecondaries,
          ),
        );
    return pendingCount;
  }

  Future<void> rebootCamera() async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.rebootCamera();
  }

  Future<void> sendAlarmCommand(AlarmCommand command) async {
    if (_client == null || state.commandInProgress) return;
    state = state.copyWith(
      commandInProgress: true,
      lastMessage: 'Envoi de "${command.apiValue}"...',
    );
    try {
      await _client!.sendAlarmCommand(command);
      state = state.copyWith(
        commandInProgress: false,
        lastMessage: 'Commande acceptée — en attente de confirmation SSE.',
      );
    } on DioException catch (e) {
      state = state.copyWith(
        commandInProgress: false,
        lastMessage: OpenQiaraClient.formatDioError(e),
      );
    }
  }

  CameraSensorState _mergeCameraJson(
    CameraSensorState current,
    Map<String, dynamic> data,
  ) {
    bool? motion = current.motion;
    if (data['camera_motion'] is bool) {
      motion = data['camera_motion'] as bool;
    } else if (data['motion'] is bool) {
      motion = data['motion'] as bool;
    } else if (data['person'] is bool) {
      motion = data['person'] as bool;
    }

    bool? shutterOpen = current.shutterOpen;
    if (data['shutter_open'] is bool) {
      shutterOpen = data['shutter_open'] as bool;
    } else if (data['shutter_closed'] is bool) {
      shutterOpen = !(data['shutter_closed'] as bool);
    } else if (data['open'] is bool) {
      shutterOpen = data['open'] as bool;
    }

    final shutterFollows = data['shutter_follows'] is String
        ? data['shutter_follows'] as String
        : current.shutterFollows;

    bool? rememberedNightAllowed = current.rememberedNightAllowed;
    if (shutterFollows == 'away') {
      rememberedNightAllowed = true;
    } else if (shutterFollows == 'all') {
      rememberedNightAllowed = false;
    }

    return CameraSensorState(
      motion: motion,
      shutterOpen: shutterOpen,
      shutterFollows: shutterFollows,
      rememberedNightAllowed: rememberedNightAllowed,
    );
  }

  SirenConfigState _mergeSirenConfigJson(
    SirenConfigState current,
    Map<String, dynamic> data,
  ) {
    final sirenSounds = data['siren_sounds'] is String
        ? data['siren_sounds'] as String
        : current.sirenSounds;

    bool? rememberedDelayBeeps = current.rememberedDelayBeeps;
    if (sirenSounds == 'all') {
      rememberedDelayBeeps = true;
    } else if (sirenSounds == 'alarm_only') {
      rememberedDelayBeeps = false;
    }

    return SirenConfigState(
      armingDelaySeconds:
          (data['arming_delay_seconds'] as num?)?.toInt() ??
              current.armingDelaySeconds,
      pendingDelaySeconds:
          (data['pending_delay_seconds'] as num?)?.toInt() ??
              current.pendingDelaySeconds,
      wailDurationSeconds:
          (data['wail_duration_seconds'] as num?)?.toInt() ??
              current.wailDurationSeconds,
      sirenSounds: sirenSounds,
      rememberedDelayBeeps: rememberedDelayBeeps,
    );
  }

  Future<void> refreshAlarmConfig() async {
    if (_client == null) return;
    try {
      final cfg = await _client!.fetchAlarmConfig();
      state = state.copyWith(
        camera: _mergeCameraJson(state.camera, cfg),
        sirenConfig: _mergeSirenConfigJson(state.sirenConfig, cfg),
      );
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
    }
  }

  Future<void> updateSirenTimings({
    required int armingDelaySeconds,
    required int pendingDelaySeconds,
    required int wailDurationSeconds,
  }) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.updateAlarmConfig({
      'arming_delay_seconds': armingDelaySeconds,
      'pending_delay_seconds': pendingDelaySeconds,
      'wail_duration_seconds': wailDurationSeconds,
    });
    state = state.copyWith(
      sirenConfig: state.sirenConfig.copyWith(
        armingDelaySeconds: armingDelaySeconds,
        pendingDelaySeconds: pendingDelaySeconds,
        wailDurationSeconds: wailDurationSeconds,
      ),
    );
  }

  Future<void> setSirenDelayBeeps(bool enabled) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    final mode = enabled ? 'all' : 'alarm_only';
    await _client!.updateAlarmConfig({'siren_sounds': mode});
    state = state.copyWith(
      sirenConfig: state.sirenConfig.copyWith(
        sirenSounds: mode,
        rememberedDelayBeeps: enabled,
      ),
    );
  }

  Future<void> setSirenDisabled(bool disabled) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    if (disabled) {
      final remembered = state.sirenConfig.sirenSounds == 'all' ||
              state.sirenConfig.sirenSounds == 'alarm_only'
          ? state.sirenConfig.delayBeeps
          : (state.sirenConfig.rememberedDelayBeeps ?? true);
      await _client!.updateAlarmConfig({'siren_sounds': 'none'});
      state = state.copyWith(
        sirenConfig: state.sirenConfig.copyWith(
          sirenSounds: 'none',
          rememberedDelayBeeps: remembered,
        ),
      );
    } else {
      final beeps = state.sirenConfig.delayBeeps;
      final mode = beeps ? 'all' : 'alarm_only';
      await _client!.updateAlarmConfig({'siren_sounds': mode});
      state = state.copyWith(
        sirenConfig: state.sirenConfig.copyWith(
          sirenSounds: mode,
          rememberedDelayBeeps: beeps,
        ),
      );
    }
  }

  Future<void> setCameraNightAllowed(bool allowed) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    final mode = allowed ? 'away' : 'all';
    await _client!.setShutterFollows(mode);
    state = state.copyWith(
      camera: state.camera.copyWith(
        shutterFollows: mode,
        rememberedNightAllowed: allowed,
      ),
    );
  }

  Future<void> setCameraManualShutter(bool manual) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    if (manual) {
      final remembered = state.camera.shutterFollows == 'away' ||
              state.camera.shutterFollows == 'all'
          ? state.camera.nightAllowed
          : (state.camera.rememberedNightAllowed ?? true);
      await _client!.setShutterFollows('none');
      state = state.copyWith(
        camera: state.camera.copyWith(
          shutterFollows: 'none',
          rememberedNightAllowed: remembered,
        ),
      );
    } else {
      final nightAllowed = state.camera.nightAllowed;
      final mode = nightAllowed ? 'away' : 'all';
      await _client!.setShutterFollows(mode);
      state = state.copyWith(
        camera: state.camera.copyWith(
          shutterFollows: mode,
          rememberedNightAllowed: nightAllowed,
        ),
      );
    }
  }

  Future<bool> startCameraStream() async {
    if (_client == null) return false;
    try {
      await _client!.startCameraStream();
      state = state.copyWith(
        camera: state.camera.copyWith(shutterOpen: true),
      );
      return true;
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
      return false;
    }
  }

  Future<bool> setShutter({required bool open}) async {
    if (_client == null) return false;
    try {
      final actualOpen = await _client!.setShutter(open: open);
      state = state.copyWith(
        camera: state.camera.copyWith(shutterOpen: actualOpen),
        lastMessage: actualOpen
            ? 'Commande d\'ouverture du cache objectif envoyée.'
            : 'Commande de fermeture du cache objectif envoyée.',
      );
      return true;
    } on DioException catch (e) {
      state = state.copyWith(lastMessage: OpenQiaraClient.formatDioError(e));
      return false;
    }
  }

  Future<KpdCodesResponse> fetchKpdCodes({int? sensorId}) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    return _client!.fetchKpdCodes(sensorId: sensorId);
  }

  Future<void> saveKpdCodes(List<KpdCode> codes, {int? sensorId}) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    await _client!.saveKpdCodes(codes, sensorId: sensorId);
  }

  Future<String> startSensorPairing(String type) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    return _client!.startSensorPairing(type);
  }

  Future<Map<String, dynamic>> pollSensorPairing(String session) async {
    if (_client == null) {
      throw StateError('Serveur OpenQiara non configuré.');
    }
    return _client!.pollSensorPairing(session);
  }

  Future<void> cancelSensorPairing(String session) async {
    if (_client == null) return;
    await _client!.cancelSensorPairing(session);
  }

  void _closeSseConnection([String? reason]) {
    final token = _sseCancelToken;
    _sseCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel(reason);
    }

    final sub = _sseSub;
    _sseSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
  }

  void _teardown() {
    _sessionGen++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeSseConnection('Arrêt session');
  }
}

final openQiaraProvider =
    NotifierProvider<OpenQiaraNotifier, OpenQiaraState>(OpenQiaraNotifier.new);