import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models/openqiara_models.dart';

class AlarmNotificationPayload {
  final String title;
  final String body;
  final bool isUrgent;

  const AlarmNotificationPayload({
    required this.title,
    required this.body,
    required this.isUrgent,
  });
}

/// Construit la notification à émettre lors d'un changement d'état d'alarme.
///
/// Règles :
/// - Ne notifie jamais sur l'état initial (`previous == null`) ni si l'état est inchangé.
/// - Notifie en priorité urgente sur `triggered` avec le nom du capteur déclencheur.
/// - Notifie sur les changements de mode : `disarmed`, `armed_night`, `armed_away`.
/// - Ignore les états transitoires (`arming`, `pending`, `unknown`).
AlarmNotificationPayload? buildAlarmNotification({
  required AlarmStatus? previous,
  required AlarmStatus next,
  required List<Sensor> sensors,
}) {
  if (previous == null) return null;
  if (previous.state == next.state) return null;

  switch (next.state) {
    case AlarmStateValue.triggered:
      final source = _resolveTriggeredBy(next.triggeredBy, sensors);
      return AlarmNotificationPayload(
        title: 'Alarme déclenchée !',
        body: source != null
            ? 'Déclenchée par : $source'
            : 'Intrusion détectée par votre centrale OpenQiara.',
        isUrgent: true,
      );
    case AlarmStateValue.disarmed:
      return const AlarmNotificationPayload(
        title: 'Alarme désarmée',
        body: 'L\'alarme est maintenant désarmée.',
        isUrgent: false,
      );
    case AlarmStateValue.armedNight:
      return const AlarmNotificationPayload(
        title: 'Alarme armée · nuit',
        body: 'L\'alarme est passée en mode nuit.',
        isUrgent: false,
      );
    case AlarmStateValue.armedAway:
      return const AlarmNotificationPayload(
        title: 'Alarme armée · total',
        body: 'L\'alarme est passée en mode total.',
        isUrgent: false,
      );
    case AlarmStateValue.arming:
    case AlarmStateValue.pending:
    case AlarmStateValue.unknown:
      return null;
  }
}

String? _resolveTriggeredBy(String? triggeredBy, List<Sensor> sensors) {
  final raw = triggeredBy?.trim();
  if (raw == null || raw.isEmpty) return null;

  for (final sensor in sensors) {
    if (sensor.id?.toString() == raw) {
      return sensor.label;
    }
  }

  final numericId = int.tryParse(raw);
  if (numericId != null) {
    return 'Capteur $numericId';
  }
  return raw;
}

class NotificationService {
  static final NotificationService instance = NotificationService();

  static const _monitorChannel = MethodChannel('openqiara/monitor_service');

  static const _legacyAlarmAlertChannelId = 'openqiara_alarm_alert';
  static const alarmAlertChannelId = 'openqiara_alarm_alert_v2';
  static const _alarmAlertChannelName = 'Alertes alarme';
  static const _alarmAlertChannelDesc =
      'Notifications urgentes lors du déclenchement de l\'alarme OpenQiara';
  static const androidAlarmSoundResource = 'alarm_trigger';
  static const int androidFlagInsistent = 4; // Notification.FLAG_INSISTENT
  static const iosAlarmSoundFile = 'alarm_trigger.wav';
  static const linuxAlarmSoundAsset = 'assets/sounds/alarm_trigger.mp3';

  static const alarmModeChannelId = 'openqiara_alarm_mode';
  static const _alarmModeChannelName = 'Changements de mode alarme';
  static const _alarmModeChannelDesc =
      'Notifications lors de l\'armement ou du désarmement de l\'alarme';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool _permissionsRequested = false;
  int _nextNotificationId = 2000;

  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_openqiara'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        linux: LinuxInitializationSettings(defaultActionName: 'Ouvrir'),
      );
      await _plugin.initialize(settings: settings);
      if (Platform.isAndroid) {
        final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        // Supprime l'ancien canal (son par défaut) et crée le canal v2 avec son d'alarme dédié
        await androidPlugin
            ?.deleteNotificationChannel(channelId: _legacyAlarmAlertChannelId);
        await androidPlugin?.createNotificationChannel(
          const AndroidNotificationChannel(
            alarmAlertChannelId,
            _alarmAlertChannelName,
            description: _alarmAlertChannelDesc,
            importance: Importance.max,
            playSound: true,
            sound: RawResourceAndroidNotificationSound(
              androidAlarmSoundResource,
            ),
            audioAttributesUsage: AudioAttributesUsage.alarm,
            enableVibration: true,
          ),
        );
      }
      _initialized = true;
    } catch (_) {
      // Ignore en environnement de test ou plateforme sans backend notification
    }
  }

  Future<void> requestPermissions() async {
    if (_permissionsRequested || kIsWeb) return;
    _permissionsRequested = true;
    await initialize();
    if (!_initialized) return;

    try {
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (Platform.isIOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
    } catch (_) {
      // Ne bloque pas le fonctionnement de l'application
    }
  }

  /// Construit les paramètres de notification (canal dédié + son personnalisé
  /// d'alarme en cas de déclenchement `isUrgent == true`).
  @visibleForTesting
  static NotificationDetails buildNotificationDetails(
    AlarmNotificationPayload payload,
  ) {
    final androidDetails = payload.isUrgent
        ? AndroidNotificationDetails(
            alarmAlertChannelId,
            _alarmAlertChannelName,
            channelDescription: _alarmAlertChannelDesc,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.alarm,
            playSound: true,
            sound: const RawResourceAndroidNotificationSound(
              androidAlarmSoundResource,
            ),
            audioAttributesUsage: AudioAttributesUsage.alarm,
            enableVibration: true,
            autoCancel: true,
            additionalFlags: Int32List.fromList(<int>[androidFlagInsistent]),
          )
        : const AndroidNotificationDetails(
            alarmModeChannelId,
            _alarmModeChannelName,
            channelDescription: _alarmModeChannelDesc,
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
      sound: payload.isUrgent ? iosAlarmSoundFile : null,
      interruptionLevel: payload.isUrgent
          ? InterruptionLevel.timeSensitive
          : InterruptionLevel.active,
    );

    final linuxDetails = payload.isUrgent
        ? LinuxNotificationDetails(
            urgency: LinuxNotificationUrgency.critical,
            sound: AssetsLinuxSound(linuxAlarmSoundAsset),
          )
        : const LinuxNotificationDetails(
            urgency: LinuxNotificationUrgency.normal,
          );

    return NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      linux: linuxDetails,
    );
  }

  Future<void> showAlarmNotification(AlarmNotificationPayload payload) async {
    if (kIsWeb) return;
    await initialize();
    if (!_initialized) return;

    final details = buildNotificationDetails(payload);

    try {
      await _plugin.show(
        id: _nextNotificationId++,
        title: payload.title,
        body: payload.body,
        notificationDetails: details,
      );
    } catch (_) {
      // Ignore silencieusement si le démon de notifications est indisponible
    }
  }

  Future<void> startOrUpdateMonitorService({
    String title = 'OpenQiara',
    required String text,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _monitorChannel.invokeMethod('start', {
        'title': title,
        'text': text,
      });
    } catch (_) {
      // Ignore si hors contexte Activity Android (ex. tests)
    }
  }

  Future<void> stopMonitorService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _monitorChannel.invokeMethod('stop');
    } catch (_) {}
  }
}
