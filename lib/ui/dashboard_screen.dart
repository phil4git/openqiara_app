import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/app_settings.dart';
import '../providers/app_providers.dart';
import '../services/ip_resolver_client.dart';
import '../services/openqiara_client.dart';
import 'fullscreen_camera_screen.dart';
import 'sensor_pairing_screen.dart';
import 'settings_screen.dart';
import 'widgets/alarm_card.dart';
import 'widgets/camera_sensor_card.dart';
import 'widgets/camera_tile_card.dart';
import 'widgets/keypad_codes_card.dart';
import 'widgets/secondary_camera_card.dart';
import 'widgets/sensor_card.dart';

/// Détermine si `media_kit` a décodé et commencé à afficher la première image
/// réelle du flux vidéo (permet d'arrêter immédiatement le compte à rebours
/// dès que la vidéo démarre, sans attendre la fin du décompte).
bool isCameraFirstFrameReady(PlayerState state) {
  if (!state.playing) return false;
  final hasDimensions = (state.width ?? 0) > 0 && (state.height ?? 0) > 0;
  final hasVideoParams =
      (state.videoParams.w ?? 0) > 0 && (state.videoParams.h ?? 0) > 0;
  return hasDimensions || hasVideoParams || state.position > Duration.zero;
}

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  static const String _primaryCameraKey = '__primary__';

  late final Player _player;
  late final VideoController _videoController;
  int _selectedTab = 0;
  String? _expandedCameraId = _primaryCameraKey;
  String _activeVideoCameraId = _primaryCameraKey;
  String? _playingCameraId;
  String? _loadingCameraId;
  bool _playerOpenRequested = false;
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  final Map<String, bool> _secondaryReachable = {};
  final Map<String, bool> _secondaryUpsideDown = {};
  final Set<String> _upsideDownBusyIds = {};
  Timer? _passwordSyncTimer;
  bool _passwordSyncInProgress = false;
  Timer? _dynamicPublicIpTimer;
  bool _dynamicPublicIpCheckInProgress = false;
  bool _wasPlayingBeforeBackground = false;
  bool _cameraActionInProgress = false;
  bool _primaryCameraUnreachable = false;
  bool _startupAssociationChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = Player();
    _videoController = VideoController(_player);
    _playerSubs.addAll([
      _player.stream.error.listen((err) {
        if (!mounted) return;
        if (_playingCameraId != null || _loadingCameraId != null) {
          setState(() {
            _playingCameraId = null;
            _clearCameraLoading();
          });
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur flux : $err')),
        );
      }),
      _player.stream.width.listen((_) => _checkIfFirstFrameReady()),
      _player.stream.height.listen((_) => _checkIfFirstFrameReady()),
      _player.stream.videoParams.listen((_) => _checkIfFirstFrameReady()),
      _player.stream.buffering.listen((_) => _checkIfFirstFrameReady()),
      _player.stream.playing.listen((_) => _checkIfFirstFrameReady()),
      _player.stream.position.listen((_) => _checkIfFirstFrameReady()),
    ]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final loaded = ref.read(settingsProvider).valueOrNull;
      if (loaded != null) {
        _maybeLaunchAssociationOnStartup(loaded);
        _updatePasswordSyncSchedule(loaded);
        _updateDynamicPublicIpSchedule(loaded);
      }
    });
  }

  void _maybeLaunchAssociationOnStartup(AppSettings settings) {
    if (_startupAssociationChecked) return;
    _startupAssociationChecked = true;
    if (!shouldLaunchAssociationOnStartup(settings)) return;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final result = await showCameraAssociationDialog(
        context,
        adminPassword: settings.adminPassword,
        initialLocalIp: settings.knownLocalCameraIp,
        externalPort: IpResolverClient.openQiaraPort,
        primaryServerId: settings.serverId,
        primaryLocalIp: settings.knownLocalCameraIp,
        secondaryServerIds: settings.associatedServerIds(includePrimary: false),
        secondaryLocalIps: settings.associatedLocalIps(includePrimary: false),
      );
      if (result == null || !mounted) return;
      final current = ref.read(settingsProvider).valueOrNull ?? settings;
      await ref.read(settingsProvider.notifier).updateSettings(
            current.copyWith(
              serverId: result.serverId,
              adminPassword: result.adminPassword,
              connectionMode: result.connectionMode,
              directBaseUrl: result.directBaseUrl,
              localCameraIp: result.localCameraIp,
            ),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Association à la caméra OpenQiara terminée.'),
        ),
      );
    });
  }

  @override
  void dispose() {
    for (final sub in _playerSubs) {
      unawaited(sub.cancel());
    }
    _playerSubs.clear();
    _passwordSyncTimer?.cancel();
    _dynamicPublicIpTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _player.dispose();
    super.dispose();
  }

  void _clearCameraLoading() {
    _loadingCameraId = null;
    _playerOpenRequested = false;
  }

  void _checkIfFirstFrameReady() {
    if (!mounted || _loadingCameraId == null || !_playerOpenRequested) {
      return;
    }
    if (isCameraFirstFrameReady(_player.state)) {
      setState(_clearCameraLoading);
    }
  }

  void _updateDynamicPublicIpSchedule(AppSettings settings) {
    if (!settings.hasDynamicPublicIpCamera) {
      _dynamicPublicIpTimer?.cancel();
      _dynamicPublicIpTimer = null;
      return;
    }
    final alreadyScheduled = _dynamicPublicIpTimer != null;
    _dynamicPublicIpTimer ??= Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_checkDynamicPublicIpIfAtHome()),
    );
    if (!alreadyScheduled) {
      unawaited(_checkDynamicPublicIpIfAtHome());
    }
  }

  Future<void> _checkDynamicPublicIpIfAtHome() async {
    if (_dynamicPublicIpCheckInProgress || !mounted) return;
    final current = ref.read(settingsProvider).valueOrNull;
    if (current == null || !current.hasDynamicPublicIpCamera) {
      _dynamicPublicIpTimer?.cancel();
      _dynamicPublicIpTimer = null;
      return;
    }
    _dynamicPublicIpCheckInProgress = true;
    try {
      await ref.read(settingsProvider.notifier).refreshDynamicPublicIpIfAtHome(
            probe: ref.read(localCameraProbeProvider),
            resolver: ref.read(ipResolverProvider),
          );
    } finally {
      _dynamicPublicIpCheckInProgress = false;
    }
  }

  void _updatePasswordSyncSchedule(AppSettings settings) {
    if (!settings.hasPendingSecondarySync) {
      _passwordSyncTimer?.cancel();
      _passwordSyncTimer = null;
      return;
    }
    _passwordSyncTimer ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_syncPendingSecondaryPasswords()),
    );
    unawaited(_syncPendingSecondaryPasswords());
  }

  Future<void> _syncPendingSecondaryPasswords() async {
    if (_passwordSyncInProgress || !mounted) return;
    final current = ref.read(settingsProvider).valueOrNull;
    if (current == null || !current.hasPendingSecondarySync) {
      _passwordSyncTimer?.cancel();
      _passwordSyncTimer = null;
      return;
    }
    _passwordSyncInProgress = true;
    try {
      final controller = ref.read(secondaryCameraControllerProvider);
      final synced = await ref
          .read(settingsProvider.notifier)
          .syncPendingSecondarySettings(controller);
      if (synced > 0 && mounted) {
        unawaited(_refreshSecondaryReachability(syncPasswordsFirst: false));
      }
    } finally {
      _passwordSyncInProgress = false;
    }
  }

  CameraTileConnectionStatus _primaryConnectionStatus(OpenQiaraState appState) {
    if (appState.connection == ConnectionStatus.unconfigured) {
      return CameraTileConnectionStatus.unconfigured;
    }
    if (appState.connection == ConnectionStatus.reconnecting ||
        (_primaryCameraUnreachable &&
            appState.connection != ConnectionStatus.connected)) {
      return CameraTileConnectionStatus.unreachable;
    }
    return switch (appState.connection) {
      ConnectionStatus.connected => CameraTileConnectionStatus.connected,
      ConnectionStatus.connecting => CameraTileConnectionStatus.connecting,
      ConnectionStatus.paused => CameraTileConnectionStatus.paused,
      ConnectionStatus.reconnecting => CameraTileConnectionStatus.unreachable,
      ConnectionStatus.unconfigured => CameraTileConnectionStatus.unconfigured,
    };
  }

  CameraTileConnectionStatus _secondaryConnectionStatus(String cameraId) {
    final reachable = _secondaryReachable[cameraId];
    if (reachable == true) return CameraTileConnectionStatus.connected;
    if (reachable == false) return CameraTileConnectionStatus.unreachable;
    return CameraTileConnectionStatus.connecting;
  }

  Future<void> _refreshSecondaryReachability({
    bool syncPasswordsFirst = true,
  }) async {
    if (syncPasswordsFirst) {
      await _syncPendingSecondaryPasswords();
    }
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null || settings.secondaryCameras.isEmpty) return;
    final controller = ref.read(secondaryCameraControllerProvider);
    await Future.wait(
      settings.secondaryCameras.map((cam) async {
        final reachable = await controller.checkReachable(cam);
        bool? upsideDown;
        if (reachable) {
          try {
            upsideDown = await controller.fetchUpsideDown(cam);
          } catch (_) {
            // Optionnel : ne rend pas la caméra injoignable si l'endpoint n'est pas dispo
          }
        }
        if (!mounted) return;
        setState(() {
          _secondaryReachable[cam.id] = reachable;
          if (upsideDown != null) {
            _secondaryUpsideDown[cam.id] = upsideDown;
          }
        });
      }),
    );
  }

  Future<void> _fetchSecondaryUpsideDownIfNeeded(String cameraId) async {
    if (_secondaryUpsideDown.containsKey(cameraId)) return;
    final cam = ref
        .read(settingsProvider)
        .valueOrNull
        ?.secondaryCameras
        .where((c) => c.id == cameraId)
        .firstOrNull;
    if (cam == null) return;
    try {
      final upsideDown =
          await ref.read(secondaryCameraControllerProvider).fetchUpsideDown(cam);
      if (!mounted) return;
      setState(() {
        _secondaryUpsideDown[cameraId] = upsideDown;
        _secondaryReachable[cameraId] = true;
      });
    } catch (_) {}
  }

  Future<void> _togglePrimaryUpsideDown(bool nextValue) async {
    if (_upsideDownBusyIds.contains(_primaryCameraKey)) return;
    setState(() => _upsideDownBusyIds.add(_primaryCameraKey));
    try {
      await ref.read(openQiaraProvider.notifier).setCameraUpsideDown(nextValue);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextValue
                ? 'Image de la caméra principale retournée (180°).'
                : 'Orientation normale de la caméra principale rétablie.',
          ),
        ),
      );
    } on DioException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(OpenQiaraClient.formatDioError(e))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _upsideDownBusyIds.remove(_primaryCameraKey));
      }
    }
  }

  Future<void> _toggleSecondaryUpsideDown(
    SecondaryCameraConfig cam,
    bool nextValue,
  ) async {
    if (_upsideDownBusyIds.contains(cam.id)) return;
    setState(() => _upsideDownBusyIds.add(cam.id));
    try {
      final controller = ref.read(secondaryCameraControllerProvider);
      var activeCam = cam;
      final primaryPassword =
          ref.read(settingsProvider).valueOrNull?.adminPassword ?? '';
      if (activeCam.needsPasswordSync(primaryPassword)) {
        final synced = await controller.syncPasswordWithPrimary(
          activeCam,
          primaryPassword,
        );
        if (synced) {
          await ref
              .read(settingsProvider.notifier)
              .updateSecondaryCameraPassword(activeCam.id, primaryPassword);
          activeCam = activeCam.copyWith(adminPassword: primaryPassword);
        }
      }

      final actual = await controller.setUpsideDown(activeCam, nextValue);
      if (!mounted) return;
      setState(() {
        _secondaryUpsideDown[activeCam.id] = actual;
        _secondaryReachable[activeCam.id] = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            actual
                ? 'Image de « ${activeCam.name} » retournée (180°).'
                : 'Orientation normale de « ${activeCam.name} » rétablie.',
          ),
        ),
      );
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() => _secondaryReachable[cam.id] = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(OpenQiaraClient.formatDioError(e))),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _secondaryReachable[cam.id] = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _upsideDownBusyIds.remove(cam.id));
      }
    }
  }

  Future<void> _toggleCameraExpanded(String cameraId) async {
    if (_cameraActionInProgress) return;

    if (_expandedCameraId == cameraId) {
      if (_playingCameraId == cameraId) {
        if (cameraId == _primaryCameraKey) {
          await _stopCamera();
        } else {
          final cam = ref
              .read(settingsProvider)
              .valueOrNull
              ?.secondaryCameras
              .where((c) => c.id == cameraId)
              .firstOrNull;
          if (cam != null) {
            await _stopSecondaryCamera(cam);
          } else {
            await _player.stop();
            _playingCameraId = null;
          }
        }
      }
      if (mounted) {
        setState(() => _expandedCameraId = null);
      }
      return;
    }

    if (_playingCameraId != null && _playingCameraId != cameraId) {
      setState(() => _cameraActionInProgress = true);
      try {
        await _stopOtherCameraIfPlaying(cameraId);
      } finally {
        if (mounted) setState(() => _cameraActionInProgress = false);
      }
    }
    if (!mounted) return;
    setState(() {
      _expandedCameraId = cameraId;
      _activeVideoCameraId = cameraId;
    });
    if (cameraId != _primaryCameraKey) {
      unawaited(_fetchSecondaryUpsideDownIfNeeded(cameraId));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final notifier = ref.read(openQiaraProvider.notifier);
    final keepSseInBackground = Platform.isAndroid &&
        (ref.read(settingsProvider).valueOrNull?.backgroundMonitoring ?? true);

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (_player.state.playing) {
          _wasPlayingBeforeBackground = true;
          _player.pause();
        }
        if (!keepSseInBackground) {
          notifier.pauseForBackground();
        }
        break;

      case AppLifecycleState.resumed:
        if (!keepSseInBackground) {
          notifier.resumeFromBackground();
        } else {
          final conn = ref.read(openQiaraProvider).connection;
          if (conn == ConnectionStatus.paused ||
              conn == ConnectionStatus.reconnecting) {
            notifier.forceReconnect();
          } else if (conn == ConnectionStatus.connected) {
            notifier.refreshSensors();
            notifier.refreshAlarmConfig();
          }
        }
        if (_wasPlayingBeforeBackground) {
          _wasPlayingBeforeBackground = false;
          _player.play();
        }
        unawaited(_syncPendingSecondaryPasswords());
        unawaited(_checkDynamicPublicIpIfAtHome());
        break;

      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _stopOtherCameraIfPlaying(String nextCameraId) async {
    final previousId = _playingCameraId;
    if (previousId == null || previousId == nextCameraId) return;

    _wasPlayingBeforeBackground = false;
    await _player.stop();
    _playingCameraId = null;
    if (_loadingCameraId == previousId) {
      _clearCameraLoading();
    }

    if (previousId == _primaryCameraKey) {
      final appState = ref.read(openQiaraProvider);
      if (appState.camera.shouldCloseShutterOnStop(appState.alarm?.state)) {
        await ref.read(openQiaraProvider.notifier).setShutter(open: false);
      }
      return;
    }

    final settings = ref.read(settingsProvider).valueOrNull;
    final prevCam = settings?.secondaryCameras
        .where((c) => c.id == previousId)
        .firstOrNull;
    if (prevCam != null) {
      try {
        await ref.read(secondaryCameraControllerProvider).closeShutter(prevCam);
        if (mounted) {
          setState(() => _secondaryReachable[previousId] = true);
        }
      } catch (_) {
        if (mounted) {
          setState(() => _secondaryReachable[previousId] = false);
        }
      }
    }
  }

  /// Action Lire (caméra principale) : ouvre le cache, relance HLS et lit le flux.
  Future<void> _playCamera() async {
    if (_cameraActionInProgress) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    final url = ref.read(openQiaraProvider).effectiveStreamUrl;
    if (settings == null || !settings.isConfigured) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Configurez la caméra OpenQiara dans Réglages.'),
          ),
        );
      }
      return;
    }
    if (url == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Adresse du serveur non encore résolue.'),
          ),
        );
      }
      return;
    }

    setState(() {
      _cameraActionInProgress = true;
      _loadingCameraId = _primaryCameraKey;
      _playerOpenRequested = false;
    });

    try {
      await _stopOtherCameraIfPlaying(_primaryCameraKey);
      if (!mounted) return;
      if (_activeVideoCameraId != _primaryCameraKey) {
        setState(() => _activeVideoCameraId = _primaryCameraKey);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      }

      final started =
          await ref.read(openQiaraProvider.notifier).startCameraStream();

      if (!mounted) return;
      if (!started) {
        setState(() {
          _primaryCameraUnreachable = true;
          _clearCameraLoading();
        });
        return;
      }
      setState(() => _primaryCameraUnreachable = false);

      final headers = OpenQiaraClient.buildAuthHeaders(settings.adminPassword);
      await _player.open(
        Media(url, httpHeaders: headers.isEmpty ? null : headers),
      );
      if (mounted) {
        setState(() {
          _playingCameraId = _primaryCameraKey;
          _playerOpenRequested = true;
        });
        _checkIfFirstFrameReady();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _primaryCameraUnreachable = true;
          _clearCameraLoading();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Échec lecteur : $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  /// Action Stop (caméra principale) : arrête le flux HLS et ferme le cache
  /// si l'alarme est désarmée, ou armée nuit avec shutter_follows == "away".
  Future<void> _stopCamera() async {
    if (_cameraActionInProgress) return;
    setState(() => _cameraActionInProgress = true);

    try {
      _wasPlayingBeforeBackground = false;
      if (_activeVideoCameraId == _primaryCameraKey ||
          _playingCameraId == _primaryCameraKey ||
          _loadingCameraId == _primaryCameraKey) {
        await _player.stop();
        if (_playingCameraId == _primaryCameraKey) {
          _playingCameraId = null;
        }
        if (_loadingCameraId == _primaryCameraKey) {
          _clearCameraLoading();
        }
      }

      final appState = ref.read(openQiaraProvider);
      final shouldCloseShutter =
          appState.camera.shouldCloseShutterOnStop(appState.alarm?.state);

      if (shouldCloseShutter) {
        await ref.read(openQiaraProvider.notifier).setShutter(open: false);
      }
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  /// Action Lire (caméra secondaire) : bascule l'unique VideoController sur cette carte,
  /// ouvre le cache objectif, relance HLS et démarre la lecture.
  Future<void> _playSecondaryCamera(SecondaryCameraConfig cam) async {
    if (_cameraActionInProgress) return;
    setState(() {
      _cameraActionInProgress = true;
      _loadingCameraId = cam.id;
      _playerOpenRequested = false;
    });

    try {
      await _stopOtherCameraIfPlaying(cam.id);
      if (!mounted) return;
      if (_activeVideoCameraId != cam.id) {
        setState(() => _activeVideoCameraId = cam.id);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      }

      final controller = ref.read(secondaryCameraControllerProvider);
      var activeCam = cam;
      final currentSettings = ref.read(settingsProvider).valueOrNull;
      final primaryPassword = currentSettings?.adminPassword ?? '';
      final primaryAutoUpdate =
          ref.read(openQiaraProvider).autoUpdateEnabled ??
              currentSettings?.autoUpdate;
      if (activeCam.needsPasswordSync(primaryPassword)) {
        final synced =
            await controller.syncPasswordWithPrimary(activeCam, primaryPassword);
        if (synced) {
          await ref
              .read(settingsProvider.notifier)
              .updateSecondaryCameraPassword(activeCam.id, primaryPassword);
          activeCam = activeCam.copyWith(adminPassword: primaryPassword);
        }
      }
      if (activeCam.needsAutoUpdateSync(primaryAutoUpdate)) {
        final synced = await controller.syncAutoUpdateWithPrimary(
          activeCam,
          primaryAutoUpdate!,
        );
        if (synced) {
          await ref
              .read(settingsProvider.notifier)
              .updateSecondaryCameraAutoUpdate(activeCam.id, primaryAutoUpdate);
          activeCam = activeCam.copyWith(autoUpdate: primaryAutoUpdate);
        }
      }

      final hlsUrl = await controller.startStream(activeCam);
      if (!mounted) return;

      setState(() => _secondaryReachable[activeCam.id] = true);

      final headers = OpenQiaraClient.buildAuthHeaders(activeCam.adminPassword);
      await _player.open(
        Media(hlsUrl, httpHeaders: headers.isEmpty ? null : headers),
      );
      if (mounted) {
        setState(() {
          _playingCameraId = activeCam.id;
          _playerOpenRequested = true;
        });
        _checkIfFirstFrameReady();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _secondaryReachable[cam.id] = false;
          _clearCameraLoading();
        });
      }
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  /// Action Stop (caméra secondaire) : arrête le flux HLS et ferme toujours le cache objectif.
  Future<void> _stopSecondaryCamera(SecondaryCameraConfig cam) async {
    if (_cameraActionInProgress) return;
    setState(() => _cameraActionInProgress = true);

    try {
      _wasPlayingBeforeBackground = false;
      if (_activeVideoCameraId == cam.id ||
          _playingCameraId == cam.id ||
          _loadingCameraId == cam.id) {
        await _player.stop();
        if (_playingCameraId == cam.id) {
          _playingCameraId = null;
        }
        if (_loadingCameraId == cam.id) {
          _clearCameraLoading();
        }
      }

      final controller = ref.read(secondaryCameraControllerProvider);
      var activeCam = cam;
      final currentSettings = ref.read(settingsProvider).valueOrNull;
      final primaryPassword = currentSettings?.adminPassword ?? '';
      final primaryAutoUpdate =
          ref.read(openQiaraProvider).autoUpdateEnabled ??
              currentSettings?.autoUpdate;
      if (activeCam.needsPasswordSync(primaryPassword)) {
        final synced =
            await controller.syncPasswordWithPrimary(activeCam, primaryPassword);
        if (synced) {
          await ref
              .read(settingsProvider.notifier)
              .updateSecondaryCameraPassword(activeCam.id, primaryPassword);
          activeCam = activeCam.copyWith(adminPassword: primaryPassword);
        }
      }
      if (activeCam.needsAutoUpdateSync(primaryAutoUpdate)) {
        final synced = await controller.syncAutoUpdateWithPrimary(
          activeCam,
          primaryAutoUpdate!,
        );
        if (synced) {
          await ref
              .read(settingsProvider.notifier)
              .updateSecondaryCameraAutoUpdate(activeCam.id, primaryAutoUpdate);
          activeCam = activeCam.copyWith(autoUpdate: primaryAutoUpdate);
        }
      }

      await controller.closeShutter(activeCam);
      if (mounted) {
        setState(() => _secondaryReachable[activeCam.id] = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _secondaryReachable[cam.id] = false);
      }
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  Future<void> _deleteSecondaryCamera(SecondaryCameraConfig cam) async {
    if (_activeVideoCameraId == cam.id ||
        _playingCameraId == cam.id ||
        _loadingCameraId == cam.id ||
        _expandedCameraId == cam.id) {
      await _player.stop();
      _playingCameraId = null;
      if (_loadingCameraId == cam.id) {
        _clearCameraLoading();
      }
      if (mounted) {
        setState(() {
          if (_expandedCameraId == cam.id) {
            _expandedCameraId = _primaryCameraKey;
          }
          if (_activeVideoCameraId == cam.id) {
            _activeVideoCameraId = _primaryCameraKey;
          }
        });
      }
    }
    _secondaryReachable.remove(cam.id);
    _secondaryUpsideDown.remove(cam.id);
    _upsideDownBusyIds.remove(cam.id);
    await ref.read(settingsProvider.notifier).removeSecondaryCamera(cam.id);
  }

  void _openFullscreen({String title = 'Caméra principale'}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FullscreenCameraScreen(
          controller: _videoController,
          title: title,
        ),
      ),
    );
  }

  void _openPairing() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SensorPairingScreen()),
    );
  }

  Future<void> _addCamera() async {
    final current =
        ref.read(settingsProvider).valueOrNull ?? const AppSettings.empty();

    if (!current.isConfigured) {
      final result = await showCameraAssociationDialog(
        context,
        adminPassword: current.adminPassword,
        initialLocalIp: current.knownLocalCameraIp,
        isSecondary: false,
        externalPort: IpResolverClient.openQiaraPort,
        primaryServerId: current.serverId,
        primaryLocalIp: current.knownLocalCameraIp,
        secondaryServerIds: current.associatedServerIds(includePrimary: false),
        secondaryLocalIps: current.associatedLocalIps(includePrimary: false),
      );
      if (result == null || !mounted) return;
      await ref.read(settingsProvider.notifier).updateSettings(
            current.copyWith(
              serverId: result.serverId,
              adminPassword: result.adminPassword,
              connectionMode: result.connectionMode,
              directBaseUrl: result.directBaseUrl,
              localCameraIp: result.localCameraIp,
            ),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Caméra principale associée.'),
        ),
      );
      return;
    }

    final nextPort = current.nextAvailableSecondaryExternalPort();
    final activeAutoUpdate =
        ref.read(openQiaraProvider).autoUpdateEnabled ?? current.autoUpdate;
    final result = await showCameraAssociationDialog(
      context,
      adminPassword: current.adminPassword,
      isSecondary: true,
      externalPort: nextPort,
      primaryAutoUpdate: activeAutoUpdate,
      primaryServerId: current.serverId,
      primaryLocalIp: current.knownLocalCameraIp,
      secondaryServerIds: current.associatedServerIds(includePrimary: false),
      secondaryLocalIps: current.associatedLocalIps(includePrimary: false),
    );
    if (result == null || !mounted) return;

    final secondary = SecondaryCameraConfig(
      id: result.serverId,
      name: current.nextSecondaryCameraDefaultName(),
      serverId: result.serverId,
      adminPassword: result.adminPassword,
      connectionMode: result.connectionMode,
      directBaseUrl: result.directBaseUrl,
      localCameraIp: result.localCameraIp,
      externalPort: result.externalPort,
      autoUpdate: result.autoUpdate,
    );
    await ref.read(settingsProvider.notifier).addSecondaryCamera(secondary);
    unawaited(_refreshSecondaryReachability());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Caméra « ${secondary.name} » ajoutée.'),
      ),
    );
  }

  Widget _buildHomeTab(OpenQiaraState appState, OpenQiaraNotifier notifier) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return RefreshIndicator(
      onRefresh: () => Future.wait([
        notifier.refreshSensors(),
        notifier.refreshAlarmConfig(),
      ]),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (appState.connection == ConnectionStatus.unconfigured &&
              appState.lastMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                appState.lastMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          AlarmCard(
            alarm: appState.alarm,
            commandInProgress: appState.commandInProgress,
            onCommand: notifier.sendAlarmCommand,
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text(
                'Mes capteurs',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF191C26)
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF282D3D)
                        : scheme.outlineVariant,
                  ),
                ),
                child: Text(
                  '${appState.sensors.length + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _openPairing,
                icon: const Icon(Icons.add, size: 18),
                label: const Text(
                  'Ajouter',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CameraSensorCard(
              camera: appState.camera,
              onToggleNightAllowed:
                  appState.connection == ConnectionStatus.unconfigured
                      ? null
                      : notifier.setCameraNightAllowed,
              onToggleManualShutter:
                  appState.connection == ConnectionStatus.unconfigured
                      ? null
                      : notifier.setCameraManualShutter,
              onOpenShutter:
                  appState.connection == ConnectionStatus.unconfigured
                      ? null
                      : () async {
                          final ok = await notifier.setShutter(open: true);
                          if (!ok) {
                            throw StateError(
                              ref.read(openQiaraProvider).lastMessage ??
                                  'Échec d\'ouverture du cache objectif.',
                            );
                          }
                        },
              onCloseShutter:
                  appState.connection == ConnectionStatus.unconfigured
                      ? null
                      : () async {
                          final ok = await notifier.setShutter(open: false);
                          if (!ok) {
                            throw StateError(
                              ref.read(openQiaraProvider).lastMessage ??
                                  'Échec de fermeture du cache objectif.',
                            );
                          }
                        },
            ),
          ),
          ...appState.sensors.map(
            (s) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SensorCard(
                sensor: s,
                onToggleNightAllowed: (value) =>
                    notifier.updateSensor(s.id, nightAllowed: value),
                onToggleInstant: (value) =>
                    notifier.updateSensor(s.id, instant: value),
                onRename: (newLabel) =>
                    notifier.updateSensor(s.id, label: newLabel),
                onDelete: () => notifier.deleteSensor(s.id),
                onTestSiren: s.type.toUpperCase() == 'SRN'
                    ? notifier.testSiren
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlarmTab(OpenQiaraState appState, OpenQiaraNotifier notifier) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        AlarmCard(
          alarm: appState.alarm,
          commandInProgress: appState.commandInProgress,
          onCommand: notifier.sendAlarmCommand,
        ),
        const SizedBox(height: 16),
        const KeypadCodesCard(),
      ],
    );
  }

  Widget _buildCameraTab(
    OpenQiaraState appState,
    OpenQiaraNotifier notifier,
    AppSettings settings,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final keepsShutterOpenOnStop = appState.alarm != null &&
        !appState.camera.shouldCloseShutterOnStop(appState.alarm?.state);
    final totalCameras = 1 + settings.secondaryCameras.length;

    return RefreshIndicator(
      onRefresh: () => Future.wait([
        _refreshSecondaryReachability(),
        notifier.refreshStatus(),
        notifier.refreshCameraConfig(),
      ]),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Text(
                'Mes caméras',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF191C26)
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF282D3D)
                        : scheme.outlineVariant,
                  ),
                ),
                child: Text(
                  '$totalCameras',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _addCamera,
                icon: const Icon(Icons.add, size: 18),
                label: const Text(
                  'Ajouter',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CameraTileCard(
            cameraKey: _primaryCameraKey,
            name: 'Caméra principale',
            connectionStatus: _primaryConnectionStatus(appState),
            expanded: _expandedCameraId == _primaryCameraKey,
            onToggleExpand: () =>
                unawaited(_toggleCameraExpanded(_primaryCameraKey)),
            activeVideoController:
                _activeVideoCameraId == _primaryCameraKey
                    ? _videoController
                    : null,
            isPlaying: _playingCameraId == _primaryCameraKey,
            isLoadingStream: _loadingCameraId == _primaryCameraKey,
            actionInProgress: _cameraActionInProgress,
            upsideDown: appState.cameraUpsideDown ?? false,
            upsideDownBusy: _upsideDownBusyIds.contains(_primaryCameraKey),
            onToggleUpsideDown:
                appState.connection == ConnectionStatus.unconfigured
                    ? null
                    : _togglePrimaryUpsideDown,
            onPlay: _playCamera,
            onStop: _stopCamera,
            onFullscreen: () => _openFullscreen(title: 'Caméra principale'),
            footerHint: keepsShutterOpenOnStop
                ? 'Le cache objectif restera ouvert lors de l\'arrêt du flux.'
                : null,
          ),
          ...settings.secondaryCameras.map(
            (cam) => Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SecondaryCameraCard(
                key: ValueKey(cam.id),
                camera: cam,
                connectionStatus: _secondaryConnectionStatus(cam.id),
                expanded: _expandedCameraId == cam.id,
                onToggleExpand: () => unawaited(_toggleCameraExpanded(cam.id)),
                activeVideoController:
                    _activeVideoCameraId == cam.id ? _videoController : null,
                isPlaying: _playingCameraId == cam.id,
                isLoadingStream: _loadingCameraId == cam.id,
                actionInProgress: _cameraActionInProgress,
                upsideDown: _secondaryUpsideDown[cam.id] ?? false,
                upsideDownBusy: _upsideDownBusyIds.contains(cam.id),
                onToggleUpsideDown: (value) =>
                    _toggleSecondaryUpsideDown(cam, value),
                onPlay: () => _playSecondaryCamera(cam),
                onStop: () => _stopSecondaryCamera(cam),
                onFullscreen: () => _openFullscreen(title: cam.name),
                onRename: (newName) => ref
                    .read(settingsProvider.notifier)
                    .renameSecondaryCamera(cam.id, newName),
                onDelete: () => _deleteSecondaryCamera(cam),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final loaded = next.valueOrNull;
      if (loaded != null) {
        _maybeLaunchAssociationOnStartup(loaded);
        _updatePasswordSyncSchedule(loaded);
        _updateDynamicPublicIpSchedule(loaded);
      }
    });

    final appState = ref.watch(openQiaraProvider);
    final notifier = ref.read(openQiaraProvider.notifier);
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings.empty();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'OpenQiara',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            height: 1,
            color: isDark
                ? const Color(0xFF222634)
                : theme.colorScheme.outlineVariant,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Reconnecter la caméra principale',
            icon: Icon(
              appState.connection == ConnectionStatus.connected
                  ? Icons.wifi
                  : Icons.wifi_off,
              color: appState.connection == ConnectionStatus.connected
                  ? Colors.green
                  : Colors.orange,
            ),
            onPressed: notifier.forceReconnect,
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedTab,
        children: [
          _buildHomeTab(appState, notifier),
          _buildAlarmTab(appState, notifier),
          _buildCameraTab(appState, notifier, settings),
          const SettingsForm(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: isDark
                  ? const Color(0xFF222634)
                  : theme.colorScheme.outlineVariant,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _selectedTab,
          onDestinationSelected: (idx) {
            setState(() => _selectedTab = idx);
            if (idx == 2) {
              unawaited(_refreshSecondaryReachability());
              unawaited(notifier.refreshCameraConfig());
            }
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Accueil',
            ),
            NavigationDestination(
              icon: Icon(Icons.verified_user_outlined),
              selectedIcon: Icon(Icons.verified_user),
              label: 'Alarme',
            ),
            NavigationDestination(
              icon: Icon(Icons.videocam_outlined),
              selectedIcon: Icon(Icons.videocam),
              label: 'Caméras',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune),
              selectedIcon: Icon(Icons.tune),
              label: 'Réglages',
            ),
          ],
        ),
      ),
    );
  }
}
