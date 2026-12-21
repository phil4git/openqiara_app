import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/app_settings.dart';
import '../providers/app_providers.dart';
import '../services/openqiara_client.dart';
import 'fullscreen_camera_screen.dart';
import 'sensor_pairing_screen.dart';
import 'settings_screen.dart';
import 'widgets/alarm_card.dart';
import 'widgets/camera_sensor_card.dart';
import 'widgets/keypad_codes_card.dart';
import 'widgets/sensor_card.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _videoController;
  int _selectedTab = 0;
  String _videoStatus = 'Arrêté';
  bool _wasPlayingBeforeBackground = false;
  bool _cameraActionInProgress = false;
  bool _startupAssociationChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = Player();
    _videoController = VideoController(_player);
    _player.stream.error.listen((err) {
      if (mounted) setState(() => _videoStatus = 'Erreur flux : $err');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final loaded = ref.read(settingsProvider).valueOrNull;
      if (loaded != null) {
        _maybeLaunchAssociationOnStartup(loaded);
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
    WidgetsBinding.instance.removeObserver(this);
    _player.dispose();
    super.dispose();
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
          if (mounted) setState(() => _videoStatus = 'En pause (arrière-plan)');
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
          if (mounted) setState(() => _videoStatus = 'Lecture en cours');
        }
        break;

      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Action Lire : ouvre d'abord le cache objectif et relance HLS, puis démarre le flux.
  Future<void> _playCamera() async {
    if (_cameraActionInProgress) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    final url = ref.read(openQiaraProvider).effectiveStreamUrl;
    if (settings == null || !settings.isConfigured) {
      if (mounted) {
        setState(() => _videoStatus = 'Configurez l\'ID serveur dans Réglages.');
      }
      return;
    }
    if (url == null) {
      if (mounted) {
        setState(() => _videoStatus = 'Adresse du serveur non encore résolue.');
      }
      return;
    }

    setState(() {
      _cameraActionInProgress = true;
      _videoStatus = 'Ouverture du cache et démarrage HLS...';
    });

    try {
      await ref.read(openQiaraProvider.notifier).startCameraStream();

      if (!mounted) return;
      setState(() => _videoStatus = 'Connexion au flux HLS...');

      final headers = OpenQiaraClient.buildAuthHeaders(settings.adminPassword);
      await _player.open(
        Media(url, httpHeaders: headers.isEmpty ? null : headers),
      );
      if (mounted) setState(() => _videoStatus = 'Lecture en cours');
    } catch (e) {
      if (mounted) setState(() => _videoStatus = 'Échec lecteur : $e');
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  /// Action Stop : arrête le flux HLS et ferme le cache objectif
  /// si l'alarme est désarmée, ou armée nuit avec shutter_follows == "away".
  Future<void> _stopCamera() async {
    if (_cameraActionInProgress) return;
    setState(() => _cameraActionInProgress = true);

    try {
      _wasPlayingBeforeBackground = false;
      await _player.stop();

      final appState = ref.read(openQiaraProvider);
      final shouldCloseShutter =
          appState.camera.shouldCloseShutterOnStop(appState.alarm?.state);

      if (shouldCloseShutter) {
        if (mounted) setState(() => _videoStatus = 'Fermeture du cache...');
        final ok = await ref
            .read(openQiaraProvider.notifier)
            .setShutter(open: false);
        if (mounted) {
          setState(
            () => _videoStatus = ok
                ? 'Arrêté (cache fermé)'
                : 'Arrêté (échec fermeture cache)',
          );
        }
      } else {
        if (mounted) {
          setState(() => _videoStatus = 'Arrêté (cache maintenu ouvert)');
        }
      }
    } finally {
      if (mounted) setState(() => _cameraActionInProgress = false);
    }
  }

  void _openFullscreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FullscreenCameraScreen(controller: _videoController),
      ),
    );
  }

  void _openPairing() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SensorPairingScreen()),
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

  Widget _buildCameraTab(OpenQiaraState appState) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final keepsShutterOpenOnStop = appState.alarm != null &&
        !appState.camera.shouldCloseShutterOnStop(appState.alarm?.state);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Caméra',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        _videoStatus,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(
                          color: Colors.black,
                          child: Video(
                            controller: _videoController,
                            controls: NoVideoControls,
                          ),
                        ),
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: IconButton.filledTonal(
                            tooltip: 'Plein écran',
                            icon: const Icon(Icons.fullscreen),
                            onPressed: _openFullscreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            _cameraActionInProgress ? null : _playCamera,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text(
                          'Lire',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            _cameraActionInProgress ? null : _stopCamera,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          backgroundColor:
                              isDark ? const Color(0xFF151822) : null,
                          foregroundColor: scheme.onSurface,
                          side: BorderSide(
                            color: isDark
                                ? const Color(0xFF2B3143)
                                : scheme.outlineVariant,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text(
                          'Stop',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
                if (keepsShutterOpenOnStop) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Le cache objectif restera ouvert lors de l\'arrêt du flux.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final loaded = next.valueOrNull;
      if (loaded != null) {
        _maybeLaunchAssociationOnStartup(loaded);
      }
    });

    final appState = ref.watch(openQiaraProvider);
    final notifier = ref.read(openQiaraProvider.notifier);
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
            tooltip: 'Reconnecter SSE',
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
          _buildCameraTab(appState),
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
          onDestinationSelected: (idx) => setState(() => _selectedTab = idx),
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
              label: 'Caméra',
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
