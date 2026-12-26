import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:openqiara_app/models/app_settings.dart';
import 'package:openqiara_app/models/openqiara_models.dart';
import 'package:openqiara_app/providers/app_providers.dart';
import 'package:openqiara_app/services/ip_resolver_client.dart';
import 'package:openqiara_app/services/notification_service.dart';
import 'package:openqiara_app/services/openqiara_client.dart';
import 'package:openqiara_app/services/settings_storage.dart';
import 'package:openqiara_app/ui/dashboard_screen.dart';
import 'package:openqiara_app/ui/settings_screen.dart';
import 'package:openqiara_app/ui/widgets/alarm_card.dart';
import 'package:openqiara_app/ui/widgets/camera_sensor_card.dart';
import 'package:openqiara_app/ui/widgets/camera_startup_countdown.dart';
import 'package:openqiara_app/ui/widgets/camera_tile_card.dart';
import 'package:openqiara_app/ui/widgets/secondary_camera_card.dart';
import 'package:openqiara_app/ui/widgets/sensor_card.dart';

class _FakeSettingsStorage extends SettingsStorage {
  AppSettings _stored = const AppSettings.empty();

  @override
  Future<AppSettings> load() async => _stored;

  @override
  Future<void> save(AppSettings settings) async {
    _stored = settings;
  }

  @override
  Future<void> clear() async {
    _stored = const AppSettings.empty();
  }
}

class _FakeOpenQiaraNotifier extends OpenQiaraNotifier {
  final AlarmStatus? initialAlarm;
  final SirenConfigState initialSirenConfig;
  final ServerStatus? initialStatus;
  final bool initialWebUiEnabled;
  final bool initialHomeKitEnabled;
  final bool initialCameraUpsideDown;
  bool? lastAutoUpdate;
  bool? lastWebUiEnabled;
  bool? lastHomeKitEnabled;
  bool? lastCameraUpsideDown;
  String? lastNewPassword;
  bool rebooted = false;
  ({int arming, int pending, int wail})? lastSirenTimings;
  bool? lastDelayBeeps;
  bool? lastSirenDisabled;
  bool sirenTested = false;

  _FakeOpenQiaraNotifier({
    this.initialAlarm = const AlarmStatus(state: AlarmStateValue.disarmed),
    this.initialSirenConfig = const SirenConfigState(
      armingDelaySeconds: 30,
      pendingDelaySeconds: 20,
      wailDurationSeconds: 180,
      sirenSounds: 'all',
    ),
    this.initialStatus = const ServerStatus(
      uptime: 3600,
      mqttConnected: true,
      sensorCount: 2,
      version: 'v1.4.2',
    ),
    this.initialWebUiEnabled = true,
    this.initialHomeKitEnabled = false,
    this.initialCameraUpsideDown = false,
  });

  @override
  OpenQiaraState build() {
    return OpenQiaraState(
      connection: ConnectionStatus.connected,
      status: initialStatus,
      alarm: initialAlarm,
      sirenConfig: initialSirenConfig,
      autoUpdateEnabled: false,
      webUiEnabled: initialWebUiEnabled,
      homeKitEnabled: initialHomeKitEnabled,
      cameraUpsideDown: initialCameraUpsideDown,
    );
  }

  @override
  Future<int> setAutoUpdate(bool enabled) async {
    lastAutoUpdate = enabled;
    state = state.copyWith(autoUpdateEnabled: enabled);
    return 0;
  }

  @override
  Future<bool> setWebUiEnabled(bool enabled) async {
    lastWebUiEnabled = enabled;
    state = state.copyWith(webUiEnabled: enabled);
    return true;
  }

  @override
  Future<void> setHomeKitEnabled(bool enabled) async {
    lastHomeKitEnabled = enabled;
    state = state.copyWith(homeKitEnabled: enabled);
  }

  @override
  Future<void> setCameraUpsideDown(bool upsideDown) async {
    lastCameraUpsideDown = upsideDown;
    state = state.copyWith(cameraUpsideDown: upsideDown);
  }

  @override
  Future<int> changeAdminPassword(String newPassword) async {
    lastNewPassword = newPassword;
    return 0;
  }

  @override
  Future<void> rebootCamera() async {
    rebooted = true;
  }

  @override
  Future<void> updateSirenTimings({
    required int armingDelaySeconds,
    required int pendingDelaySeconds,
    required int wailDurationSeconds,
  }) async {
    lastSirenTimings = (
      arming: armingDelaySeconds,
      pending: pendingDelaySeconds,
      wail: wailDurationSeconds,
    );
    state = state.copyWith(
      sirenConfig: state.sirenConfig.copyWith(
        armingDelaySeconds: armingDelaySeconds,
        pendingDelaySeconds: pendingDelaySeconds,
        wailDurationSeconds: wailDurationSeconds,
      ),
    );
  }

  @override
  Future<void> setSirenDelayBeeps(bool enabled) async {
    lastDelayBeeps = enabled;
    state = state.copyWith(
      sirenConfig: state.sirenConfig.copyWith(
        sirenSounds: enabled ? 'all' : 'alarm_only',
        rememberedDelayBeeps: enabled,
      ),
    );
  }

  @override
  Future<void> setSirenDisabled(bool disabled) async {
    lastSirenDisabled = disabled;
    state = state.copyWith(
      sirenConfig: state.sirenConfig.copyWith(
        sirenSounds: disabled
            ? 'none'
            : (state.sirenConfig.delayBeeps ? 'all' : 'alarm_only'),
      ),
    );
  }

  @override
  Future<void> testSiren() async {
    sirenTested = true;
  }
}

class _FakeIpResolverClient extends IpResolverClient {
  String publicIp = '203.0.113.42';
  int publicIpFetchCount = 0;
  Object? publicIpError;

  @override
  Future<String> fetchPublicIpv4({
    List<String> endpoints = IpResolverClient.publicIpEndpoints,
  }) async {
    publicIpFetchCount++;
    if (publicIpError != null) {
      throw publicIpError!;
    }
    return publicIp;
  }
}

void main() {
  group('AppSettings et IpResolverClient', () {
    test('valide et normalise l\'ID serveur 32 hex (8x4) et construit l\'URL HTTP:8353 + HLS 720p', () {
      const lowerId = '0123-4567-89ab-cdef-0123-4567-89ab-cdef';
      const upperId = '0123-4567-89AB-CDEF-0123-4567-89AB-CDEF';
      const compactId = '0123456789abcdef0123456789abcdef';

      expect(IpResolverClient.isValidServerId(lowerId), isTrue);
      expect(IpResolverClient.isValidServerId(upperId), isTrue);
      expect(IpResolverClient.isValidServerId(compactId), isTrue);
      expect(IpResolverClient.isValidServerId('A1B2-C3D4-E5F6'), isFalse);
      expect(IpResolverClient.isValidServerId('invalid'), isFalse);

      const settings = AppSettings(
        serverId: upperId,
        adminPassword: '',
        directBaseUrl: 'http://198.51.100.25:8353',
      );
      expect(settings.isConfigured, isTrue);
      expect(settings.normalizedServerId, lowerId);
      expect(IpResolverClient.normalizeServerId(compactId), lowerId);

      expect(
        IpResolverClient.publicIpEndpoints,
        const [
          'https://checkip.amazonaws.com',
          'https://ipv4.icanhazip.com',
          'https://api.ipify.org',
        ],
      );

      final ipv4Base = IpResolverClient.buildOpenQiaraBaseUrl('198.51.100.25');
      expect(ipv4Base, 'http://198.51.100.25:8353');
      expect(
        IpResolverClient.buildOpenQiaraBaseUrl('2001:db8::1'),
        'http://[2001:db8::1]:8353',
      );

      final appState = OpenQiaraState(resolvedBaseUrl: ipv4Base);
      expect(
        appState.effectiveStreamUrl,
        'http://198.51.100.25:8353/stream/720p/HLS_TEST.m3u8',
      );
    });

    test('décode chaque caractère/octet du QR code en hexadécimal (ex. \\ÿ -> 5cff)', () {
      expect(IpResolverClient.encodeCharsToHex(r'\ÿ'), '5cff');

      // 16 octets binaires bruts (prioritaire sur rawValue potentiellement altéré en UTF-8)
      final rawBytes = Uint8List.fromList([
        0x5C, 0xFF, 0x01, 0x23,
        0x45, 0x67, 0x89, 0xAB,
        0xCD, 0xEF, 0x00, 0x11,
        0x22, 0x33, 0x44, 0x55,
      ]);
      expect(
        IpResolverClient.decodeServerIdFromQr(
          rawBytes: rawBytes,
          rawValue: 'corrupted\uFFFDvalue',
        ),
        '5cff-0123-4567-89ab-cdef-0011-2233-4455',
      );

      // 16 caractères ISO-8859-1 dans rawValue (ex. encodage texte UTF-8 d'une chaîne Latin-1)
      final latin1Sixteen = String.fromCharCodes(rawBytes);
      expect(latin1Sixteen.startsWith(r'\ÿ'), isTrue);
      expect(
        IpResolverClient.decodeServerIdFromQr(rawValue: latin1Sixteen),
        '5cff-0123-4567-89ab-cdef-0011-2233-4455',
      );

      // QR code contenant déjà l'identifiant hexadécimal
      expect(
        IpResolverClient.decodeServerIdFromQr(
          rawValue: '0123-4567-89AB-CDEF-0123-4567-89AB-CDEF',
        ),
        '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
      );

      // Exemple réel caméra Qiara (32 octets : 16 octets d'ID + 16 octets complémentaires)
      const cameraEscapedQr =
          r'<U+98><U+9F>üa<BS>2å<ENQ><U+82>Cí<FS>Y\Ñ<U+8C><LF>YXä´¦|<EOT>t<U+85><U+97><U+80>Ã©<U+81>6';
      final cameraRawBytes = Uint8List.fromList(
        IpResolverClient.decodeTextToBytes(cameraEscapedQr)!,
      );
      expect(cameraRawBytes.length, 32);
      expect(
        IpResolverClient.decodeServerIdFromQr(rawBytes: cameraRawBytes),
        '989f-fc61-0832-e505-8243-ed1c-595c-d18c',
      );
      expect(
        IpResolverClient.decodeServerIdFromQr(rawValue: cameraEscapedQr),
        '989f-fc61-0832-e505-8243-ed1c-595c-d18c',
      );

      // Longueur invalide
      expect(
        IpResolverClient.decodeServerIdFromQr(rawValue: 'trop-court'),
        isNull,
      );
    });
  });

  group('OpenQiara models', () {
    test('Sensor.mergeJson fusionne un patch SSE partiel sans perdre les champs', () {
      final initial = Sensor.fromJson({
        'id': 3,
        'type': 'DWS',
        'label': 'Porte entrée',
        'night_allowed': false,
        'instant': true,
        'battery': 98,
        'reachable': true,
        'open': false,
      });

      final updated = initial.mergeJson({'open': true, 'battery': 95});

      expect(updated.id, 3);
      expect(updated.type, 'DWS');
      expect(updated.label, 'Porte entrée');
      expect(updated.instant, isTrue);
      expect(updated.open, isTrue);
      expect(updated.stateLabel, 'Ouvert');
      expect(updated.battery, 95);
      expect(updated.batteryLabel, '95%');
      expect(updated.isAlertState, isTrue);
    });

    test('Sensor.stateLabel et batteryLabel couvrent DWS, PIR, SRN et KPD', () {
      final dwsUnknown = Sensor.fromJson({
        'id': 1,
        'type': 'DWS',
        'battery': 0,
        'reachable': true,
      });
      expect(dwsUnknown.stateLabel, 'Inconnu');
      expect(dwsUnknown.hasKnownBattery, isFalse);
      expect(dwsUnknown.batteryLabel, '—');

      final pirMotion = Sensor.fromJson({
        'id': 2,
        'type': 'PIR',
        'battery': 100,
        'motion': true,
        'reachable': true,
      });
      expect(pirMotion.stateLabel, 'Mouvement détecté');
      expect(pirMotion.isAlertState, isTrue);
      expect(pirMotion.batteryLabel, '100%');

      final pirCalm = pirMotion.mergeJson({'motion': false});
      expect(pirCalm.stateLabel, 'Au repos');
      expect(pirCalm.isAlertState, isFalse);

      final sirenLow = Sensor.fromJson({
        'id': 4,
        'type': 'SRN',
        'battery': 15,
        'battery_low': true,
        'siren_state': 'off',
        'reachable': true,
      });
      expect(sirenLow.stateLabel, 'En ligne');
      expect(sirenLow.typeLabel, 'Sirène');
      expect(sirenLow.isBatteryLow, isTrue);
      expect(sirenLow.batteryLabel, '15%');

      final kpd = Sensor.fromJson({
        'id': 5,
        'type': 'KPD',
        'battery': 100,
        'kpd_state': 'armed_night',
        'reachable': false,
      });
      expect(kpd.stateLabel, 'Armée · nuit');
      expect(kpd.typeLabel, 'Clavier');
      expect(kpd.reachable, isFalse);
    });

    test('KpdCode.toJson omet le libellé lorsqu\'il est vide', () {
      const codeWithoutLabel = KpdCode(password: '1234', label: '   ');
      const codeWithLabel = KpdCode(password: '5678', label: 'Famille');

      expect(codeWithoutLabel.toJson(), {'password': '1234'});
      expect(codeWithLabel.toJson(), {'password': '5678', 'label': 'Famille'});
    });
  });

  test('IpResolverClient valide IP/domaine et construit les URLs locale (80) et extérieure (8353)', () {
    expect(IpResolverClient.isValidIpAddress('203.0.113.42'), isTrue);
    expect(IpResolverClient.isValidIpAddress('2001:db8::1'), isTrue);
    expect(IpResolverClient.isValidIpAddress('maison.exemple.fr'), isFalse);

    expect(IpResolverClient.isValidDomainName('maison.exemple.fr'), isTrue);
    expect(IpResolverClient.isValidDomainName('203.0.113.42'), isFalse);
    expect(IpResolverClient.isValidDomainName('invalide'), isFalse);

    expect(
      IpResolverClient.buildLocalCameraBaseUrl('192.168.1.62'),
      'http://192.168.1.62',
    );
    expect(
      IpResolverClient.buildExternalCameraBaseUrl('203.0.113.42'),
      'http://203.0.113.42:8353',
    );
    expect(
      IpResolverClient.buildExternalCameraBaseUrl('maison.exemple.fr'),
      'http://maison.exemple.fr:8353',
    );
    expect(
      IpResolverClient.buildExternalCameraBaseUrl('http://maison.exemple.fr/'),
      'http://maison.exemple.fr:8353',
    );

    // Déclenchement automatique du parcours au démarrage si l'URL est vide / non configurée
    expect(shouldLaunchAssociationOnStartup(const AppSettings.empty()), isTrue);
    expect(
      shouldLaunchAssociationOnStartup(
        const AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: '',
          connectionMode: CameraConnectionMode.localOnly,
          directBaseUrl: '',
        ),
      ),
      isTrue,
    );
    expect(
      shouldLaunchAssociationOnStartup(
        const AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: '',
          connectionMode: CameraConnectionMode.localOnly,
          directBaseUrl: 'http://192.168.1.62',
        ),
      ),
      isFalse,
    );
    expect(
      shouldLaunchAssociationOnStartup(
        const AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: '',
          connectionMode: CameraConnectionMode.dynamicIdIpOq,
        ),
      ),
      isTrue,
    );
    expect(
      shouldLaunchAssociationOnStartup(
        const AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: '',
          connectionMode: CameraConnectionMode.dynamicIdIpOq,
          directBaseUrl: 'http://203.0.113.42:8353',
        ),
      ),
      isFalse,
    );
  });

  testWidgets('Parcours d\'association : OUI + Option 3 (IP dynamique ID-IP-OQ) en 4 étapes', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    final fakeResolver = _FakeIpResolverClient();
    final probedUrls = <String>[];
    final configuredPasswords = <({String baseUrl, String password})>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          openQiaraProvider.overrideWith(_FakeOpenQiaraNotifier.new),
          ipResolverProvider.overrideWithValue(fakeResolver),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            probedUrls.add(baseUrl);
            if (baseUrl == 'http://openqiara.local') {
              throw Exception('mDNS indisponible');
            }
            if (baseUrl == 'http://192.168.1.50') {
              return const LocalCameraProbeResult(
                status: ServerStatus(
                  uptime: 120,
                  mqttConnected: true,
                  sensorCount: 3,
                  version: '1.0.0',
                ),
                cameraIp: '192.168.1.50',
                authState: CameraAuthProbeState.noPasswordRequired,
              );
            }
            throw Exception('Hôte inattendu: $baseUrl');
          }),
          localCameraSetAdminPasswordProvider.overrideWithValue((
            String baseUrl,
            String newPassword, {
            String currentPassword = '',
          }) async {
            configuredPasswords.add((baseUrl: baseUrl, password: newPassword));
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    final idLabel = find.text('ID de la caméra OpenQiara');
    final associateBtn = find.text('Associer la caméra OpenQiara');
    expect(idLabel, findsOneWidget);
    expect(associateBtn, findsOneWidget);
    expect(
      tester.getCenter(idLabel).dy,
      lessThan(tester.getCenter(associateBtn).dy),
    );

    // Ouvre le parcours d'association (Étape 1/6 : Identifiant de la caméra)
    await tester.tap(associateBtn);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Associer la caméra OpenQiara'),
      ),
      findsOneWidget,
    );
    expect(find.text('Étape 1/6 — Identifiant de la caméra'), findsOneWidget);

    FilledButton validerButton() => tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Valider'),
        );
    final idHintFinder = find.text(
      'Entrez l\'identifiant indiqué sous le pied de la caméra.',
    );
    final scanQrFinder = find.text('Scanner le QR code');
    expect(idHintFinder, findsOneWidget);
    expect(scanQrFinder, findsOneWidget);
    expect(
      tester.getCenter(idHintFinder).dy,
      lessThan(tester.getCenter(scanQrFinder).dy),
    );
    expect(validerButton().onPressed, isNull);

    final dialogField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(dialogField, 'abcd');
    await tester.pump();
    expect(validerButton().onPressed, isNull);

    await tester.enterText(
      dialogField,
      '0123456789ABCDEF0123456789ABCDEF',
    );
    await tester.pump();
    expect(validerButton().onPressed, isNotNull);

    // Étape 2/6 : Connexion à la caméra (sans saisie du mot de passe)
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(find.text('Étape 2/6 — Connexion à la caméra'), findsOneWidget);
    expect(find.textContaining('même réseau Wi-Fi'), findsOneWidget);
    expect(
      find.textContaining(
        'Si l\'adresse IP locale de la caméra (192.xxx.xxx.xxx) n\'est pas renseignée',
      ),
      findsOneWidget,
    );

    expect(
      find.widgetWithText(TextFormField, 'Mot de passe admin (optionnel)'),
      findsNothing,
    );
    final ipField = find.widgetWithText(
      TextFormField,
      'IP locale de la caméra (optionnel)',
    );
    expect(ipField, findsOneWidget);

    // IP vide -> essaie http://openqiara.local
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();
    expect(probedUrls, ['http://openqiara.local']);
    expect(
      find.text(
        'L\'application n\'a pas pu trouver la caméra sur le réseau. Saisir l\'IP locale de la caméra',
      ),
      findsOneWidget,
    );

    // IP saisie -> essaie http://192.168.1.50 (caméra sans mot de passe -> Étape 3/6 création mot de passe)
    await tester.enterText(ipField, '192.168.1.50');
    await tester.ensureVisible(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    expect(probedUrls, ['http://openqiara.local', 'http://192.168.1.50']);
    expect(find.text('Étape 3/6 — Mot de passe admin'), findsOneWidget);
    expect(find.text('Nouveau mot de passe de la caméra'), findsOneWidget);
    final newPassField = find.widgetWithText(
      TextFormField,
      'Mot de passe admin',
    );
    final confirmPassField = find.widgetWithText(
      TextFormField,
      'Confirmation du mot de passe',
    );
    expect(newPassField, findsOneWidget);
    expect(confirmPassField, findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);

    // Validation mot de passe obligatoire >= 8 caractères + confirmation
    await tester.enterText(newPassField, 'court');
    await tester.enterText(confirmPassField, 'autre');
    await tester.tap(find.text('Valider'));
    await tester.pump();
    expect(find.text('Minimum 8 caractères requis.'), findsOneWidget);
    expect(find.text('Les mots de passe ne correspondent pas.'), findsOneWidget);

    await tester.enterText(newPassField, 'NouveauMdp2026');
    await tester.enterText(confirmPassField, 'NouveauMdp2026');
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(configuredPasswords, [
      (baseUrl: 'http://192.168.1.50', password: 'NouveauMdp2026'),
    ]);

    // Étape 4/6 : Mode de connexion à 4 options
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);
    expect(
      find.text('Réseau local uniquement (sans accès depuis Internet)'),
      findsOneWidget,
    );
    expect(validerButton().onPressed, isNull);

    final option3Finder = find.text(
      'Je possède une IP publique dynamique\n'
      'L\'application OpenQiara enregistre automatiquement l\'IP publique active tant que le téléphone est sur le Wi-Fi du domicile\n'
      'Ne garantit pas l\'accès au système d\'alarme lorsque le téléphone est hors domicile et que l\'IP dynamique a changé depuis le départ du domicile (expérimental).',
    );
    await tester.ensureVisible(option3Finder);
    await tester.tap(option3Finder);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Une règle de type NAT est crée dans la box internet'),
      findsNothing,
    );
    expect(validerButton().onPressed, isNotNull);

    // Étape 5/6 : Redirection de port (NAT) avec l'IP locale validée
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(
      find.text('Étape 5/6 — Redirection de port (NAT)'),
      findsOneWidget,
    );
    expect(find.textContaining('- Nom : openqiara'), findsOneWidget);
    expect(find.textContaining('- Port externe : 8353'), findsOneWidget);
    expect(find.textContaining('- Port interne : 80'), findsOneWidget);
    expect(find.textContaining('- Équipement : 192.168.1.50'), findsOneWidget);
    expect(find.textContaining('- Protocole : TCP'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('Valider'), findsOneWidget);

    // Étape 6/6 : détection autonome de l'IP publique réussie (sans API ID-IP-OQ)
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(fakeResolver.publicIpFetchCount, greaterThanOrEqualTo(1));
    expect(
      find.text('Association à la caméra OpenQiara terminée'),
      findsOneWidget,
    );
    expect(
      find.text('URL configurée : http://203.0.113.42:8353'),
      findsOneWidget,
    );

    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    final saved = await storage.load();
    expect(saved.serverId, '0123-4567-89ab-cdef-0123-4567-89ab-cdef');
    expect(saved.adminPassword, 'NouveauMdp2026');
    expect(saved.connectionMode, CameraConnectionMode.dynamicIdIpOq);
    expect(saved.directBaseUrl, 'http://203.0.113.42:8353');
    expect(saved.localCameraIp, '192.168.1.50');
    final dynamicNoticeFinder = find.text(
      'Mise à jour automatique de l\'URL activée.\n'
      'Ré-associer la caméra OpenQiara pour arrêter.',
    );
    expect(dynamicNoticeFinder, findsOneWidget);
    final dynamicNoticeText = tester.widget<Text>(dynamicNoticeFinder);
    expect(dynamicNoticeText.textAlign, TextAlign.center);
    final dynamicNoticeSpans =
        (dynamicNoticeText.textSpan as TextSpan).children!.cast<TextSpan>();
    expect(
      dynamicNoticeSpans.first.text,
      'Mise à jour automatique de l\'URL activée.\n',
    );
    expect(dynamicNoticeSpans.first.style?.color, const Color(0xFFE53935));
    final displayedIdFinder =
        find.text('0123-4567-89ab-cdef-0123-4567-89ab-cdef');
    expect(displayedIdFinder, findsOneWidget);
    final displayedText = tester.widget<Text>(displayedIdFinder);
    expect(displayedText.maxLines, 1);
    expect(displayedText.style?.fontSize, 16);
    expect(displayedText.textAlign, TextAlign.center);
  });

  testWidgets('Parcours d\'association : mot de passe admin déjà paramétré (test connu refusé puis saisie et validation à l\'étape 3)', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    await storage.save(
      const AppSettings.empty().copyWith(adminPassword: 'AncienMdp123'),
    );
    final fakeResolver = _FakeIpResolverClient();
    final probedPasswords = <String>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          openQiaraProvider.overrideWith(_FakeOpenQiaraNotifier.new),
          ipResolverProvider.overrideWithValue(fakeResolver),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            probedPasswords.add(adminPassword);
            if (adminPassword == 'AdminPass2026') {
              return const LocalCameraProbeResult(
                status: ServerStatus(
                  uptime: 42,
                  mqttConnected: false,
                  sensorCount: 1,
                  version: '1.0.0',
                ),
                cameraIp: '192.168.1.62',
                authState: CameraAuthProbeState.authenticated,
              );
            }
            return const LocalCameraProbeResult(
              cameraIp: '192.168.1.62',
              authState: CameraAuthProbeState.passwordRequired,
            );
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Associer la caméra OpenQiara'));
    await tester.pumpAndSettle();

    // Étape 1/6 : ID caméra
    final idField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(idField, '0123456789abcdef0123456789abcdef');
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 2/6 : teste avec le mot de passe connu ('AncienMdp123'), refusé -> passe à l'étape 3/6
    expect(
      find.widgetWithText(TextFormField, 'Mot de passe admin (optionnel)'),
      findsNothing,
    );
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    expect(probedPasswords, ['AncienMdp123']);
    expect(find.text('Étape 3/6 — Mot de passe admin'), findsOneWidget);
    expect(find.text('Saisir le mot de passe admin'), findsOneWidget);
    expect(find.text('Confirmation du mot de passe'), findsNothing);
    expect(find.text('Annuler'), findsOneWidget);

    final passField = find.widgetWithText(TextFormField, 'Mot de passe admin');
    expect(passField, findsOneWidget);

    // Mot de passe refusé -> redemande le mot de passe
    await tester.enterText(passField, 'MauvaisMdp');
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(find.text('Étape 3/6 — Mot de passe admin'), findsOneWidget);
    expect(
      find.text('Mot de passe admin refusé par la caméra. Veuillez réessayer.'),
      findsOneWidget,
    );

    // Bon mot de passe -> accepté -> passe à l'étape 4/6 Mode de connexion
    await tester.enterText(passField, 'AdminPass2026');
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(probedPasswords, ['AncienMdp123', 'MauvaisMdp', 'AdminPass2026']);
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);

    // Étape 4/6 : Mode de connexion -> Réseau local uniquement
    await tester.tap(
      find.text('Réseau local uniquement (sans accès depuis Internet)'),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Aucun accès depuis Internet n\'est ouvert'),
      findsNothing,
    );
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(
      find.text('Association à la caméra OpenQiara terminée'),
      findsOneWidget,
    );
    expect(find.text('URL configurée : http://192.168.1.62'), findsOneWidget);

    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    final saved = await storage.load();
    expect(saved.connectionMode, CameraConnectionMode.localOnly);
    expect(saved.directBaseUrl, 'http://192.168.1.62');
    expect(saved.serverId, '0123-4567-89ab-cdef-0123-4567-89ab-cdef');
    expect(saved.adminPassword, 'AdminPass2026');
    expect(find.text('URL de la caméra OpenQiara'), findsOneWidget);
    expect(find.text('http://192.168.1.62'), findsOneWidget);
    expect(
      find.textContaining('Mise à jour automatique de l\'URL activée'),
      findsNothing,
    );
  });

  testWidgets('Parcours d\'association : OUI + Option 1 (IP fixe) et Option 2 (domaine) configurent le port 8353', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    await storage.save(
      const AppSettings.empty().copyWith(adminPassword: 'KnownValidPass'),
    );
    final fakeResolver = _FakeIpResolverClient();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          openQiaraProvider.overrideWith(_FakeOpenQiaraNotifier.new),
          ipResolverProvider.overrideWithValue(fakeResolver),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            return const LocalCameraProbeResult(
              status: ServerStatus(
                uptime: 42,
                mqttConnected: false,
                sensorCount: 1,
                version: '1.0.0',
              ),
              cameraIp: '192.168.1.62',
              authState: CameraAuthProbeState.authenticated,
            );
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    // Option IP publique fixe (mot de passe déjà connu et accepté -> saute l'étape 3)
    await tester.tap(find.text('Associer la caméra OpenQiara'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '0123456789abcdef0123456789abcdef',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);
    await tester.tap(find.text('Je possède une IP publique fixe'));
    await tester.pumpAndSettle();

    // Le champ IP publique fixe est pré-rempli automatiquement avec l'IP publique détectée
    final fixedIpFieldFinder = find.widgetWithText(
      TextFormField,
      'IP publique fixe',
    );
    final prefilledFixedIpField =
        tester.widget<TextFormField>(fixedIpFieldFinder);
    expect(prefilledFixedIpField.controller?.text, '203.0.113.42');

    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 5/6 : Redirection de port (NAT)
    expect(
      find.text('Étape 5/6 — Redirection de port (NAT)'),
      findsOneWidget,
    );
    expect(find.textContaining('- Équipement : 192.168.1.62'), findsOneWidget);
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(
      find.text('URL configurée : http://203.0.113.42:8353'),
      findsOneWidget,
    );
    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    var saved = await storage.load();
    expect(saved.connectionMode, CameraConnectionMode.fixedPublicIp);
    expect(saved.directBaseUrl, 'http://203.0.113.42:8353');
    expect(saved.localCameraIp, '192.168.1.62');
    expect(saved.adminPassword, 'KnownValidPass');
    expect(
      find.textContaining('Mise à jour automatique de l\'URL activée'),
      findsNothing,
    );

    // Option Nom de domaine : vérifie que l'IP locale connue est pré-renseignée à l'étape 2
    await tester.tap(find.text('Associer la caméra OpenQiara'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '0123456789abcdef0123456789abcdef',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    final prefilledIpField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'IP locale de la caméra (optionnel)'),
    );
    expect(prefilledIpField.controller?.text, '192.168.1.62');

    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Je possède un nom de domaine'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom de domaine'),
      'maison.exemple.fr',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 5/6 : Redirection de port (NAT)
    expect(
      find.text('Étape 5/6 — Redirection de port (NAT)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(
      find.text('URL configurée : http://maison.exemple.fr:8353'),
      findsOneWidget,
    );
    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    saved = await storage.load();
    expect(saved.connectionMode, CameraConnectionMode.domainName);
    expect(saved.directBaseUrl, 'http://maison.exemple.fr:8353');
    expect(
      find.textContaining('Mise à jour automatique de l\'URL activée'),
      findsNothing,
    );
  });

  testWidgets('Parcours d\'association (Option 3) annule sans enregistrer si l\'étape 6 échoue', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    final fakeResolver = _FakeIpResolverClient()
      ..publicIpError = Exception('Services IP publique injoignables');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          openQiaraProvider.overrideWith(_FakeOpenQiaraNotifier.new),
          ipResolverProvider.overrideWithValue(fakeResolver),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            return const LocalCameraProbeResult(
              status: ServerStatus(
                uptime: 10,
                mqttConnected: false,
                sensorCount: 0,
                version: '1.0.0',
              ),
              cameraIp: '192.168.1.62',
              authState: CameraAuthProbeState.authenticated,
            );
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Associer la caméra OpenQiara'));
    await tester.pumpAndSettle();

    final idField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(idField, '0123456789abcdef0123456789abcdef');
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    final option3Finder = find.textContaining(
      'Je possède une IP publique dynamique',
    );
    await tester.ensureVisible(option3Finder);
    await tester.tap(option3Finder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 5/6 : Redirection de port (NAT) -> Valider vers étape 6/6
    expect(
      find.text('Étape 5/6 — Redirection de port (NAT)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Services IP publique injoignables'),
      findsOneWidget,
    );
    expect(
      find.text('Le parcours d\'association a été annulé.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    // Aucun ID n'a été enregistré, mais l'IP locale validée à l'étape 2 est bien persistée
    final savedAfterCancel = await storage.load();
    expect(savedAfterCancel.serverId, isEmpty);
    expect(savedAfterCancel.localCameraIp, '192.168.1.62');
  });

  test('localCameraProbeProvider distingue caméra ouverte, protégée (401) et authentifiée', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      var passwordSet = false;
      const expectedAuth = 'Basic YWRtaW46U2VjcmV0MjAyNg=='; // admin:Secret2026

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        if (passwordSet && req.headers.value('authorization') != expectedAuth) {
          req.response.statusCode = 401;
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"error":"unauthorized"}');
          req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/v1/config/admin') {
          req.response.write('{"password_set":$passwordSet}');
        } else {
          req.response.write(
            '{"uptime":10,"mqtt_connected":false,"sensor_count":0,"version":"1.0"}',
          );
        }
        req.response.close();
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final probe = container.read(localCameraProbeProvider);
      final url = 'http://127.0.0.1:${server.port}';

      // 1. Caméra ouverte sans mot de passe
      final openNoPass = await probe(url);
      expect(openNoPass.authState, CameraAuthProbeState.noPasswordRequired);
      expect(openNoPass.cameraIp, '127.0.0.1');

      // 2. Caméra ouverte alors que l'app envoie un ancien mot de passe
      final openWithOldPass = await probe(url, adminPassword: 'AncienMdp');
      expect(
        openWithOldPass.authState,
        CameraAuthProbeState.noPasswordRequired,
      );

      // 3. Mot de passe activé côté caméra -> 401 si absent ou erroné (mais URL joignable)
      passwordSet = true;
      final protectedNoPass = await probe(url);
      expect(protectedNoPass.authState, CameraAuthProbeState.passwordRequired);
      expect(protectedNoPass.cameraIp, '127.0.0.1');

      final protectedWrongPass = await probe(url, adminPassword: 'Mauvais');
      expect(
        protectedWrongPass.authState,
        CameraAuthProbeState.passwordRequired,
      );

      // 4. Mot de passe valide -> authentifié
      final protectedGoodPass = await probe(url, adminPassword: 'Secret2026');
      expect(protectedGoodPass.authState, CameraAuthProbeState.authenticated);
    }, _PassthroughHttpOverrides());
  });

  test('ServerIdTextInputFormatter insère et efface automatiquement les tirets', () {
    final formatter = ServerIdTextInputFormatter();

    // Insertion automatique du '-' au 5e caractère
    final typed = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '0123',
        selection: TextSelection.collapsed(offset: 4),
      ),
      const TextEditingValue(
        text: '01234',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    expect(typed.text, '0123-4');
    expect(typed.selection.baseOffset, 6);

    // Effacement du 5e caractère -> retire automatiquement le '-'
    final backspaced = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '0123-4',
        selection: TextSelection.collapsed(offset: 6),
      ),
      const TextEditingValue(
        text: '0123-',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    expect(backspaced.text, '0123');
    expect(backspaced.selection.baseOffset, 4);

    // Backspace directement sur un '-' -> supprime le caractère hex juste avant
    final backspaceOnDash = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '0123-4567',
        selection: TextSelection.collapsed(offset: 5),
      ),
      const TextEditingValue(
        text: '01234567',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    expect(backspaceOnDash.text, '0124-567');
    expect(backspaceOnDash.selection.baseOffset, 3);

    // Delete (Suppr) devant un '-' -> supprime le caractère hex juste après
    final deleteBeforeDash = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '0123-4567',
        selection: TextSelection.collapsed(offset: 4),
      ),
      const TextEditingValue(
        text: '01234567',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    expect(deleteBeforeDash.text, '0123-567');
    expect(deleteBeforeDash.selection.baseOffset, 4);
  });

  testWidgets('AlarmCard aligne les 3 boutons sur la même ligne et déclenche les commandes', (
    WidgetTester tester,
  ) async {
    final sent = <AlarmCommand>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlarmCard(
            alarm: const AlarmStatus(state: AlarmStateValue.disarmed),
            commandInProgress: false,
            onCommand: sent.add,
          ),
        ),
      ),
    );

    final totalBtn = find.text('Armer total');
    final nightBtn = find.text('Armer nuit');
    final disarmBtn = find.text('Désarmer');

    expect(find.text('Désarmée'), findsOneWidget);
    expect(totalBtn, findsOneWidget);
    expect(nightBtn, findsOneWidget);
    expect(disarmBtn, findsOneWidget);

    // Vérifie l'alignement horizontal sur la même ligne
    final totalY = tester.getCenter(totalBtn).dy;
    final nightY = tester.getCenter(nightBtn).dy;
    final disarmY = tester.getCenter(disarmBtn).dy;
    expect((totalY - nightY).abs(), lessThan(1.0));
    expect((nightY - disarmY).abs(), lessThan(1.0));

    await tester.tap(totalBtn);
    await tester.tap(nightBtn);
    await tester.tap(disarmBtn);
    await tester.pump();

    expect(sent, [
      AlarmCommand.armAway,
      AlarmCommand.armNight,
      AlarmCommand.disarm,
    ]);
  });

  testWidgets('SensorCard déplie les options et appelle les actions API', (
    WidgetTester tester,
  ) async {
    bool? nightValue;
    bool? instantValue;
    String? renamedTo;
    bool deleted = false;

    final sensor = Sensor.fromJson({
      'id': 23,
      'type': 'DWS',
      'label': 'Ouverture 01',
      'night_allowed': false,
      'instant': false,
      'battery': 95,
      'reachable': true,
      'open': false,
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SensorCard(
            sensor: sensor,
            onToggleNightAllowed: (v) async => nightValue = v,
            onToggleInstant: (v) async => instantValue = v,
            onRename: (name) async => renamedTo = name,
            onDelete: () async => deleted = true,
          ),
        ),
      ),
    );

    // Replié au départ
    expect(find.text('Autoriser en mode nuit'), findsNothing);

    // Déplier la carte
    await tester.tap(find.text('Ouverture 01'));
    await tester.pumpAndSettle();

    expect(find.text('Autoriser en mode nuit'), findsOneWidget);
    expect(
      find.text('Ne déclenche pas l\'alarme en mode nuit'),
      findsOneWidget,
    );
    expect(find.text('Déclenchement instantané'), findsOneWidget);
    expect(
      find.text('Sonne sans délai d\'entrée, pour une fenêtre par exemple'),
      findsOneWidget,
    );
    expect(find.text('Renommer'), findsOneWidget);
    expect(find.text('Supprimer'), findsOneWidget);

    // Cocher les deux options
    await tester.tap(find.text('Autoriser en mode nuit'));
    await tester.pumpAndSettle();
    expect(nightValue, isTrue);

    await tester.tap(find.text('Déclenchement instantané'));
    await tester.pumpAndSettle();
    expect(instantValue, isTrue);

    // Renommer via le dialogue
    await tester.tap(find.text('Renommer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Fenêtre cuisine');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(renamedTo, 'Fenêtre cuisine');

    // Supprimer avec confirmation
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer le capteur ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
  });

  testWidgets('SensorCard pour une Sirène masque les 2 cases et affiche Tester la sirène', (
    WidgetTester tester,
  ) async {
    bool sirenTested = false;

    final siren = Sensor.fromJson({
      'id': 6,
      'type': 'SRN',
      'label': 'Sirène intérieure',
      'night_allowed': false,
      'instant': false,
      'battery': 85,
      'reachable': true,
      'siren_state': 'off',
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SensorCard(
            sensor: siren,
            onToggleNightAllowed: (_) async {},
            onToggleInstant: (_) async {},
            onRename: (_) async {},
            onDelete: () async {},
            onTestSiren: () async => sirenTested = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Sirène intérieure'));
    await tester.pumpAndSettle();

    expect(find.text('Autoriser en mode nuit'), findsNothing);
    expect(find.text('Déclenchement instantané'), findsNothing);
    expect(find.text('Tester la sirène'), findsOneWidget);
    expect(find.text('Renommer'), findsOneWidget);
    expect(find.text('Supprimer'), findsOneWidget);

    await tester.tap(find.text('Tester la sirène'));
    await tester.pumpAndSettle();
    expect(sirenTested, isTrue);
  });

  testWidgets('SensorCard pour un Clavier masque le statut et les 2 options, garde la batterie, Renommer et Supprimer', (
    WidgetTester tester,
  ) async {
    final keypad = Sensor.fromJson({
      'id': 5,
      'type': 'KPD',
      'label': 'Clavier entrée',
      'battery': 90,
      'kpd_state': 'disarmed',
      'reachable': true,
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SensorCard(
            sensor: keypad,
            onToggleNightAllowed: (_) async {},
            onToggleInstant: (_) async {},
            onRename: (_) async {},
            onDelete: () async {},
          ),
        ),
      ),
    );

    // Pas de statut affiché, uniquement la batterie
    expect(find.text('Désarmée'), findsNothing);
    expect(find.text('Batterie · 90%'), findsOneWidget);

    // Déplié : pas d'options nuit/instantané, uniquement Renommer et Supprimer
    await tester.tap(find.text('Clavier entrée'));
    await tester.pumpAndSettle();

    expect(find.text('Autoriser en mode nuit'), findsNothing);
    expect(find.text('Déclenchement instantané'), findsNothing);
    expect(find.text('Tester la sirène'), findsNothing);
    expect(find.text('Renommer'), findsOneWidget);
    expect(find.text('Supprimer'), findsOneWidget);
  });

  test('CameraSensorState mappe shutter_follows vers nightAllowed', () {
    expect(const CameraSensorState(shutterFollows: 'away').nightAllowed, isTrue);
    expect(const CameraSensorState(shutterFollows: 'away').isManualShutter, isFalse);
    expect(const CameraSensorState(shutterFollows: 'none').nightAllowed, isTrue);
    expect(const CameraSensorState(shutterFollows: 'none').isManualShutter, isTrue);
    expect(
      const CameraSensorState(
        shutterFollows: 'none',
        rememberedNightAllowed: false,
      ).nightAllowed,
      isFalse,
    );
    expect(const CameraSensorState(shutterFollows: 'all').nightAllowed, isFalse);
    expect(const CameraSensorState(shutterFollows: 'all').isManualShutter, isFalse);

    const active = CameraSensorState(
      motion: true,
      shutterOpen: true,
      shutterFollows: 'all',
    );
    expect(active.motionLabel, 'Mouvement détecté');
    expect(active.shutterLabel, 'Cache ouvert');

    // Règle de fermeture du cache sur Stop
    expect(
      const CameraSensorState(shutterFollows: 'all')
          .shouldCloseShutterOnStop(AlarmStateValue.disarmed),
      isTrue,
    );
    expect(
      const CameraSensorState(shutterFollows: 'away')
          .shouldCloseShutterOnStop(AlarmStateValue.armedNight),
      isTrue,
    );
    expect(
      const CameraSensorState(shutterFollows: 'all')
          .shouldCloseShutterOnStop(AlarmStateValue.armedNight),
      isFalse,
    );
    expect(
      const CameraSensorState(shutterFollows: 'none')
          .shouldCloseShutterOnStop(AlarmStateValue.armedNight),
      isFalse,
    );
    expect(
      const CameraSensorState(shutterFollows: 'away')
          .shouldCloseShutterOnStop(AlarmStateValue.armedAway),
      isFalse,
    );
    expect(
      const CameraSensorState(shutterFollows: 'away')
          .shouldCloseShutterOnStop(AlarmStateValue.triggered),
      isFalse,
    );
    expect(
      const CameraSensorState(shutterFollows: 'away')
          .shouldCloseShutterOnStop(null),
      isFalse,
    );
  });

  testWidgets('CameraSensorCard affiche mouvement/cache sans batterie et gère mode nuit et mode manuel', (
    WidgetTester tester,
  ) async {
    bool? nightToggled;
    bool? manualToggled;
    bool opened = false;
    bool closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CameraSensorCard(
            camera: const CameraSensorState(
              motion: false,
              shutterOpen: false,
              shutterFollows: 'away',
            ),
            onToggleNightAllowed: (v) async => nightToggled = v,
            onToggleManualShutter: (v) async => manualToggled = v,
            onOpenShutter: () async => opened = true,
            onCloseShutter: () async => closed = true,
          ),
        ),
      ),
    );

    expect(find.text('Caméra'), findsOneWidget);
    expect(find.text('Au repos'), findsOneWidget);
    expect(find.text('Cache fermé'), findsOneWidget);
    expect(find.textContaining('Batterie'), findsNothing);
    expect(find.textContaining('Pile'), findsNothing);

    await tester.tap(find.text('Caméra'));
    await tester.pumpAndSettle();

    final switchesAuto =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switchesAuto.length, 2);
    expect(switchesAuto[0].value, isTrue);
    expect(switchesAuto[0].onChanged, isNotNull);
    expect(switchesAuto[1].value, isFalse);
    expect(switchesAuto[1].onChanged, isNotNull);

    // En mode auto, Ouvrir et Fermer sont grisés (désactivés)
    final openBtnAuto = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Ouvrir'),
    );
    final closeBtnAuto = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Fermer'),
    );
    expect(openBtnAuto.onPressed, isNull);
    expect(closeBtnAuto.onPressed, isNull);

    await tester.tap(find.text('Autoriser en mode nuit'));
    await tester.pumpAndSettle();
    expect(nightToggled, isFalse);

    await tester.tap(find.text('Mode manuel du cache objectif'));
    await tester.pumpAndSettle();
    expect(manualToggled, isTrue);

    // Passe en mode manuel (shutter_follows == 'none')
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CameraSensorCard(
            camera: const CameraSensorState(
              motion: false,
              shutterOpen: false,
              shutterFollows: 'none',
              rememberedNightAllowed: false,
            ),
            onToggleNightAllowed: (v) async => nightToggled = v,
            onToggleManualShutter: (v) async => manualToggled = v,
            onOpenShutter: () async => opened = true,
            onCloseShutter: () async => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final switchesManual =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    // Autoriser en mode nuit est grisé, Mode manuel est coché
    expect(switchesManual[0].value, isFalse);
    expect(switchesManual[0].onChanged, isNull);
    expect(switchesManual[1].value, isTrue);
    expect(switchesManual[1].onChanged, isNotNull);

    // Ouvrir et Fermer sont actifs
    await tester.tap(find.widgetWithText(OutlinedButton, 'Ouvrir'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Fermer'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);

    await tester.tap(find.text('Mode manuel du cache objectif'));
    await tester.pumpAndSettle();
    expect(manualToggled, isFalse);
  });

  group('buildAlarmNotification', () {
    final sensors = [
      Sensor.fromJson({
        'id': 23,
        'type': 'DWS',
        'label': 'Porte d\'entrée',
        'night_allowed': false,
        'instant': false,
      }),
    ];

    test('ne notifie pas sur l\'état initial ni sur état identique ou transitoire', () {
      expect(
        buildAlarmNotification(
          previous: null,
          next: const AlarmStatus(state: AlarmStateValue.disarmed),
          sensors: sensors,
        ),
        isNull,
      );
      expect(
        buildAlarmNotification(
          previous: const AlarmStatus(state: AlarmStateValue.armedAway),
          next: const AlarmStatus(state: AlarmStateValue.armedAway),
          sensors: sensors,
        ),
        isNull,
      );
      expect(
        buildAlarmNotification(
          previous: const AlarmStatus(state: AlarmStateValue.armedAway),
          next: const AlarmStatus(state: AlarmStateValue.pending),
          sensors: sensors,
        ),
        isNull,
      );
      expect(
        buildAlarmNotification(
          previous: const AlarmStatus(state: AlarmStateValue.disarmed),
          next: const AlarmStatus(state: AlarmStateValue.arming),
          sensors: sensors,
        ),
        isNull,
      );
    });

    test('notifie en priorité urgente sur déclenchement avec le nom du capteur', () {
      final triggeredKnown = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.armedAway),
        next: const AlarmStatus(
          state: AlarmStateValue.triggered,
          triggeredBy: '23',
        ),
        sensors: sensors,
      );
      expect(triggeredKnown, isNotNull);
      expect(triggeredKnown!.isUrgent, isTrue);
      expect(triggeredKnown.title, 'Alarme déclenchée !');
      expect(triggeredKnown.body, 'Déclenchée par : Porte d\'entrée');

      final triggeredUnknownId = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.armedAway),
        next: const AlarmStatus(
          state: AlarmStateValue.triggered,
          triggeredBy: '99',
        ),
        sensors: sensors,
      );
      expect(triggeredUnknownId!.body, 'Déclenchée par : Capteur 99');

      final triggeredNoSource = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.armedAway),
        next: const AlarmStatus(state: AlarmStateValue.triggered),
        sensors: sensors,
      );
      expect(triggeredNoSource!.isUrgent, isTrue);
      expect(triggeredNoSource.body, contains('Intrusion détectée'));
    });

    test('notifie les changements de mode disarmed, armed_night et armed_away', () {
      final armedNight = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.disarmed),
        next: const AlarmStatus(state: AlarmStateValue.armedNight),
        sensors: sensors,
      );
      expect(armedNight, isNotNull);
      expect(armedNight!.isUrgent, isFalse);
      expect(armedNight.title, 'Alarme armée · nuit');

      final armedAway = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.disarmed),
        next: const AlarmStatus(state: AlarmStateValue.armedAway),
        sensors: sensors,
      );
      expect(armedAway!.isUrgent, isFalse);
      expect(armedAway.title, 'Alarme armée · total');

      final disarmed = buildAlarmNotification(
        previous: const AlarmStatus(state: AlarmStateValue.armedAway),
        next: const AlarmStatus(state: AlarmStateValue.disarmed),
        sensors: sensors,
      );
      expect(disarmed!.isUrgent, isFalse);
      expect(disarmed.title, 'Alarme désarmée');
    });

    test('associe le fichier son personnalisé uniquement au déclenchement d\'alarme', () {
      final urgentDetails = NotificationService.buildNotificationDetails(
        const AlarmNotificationPayload(
          title: 'Alarme déclenchée !',
          body: 'Déclenchée par : Porte d\'entrée',
          isUrgent: true,
        ),
      );
      expect(
        urgentDetails.android?.channelId,
        NotificationService.alarmAlertChannelId,
      );
      expect(
        urgentDetails.android?.sound,
        isA<RawResourceAndroidNotificationSound>().having(
          (s) => s.sound,
          'sound',
          NotificationService.androidAlarmSoundResource,
        ),
      );
      expect(
        urgentDetails.android?.audioAttributesUsage,
        AudioAttributesUsage.alarm,
      );
      expect(
        urgentDetails.android?.additionalFlags,
        contains(NotificationService.androidFlagInsistent),
      );
      expect(urgentDetails.iOS?.sound, NotificationService.iosAlarmSoundFile);
      expect(
        urgentDetails.linux?.sound,
        isA<AssetsLinuxSound>().having(
          (s) => s.relativePath,
          'relativePath',
          NotificationService.linuxAlarmSoundAsset,
        ),
      );

      final modeDetails = NotificationService.buildNotificationDetails(
        const AlarmNotificationPayload(
          title: 'Alarme armée · total',
          body: 'L\'alarme est passée en mode total.',
          isUrgent: false,
        ),
      );
      expect(
        modeDetails.android?.channelId,
        NotificationService.alarmModeChannelId,
      );
      expect(modeDetails.android?.sound, isNull);
      expect(modeDetails.android?.additionalFlags, isNull);
      expect(modeDetails.iOS?.sound, isNull);
      expect(modeDetails.linux?.sound, isNull);

      expect(
        File('android/app/src/main/res/raw/alarm_trigger.mp3').existsSync(),
        isTrue,
      );
      expect(
        File('assets/sounds/alarm_trigger.mp3').existsSync(),
        isTrue,
      );
      expect(
        File('ios/Runner/alarm_trigger.wav').existsSync(),
        isTrue,
      );
    });
  });

  test('openQiaraProvider gère le chargement asynchrone de settingsProvider sans erreur Riverpod', () async {
    final container = ProviderContainer(
      overrides: [
        settingsStorageProvider.overrideWithValue(_FakeSettingsStorage()),
      ],
    );
    addTearDown(container.dispose);

    // Lecture initiale pendant que settingsProvider est encore en AsyncLoading
    final sub = container.listen(openQiaraProvider, (_, __) {});
    addTearDown(sub.close);

    // Laisse settingsProvider résoudre AsyncData -> déclenche onDispose puis rebuild
    await container.read(settingsProvider.future);
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(openQiaraProvider).connection,
      ConnectionStatus.unconfigured,
    );
  });

  testWidgets('SettingsForm masque la carte Caméra et gère la carte Système (version, mises à jour, HomeKit, mot de passe, redémarrage)', (
    WidgetTester tester,
  ) async {
    late _FakeOpenQiaraNotifier fakeNotifier;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(_FakeSettingsStorage()),
          openQiaraProvider.overrideWith(() {
            fakeNotifier = _FakeOpenQiaraNotifier();
            return fakeNotifier;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    // La carte Caméra / "Caméra montée à l'envers" a été déplacée dans l'onglet Caméras
    expect(find.text('Caméra montée à l\'envers'), findsNothing);
    expect(find.text('Caméra'), findsNothing);

    // Défile jusqu'à la carte Système
    await tester.scrollUntilVisible(
      find.text('Redémarrer la caméra'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Système'), findsOneWidget);
    expect(find.text('Version d\'openqiarad'), findsOneWidget);
    expect(find.text('v1.4.2'), findsOneWidget);
    expect(find.text('Exécution en arrière-plan (Android)'), findsOneWidget);
    expect(
      find.text('Réception des alarmes même écran verrouillé'),
      findsOneWidget,
    );

    // 1. Switch mises à jour de la caméra (nouveau libellé)
    expect(find.text('Activer les mises à jour de la caméra'), findsOneWidget);
    expect(find.text('Activer les mises à jour automatiques'), findsNothing);
    await tester.ensureVisible(
      find.text('Activer les mises à jour de la caméra'),
    );
    await tester.tap(find.text('Activer les mises à jour de la caméra'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastAutoUpdate, isTrue);

    // 2. Bouton HomeKit (libellé dynamique + texte rouge) et absence du bouton interface web
    const dangerRed = Color(0xFFE53935);
    await tester.scrollUntilVisible(
      find.text('Redémarrer la caméra'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Désactiver l\'interface web'), findsNothing);
    expect(find.text('Activer l\'interface web'), findsNothing);

    final hkBtnFinder = find.ancestor(
      of: find.text('Activer HomeKit'),
      matching: find.byType(OutlinedButton),
    );
    expect(hkBtnFinder, findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(hkBtnFinder)
          .style
          ?.foregroundColor
          ?.resolve({}),
      dangerRed,
    );
    await tester.tap(find.text('Activer HomeKit'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastHomeKitEnabled, isTrue);
    expect(find.text('Désactiver HomeKit'), findsOneWidget);

    // 3. Dialogue changer le mot de passe admin
    await tester.tap(find.text('Changer le mot de passe admin'));
    await tester.pumpAndSettle();
    expect(find.text('Nouveau mot de passe admin'), findsOneWidget);
    expect(find.text('Confirmation'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('Confirmer'), findsOneWidget);

    // Validation mot de passe trop court / non concordant
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(dialogFields.at(0), 'short');
    await tester.enterText(dialogFields.at(1), 'other');
    await tester.tap(find.text('Confirmer'));
    await tester.pump();
    expect(find.text('Minimum 8 caractères requis.'), findsOneWidget);
    expect(find.text('Les mots de passe ne correspondent pas.'), findsOneWidget);

    // Soumission valide
    await tester.enterText(dialogFields.at(0), 'MonSuperMdp2026');
    await tester.enterText(dialogFields.at(1), 'MonSuperMdp2026');
    await tester.tap(find.text('Confirmer'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastNewPassword, 'MonSuperMdp2026');

    // 4. Redémarrer la caméra avec confirmation
    await tester.tap(find.text('Redémarrer la caméra'));
    await tester.pumpAndSettle();
    expect(find.text('Redémarrer la caméra ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Redémarrer'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.rebooted, isTrue);
  });

  testWidgets('SettingsForm gère les paramètres Sirène et grise les contrôles si alarme armée/nuit', (
    WidgetTester tester,
  ) async {
    late _FakeOpenQiaraNotifier fakeNotifier;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(_FakeSettingsStorage()),
          openQiaraProvider.overrideWith(() {
            fakeNotifier = _FakeOpenQiaraNotifier(
              initialAlarm: const AlarmStatus(state: AlarmStateValue.disarmed),
            );
            return fakeNotifier;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Enregistrer les délais'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Validation des bornes (255 s max / 510 s max)
    final exitField = find.widgetWithText(TextFormField, '30');
    final entryField = find.widgetWithText(TextFormField, '20');
    final wailField = find.widgetWithText(TextFormField, '180');
    await tester.ensureVisible(exitField);
    await tester.enterText(exitField, '300');
    await tester.enterText(entryField, '15');
    await tester.enterText(wailField, '600');
    await tester.ensureVisible(find.text('Enregistrer les délais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer les délais'));
    await tester.pump();
    expect(find.text('0 à 255 s'), findsWidgets);
    expect(find.text('1 à 510 s'), findsOneWidget);

    // Enregistrement valide
    await tester.enterText(find.widgetWithText(TextFormField, '300'), '45');
    await tester.enterText(find.widgetWithText(TextFormField, '600'), '240');
    await tester.ensureVisible(find.text('Enregistrer les délais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer les délais'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastSirenTimings, (arming: 45, pending: 15, wail: 240));

    // Défile jusqu'aux switches & bouton Tester la sirène
    await tester.ensureVisible(find.text('Bip délais'));
    await tester.pumpAndSettle();

    // Switches & Tester la sirène actifs quand désarmée
    await tester.tap(find.text('Bip délais'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastDelayBeeps, isFalse);

    await tester.ensureVisible(find.text('Tester la sirène'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tester la sirène'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.sirenTested, isTrue);

    await tester.ensureVisible(find.text('Désactiver la sirène'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Désactiver la sirène'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastSirenDisabled, isTrue);

    // Vérifie le verrouillage quand l'alarme est armée nuit
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('armed_night_scope'),
        overrides: [
          settingsStorageProvider.overrideWithValue(_FakeSettingsStorage()),
          openQiaraProvider.overrideWith(
            () => _FakeOpenQiaraNotifier(
              initialAlarm:
                  const AlarmStatus(state: AlarmStateValue.armedNight),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Tester la sirène'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final beepsTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Bip délais'),
    );
    final disableTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Désactiver la sirène'),
    );
    final testBtn = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Tester la sirène'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(beepsTile.onChanged, isNull);
    expect(disableTile.onChanged, isNull);
    expect(testBtn.onPressed, isNull);

    expect(
      SirenConfigState.isLockedForAlarmState(AlarmStateValue.armedAway),
      isTrue,
    );
    expect(
      SirenConfigState.isLockedForAlarmState(AlarmStateValue.armedNight),
      isTrue,
    );
    expect(
      SirenConfigState.isLockedForAlarmState(AlarmStateValue.disarmed),
      isFalse,
    );
  });

  test('openEventsStream ne produit aucune DioException non gérée lors de l\'annulation de session', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        req.response.bufferOutput = false;
        req.response.statusCode = 200;
        req.response.headers.set('content-type', 'text/event-stream');
        req.response.write(': connected\n\n');
        req.response.write('event: alarm\ndata: {"state":"disarmed"}\n\n');
        req.response.flush();
      });

      final client = OpenQiaraClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        adminPassword: '',
      );

      final uncaughtErrors = <Object>[];
      final streamErrors = <Object>[];
      final done = Completer<void>();

      runZonedGuarded(() async {
        try {
          // Ordre 1 : annulation du CancelToken puis du StreamSubscription
          final token1 = CancelToken();
          final stream1 = await client.openEventsStream(token1);
          final received1 = Completer<SseMessage>();
          final sub1 = stream1.listen(
            (msg) {
              if (!received1.isCompleted) received1.complete(msg);
            },
            onError: streamErrors.add,
          );
          final firstMsg = await received1.future;
          expect(firstMsg.event, 'alarm');

          token1.cancel('Arrêt session');
          await sub1.cancel();
          await Future<void>.delayed(const Duration(milliseconds: 50));

          // Ordre 2 : annulation du StreamSubscription puis du CancelToken
          final token2 = CancelToken();
          final stream2 = await client.openEventsStream(token2);
          final received2 = Completer<SseMessage>();
          final sub2 = stream2.listen(
            (msg) {
              if (!received2.isCompleted) received2.complete(msg);
            },
            onError: streamErrors.add,
          );
          await received2.future;

          unawaited(sub2.cancel());
          token2.cancel('Arrêt session');
          await Future<void>.delayed(const Duration(milliseconds: 50));
        } finally {
          if (!done.isCompleted) done.complete();
        }
      }, (error, _) {
        uncaughtErrors.add(error);
        if (!done.isCompleted) done.complete();
      });

      await done.future;

      expect(uncaughtErrors, isEmpty);
      expect(streamErrors, isEmpty);
    }, _PassthroughHttpOverrides());
  });

  test('Multi-caméras : attribution des ports externes (8353 réservé, 8354+) et anti-doublon ID/IP', () async {
    const camLocal = SecondaryCameraConfig(
      id: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
      name: 'Caméra 2',
      serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
      adminPassword: 'Password2',
      connectionMode: CameraConnectionMode.localOnly,
      directBaseUrl: 'http://192.168.1.70',
      localCameraIp: '192.168.1.70',
    );
    const camExt8354 = SecondaryCameraConfig(
      id: 'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
      name: 'Caméra 3',
      serverId: 'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
      adminPassword: 'Password3',
      connectionMode: CameraConnectionMode.fixedPublicIp,
      directBaseUrl: 'http://203.0.113.42:8354',
      localCameraIp: '192.168.1.71',
      externalPort: 8354,
    );
    const camExt8355 = SecondaryCameraConfig(
      id: 'cccc-cccc-cccc-cccc-cccc-cccc-cccc-cccc',
      name: 'Caméra 4',
      serverId: 'cccc-cccc-cccc-cccc-cccc-cccc-cccc-cccc',
      adminPassword: 'Password4',
      connectionMode: CameraConnectionMode.domainName,
      directBaseUrl: 'http://maison.exemple.fr:8355',
      localCameraIp: '192.168.1.72',
      externalPort: 8355,
    );

    const base = AppSettings(
      serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
      adminPassword: 'PrimaryPassword',
      connectionMode: CameraConnectionMode.fixedPublicIp,
      directBaseUrl: 'http://203.0.113.42:8353',
      localCameraIp: '192.168.1.50',
    );

    expect(base.nextAvailableSecondaryExternalPort(), 8354);
    expect(
      base.copyWith(secondaryCameras: [camLocal]).nextAvailableSecondaryExternalPort(),
      8354,
    );
    expect(
      base.copyWith(secondaryCameras: [camLocal, camExt8354]).nextAvailableSecondaryExternalPort(),
      8355,
    );
    expect(
      base
          .copyWith(secondaryCameras: [camExt8354, camExt8355])
          .nextAvailableSecondaryExternalPort(),
      8356,
    );
    // Après suppression de 8354, le premier port libre après 8353 redevient 8354
    expect(
      base.copyWith(secondaryCameras: [camExt8355]).nextAvailableSecondaryExternalPort(),
      8354,
    );

    expect(
      IpResolverClient.buildExternalCameraBaseUrl('203.0.113.42', port: 8354),
      'http://203.0.113.42:8354',
    );

    final withSecondaries = base.copyWith(secondaryCameras: [camLocal, camExt8354]);
    expect(
      withSecondaries.associatedServerIds(includePrimary: true),
      containsAll([
        '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
        'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
        'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
      ]),
    );
    expect(
      withSecondaries.associatedLocalIps(includePrimary: true),
      containsAll(['192.168.1.50', '192.168.1.70', '192.168.1.71']),
    );
    expect(
      withSecondaries.associatedLocalIps(includePrimary: false),
      isNot(contains('192.168.1.50')),
    );

    // Round-trip JSON + CRUD via SettingsNotifier
    final roundTrip = SecondaryCameraConfig.fromJson(camExt8354.toJson());
    expect(roundTrip.id, camExt8354.id);
    expect(roundTrip.name, camExt8354.name);
    expect(roundTrip.externalPort, 8354);
    expect(roundTrip.localCameraIp, '192.168.1.71');

    final storage = _FakeSettingsStorage();
    await storage.save(base);
    final container = ProviderContainer(
      overrides: [settingsStorageProvider.overrideWithValue(storage)],
    );
    addTearDown(container.dispose);

    await container.read(settingsProvider.future);
    final notifier = container.read(settingsProvider.notifier);
    await notifier.addSecondaryCamera(camExt8354);
    expect((await storage.load()).secondaryCameras.length, 1);

    await notifier.renameSecondaryCamera(camExt8354.id, 'Garage');
    expect((await storage.load()).secondaryCameras.first.name, 'Garage');

    await notifier.updateSecondaryCameraPassword(camExt8354.id, 'NewPass99');
    expect(
      (await storage.load()).secondaryCameras.first.adminPassword,
      'NewPass99',
    );

    await notifier.removeSecondaryCamera(camExt8354.id);
    expect((await storage.load()).secondaryCameras, isEmpty);
  });

  testWidgets('Parcours d\'association caméra secondaire : anti-doublon ID/IP, IP obligatoire sans recherche auto, synchro auto du mot de passe principal et port 8354', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    final probedUrls = <String>[];
    final passwordUpdates =
        <({String baseUrl, String currentPassword, String newPassword})>[];
    final autoUpdateCalls =
        <({String baseUrl, bool autoUpdate, String adminPassword})>[];
    CameraAssociationResult? flowResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          ipResolverProvider.overrideWithValue(_FakeIpResolverClient()),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            probedUrls.add(baseUrl);
            return const LocalCameraProbeResult(
              status: ServerStatus(
                uptime: 20,
                mqttConnected: false,
                sensorCount: 0,
                version: '1.0.0',
              ),
              cameraIp: '192.168.1.70',
              authState: CameraAuthProbeState.noPasswordRequired,
            );
          }),
          localCameraSetAdminPasswordProvider.overrideWithValue((
            String baseUrl,
            String newPassword, {
            String currentPassword = '',
          }) async {
            passwordUpdates.add((
              baseUrl: baseUrl,
              currentPassword: currentPassword,
              newPassword: newPassword,
            ));
          }),
          localCameraSetAutoUpdateProvider.overrideWithValue((
            String baseUrl,
            bool autoUpdate, {
            String adminPassword = '',
          }) async {
            autoUpdateCalls.add((
              baseUrl: baseUrl,
              autoUpdate: autoUpdate,
              adminPassword: adminPassword,
            ));
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  flowResult = await showCameraAssociationDialog(
                    ctx,
                    adminPassword: 'PrimaryRef2026',
                    isSecondary: true,
                    externalPort: 8354,
                    primaryAutoUpdate: true,
                    primaryServerId:
                        '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
                    primaryLocalIp: '192.168.1.50',
                    secondaryServerIds: const {
                      '1111-2222-3333-4444-5555-6666-7777-8888',
                    },
                    secondaryLocalIps: const {'192.168.1.60'},
                  );
                },
                child: const Text('Lancer secondaire'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lancer secondaire'));
    await tester.pumpAndSettle();
    expect(
      find.text('Associer une caméra secondaire'),
      findsOneWidget,
    );
    expect(
      find.text('Video seule, ne déclenche pas l\'alarme'),
      findsNothing,
    );

    // Étape 1/6 : ID de la caméra principale -> refusé avec message dédié
    final idField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(idField, '0123456789abcdef0123456789abcdef');
    await tester.pump();
    expect(
      find.text('Identifiant de la caméra principale, opération impossible'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Valider'))
          .onPressed,
      isNull,
    );

    // Étape 1/6 : ID d'une caméra secondaire déjà associée -> refusé avec message dédié
    await tester.enterText(idField, '11112222333344445555666677778888');
    await tester.pump();
    expect(
      find.text(
        'Identifiant d\'une caméra secondaire déjà associée, opération impossible',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Valider'))
          .onPressed,
      isNull,
    );

    // Nouvel ID -> accepté
    await tester.enterText(idField, 'fedcba9876543210fedcba9876543210');
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 2/6 : texte spécifique, IP obligatoire, pas de recherche auto
    expect(
      find.text(
        'Vérifiez que vous êtes bien connecté au même réseau Wi-Fi que la caméra OpenQiara',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('rechercher automatiquement'),
      findsNothing,
    );
    final ipField = find.widgetWithText(
      TextFormField,
      'IP locale de la caméra',
    );
    expect(ipField, findsOneWidget);

    // Vide -> erreur, aucun appel openqiara.local
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pump();
    expect(probedUrls, isEmpty);
    expect(
      find.text('Veuillez saisir l\'IP locale de la caméra (ex. 192.168.1.50).'),
      findsOneWidget,
    );

    // IP locale de la caméra principale -> refusée avec message dédié
    await tester.enterText(ipField, '192.168.1.50');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pump();
    expect(probedUrls, isEmpty);
    expect(
      find.text('IP locale de la caméra principale, opération impossible'),
      findsOneWidget,
    );

    // IP locale d'une caméra secondaire déjà associée -> refusée avec message dédié
    await tester.enterText(ipField, '192.168.1.60');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pump();
    expect(probedUrls, isEmpty);
    expect(
      find.text(
        'IP locale d\'une caméra secondaire déjà associée, opération impossible',
      ),
      findsOneWidget,
    );

    // Nouvelle IP locale sans mot de passe -> configure automatiquement PrimaryRef2026
    // sans demander de mot de passe et passe directement à l'étape 4/6
    await tester.enterText(ipField, '192.168.1.70');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();
    expect(probedUrls, ['http://192.168.1.70']);
    expect(passwordUpdates, [
      (
        baseUrl: 'http://192.168.1.70',
        currentPassword: '',
        newPassword: 'PrimaryRef2026',
      ),
    ]);
    expect(find.text('Nouveau mot de passe de la caméra'), findsNothing);
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);

    // Étape 4/6 : IP publique fixe
    await tester.tap(find.text('Je possède une IP publique fixe'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP publique fixe'),
      '203.0.113.42',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 5/6 : NAT customisé avec port 8354
    expect(find.text('Étape 5/6 — Redirection de port (NAT)'), findsOneWidget);
    expect(find.textContaining('- Port externe : 8354'), findsOneWidget);
    expect(find.textContaining('- Équipement : 192.168.1.70'), findsOneWidget);

    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(
      find.text('URL configurée : http://203.0.113.42:8354'),
      findsOneWidget,
    );

    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    expect(flowResult, isNotNull);
    expect(flowResult!.externalPort, 8354);
    expect(flowResult!.directBaseUrl, 'http://203.0.113.42:8354');
    expect(flowResult!.localCameraIp, '192.168.1.70');
    expect(flowResult!.adminPassword, 'PrimaryRef2026');
    expect(flowResult!.autoUpdate, isTrue);
    expect(autoUpdateCalls, [
      (
        baseUrl: 'http://192.168.1.70',
        autoUpdate: true,
        adminPassword: 'PrimaryRef2026',
      ),
    ]);
  });

  testWidgets('Parcours d\'association caméra secondaire avec mot de passe existant : même mot de passe (inchangé) vs mot de passe différent (mis à jour + message)', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    final passwordUpdates =
        <({String baseUrl, String currentPassword, String newPassword})>[];
    String cameraExistingPassword = 'PrimaryRef2026';
    CameraAssociationResult? flowResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          ipResolverProvider.overrideWithValue(_FakeIpResolverClient()),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            if (adminPassword == cameraExistingPassword) {
              return const LocalCameraProbeResult(
                status: ServerStatus(
                  uptime: 15,
                  mqttConnected: false,
                  sensorCount: 0,
                  version: '1.0.0',
                ),
                cameraIp: '192.168.1.75',
                authState: CameraAuthProbeState.authenticated,
              );
            }
            return const LocalCameraProbeResult(
              cameraIp: '192.168.1.75',
              authState: CameraAuthProbeState.passwordRequired,
            );
          }),
          localCameraSetAdminPasswordProvider.overrideWithValue((
            String baseUrl,
            String newPassword, {
            String currentPassword = '',
          }) async {
            passwordUpdates.add((
              baseUrl: baseUrl,
              currentPassword: currentPassword,
              newPassword: newPassword,
            ));
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  flowResult = await showCameraAssociationDialog(
                    ctx,
                    adminPassword: 'PrimaryRef2026',
                    isSecondary: true,
                    externalPort: 8354,
                  );
                },
                child: const Text('Associer secondaire'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Cas A : la caméra secondaire a déjà le mot de passe principal -> ne le modifie pas
    await tester.tap(find.text('Associer secondaire'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '11112222333344445555666677778888',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP locale de la caméra'),
      '192.168.1.75',
    );
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    expect(passwordUpdates, isEmpty);
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);
    expect(
      find.text('Le mot de passe de la caméra secondaire a été mis à jour'),
      findsNothing,
    );
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    // Cas B : la caméra secondaire a un mot de passe différent -> demande l'ancien, le remplace par PrimaryRef2026 et affiche le message
    cameraExistingPassword = 'OldSecondaryPass';
    await tester.tap(find.text('Associer secondaire'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '11112222333344445555666677778888',
    );
    await tester.pump();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP locale de la caméra'),
      '192.168.1.75',
    );
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();

    expect(find.text('Étape 3/6 — Mot de passe admin'), findsOneWidget);
    expect(find.text('Saisir le mot de passe admin'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Mot de passe admin'),
      'OldSecondaryPass',
    );
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    expect(passwordUpdates, [
      (
        baseUrl: 'http://192.168.1.75',
        currentPassword: 'OldSecondaryPass',
        newPassword: 'PrimaryRef2026',
      ),
    ]);
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);
    expect(
      find.text('Le mot de passe de la caméra secondaire a été mis à jour'),
      findsOneWidget,
    );

    await tester.tap(
      find.text('Réseau local uniquement (sans accès depuis Internet)'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    expect(flowResult, isNotNull);
    expect(flowResult!.adminPassword, 'PrimaryRef2026');
  });

  test('Changement global du mot de passe admin : priorité caméra principale, conservation ancien mot de passe si secondaire injoignable et synchro différée', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      var primaryFailPasswordUpdate = true;
      String primaryPassword = 'OldPass2026';

      var sec2Online = false;
      String sec1Password = 'OldPass2026';
      String sec2Password = 'OldPass2026';

      Future<HttpServer> startMockCamera({
        required String Function() getPassword,
        required void Function(String) setPassword,
        required bool Function() isOnline,
        bool Function()? shouldFailPut,
      }) async {
        final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => srv.close(force: true));
        srv.listen((req) async {
          if (!isOnline()) {
            req.response.statusCode = 503;
            await req.response.close();
            return;
          }
          final expected =
              OpenQiaraClient.buildAuthHeaders(getPassword())['Authorization'];
          if (expected != null &&
              req.headers.value('authorization') != expected) {
            req.response.statusCode = 401;
            await req.response.close();
            return;
          }
          if (req.method == 'PUT' && req.uri.path == '/api/v1/config/admin') {
            if (shouldFailPut != null && shouldFailPut()) {
              req.response.statusCode = 500;
              await req.response.close();
              return;
            }
            final body = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            setPassword(decoded['password'].toString());
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.write('{"ok":true}');
            await req.response.close();
            return;
          }
          if (req.uri.path == '/api/v1/events') {
            req.response.bufferOutput = false;
            req.response.statusCode = 200;
            req.response.headers.set('content-type', 'text/event-stream');
            req.response.write(': connected\n\n');
            await req.response.flush();
            return;
          }
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            '{"uptime":1,"mqtt_connected":false,"sensor_count":0,"version":"1.0"}',
          );
          await req.response.close();
        });
        return srv;
      }

      final primarySrv = await startMockCamera(
        getPassword: () => primaryPassword,
        setPassword: (p) => primaryPassword = p,
        isOnline: () => true,
        shouldFailPut: () => primaryFailPasswordUpdate,
      );
      final sec1Srv = await startMockCamera(
        getPassword: () => sec1Password,
        setPassword: (p) => sec1Password = p,
        isOnline: () => true,
      );
      final sec2Srv = await startMockCamera(
        getPassword: () => sec2Password,
        setPassword: (p) => sec2Password = p,
        isOnline: () => sec2Online,
      );

      final storage = _FakeSettingsStorage();
      await storage.save(
        AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: primaryPassword,
          backgroundMonitoring: false,
          connectionMode: CameraConnectionMode.localOnly,
          directBaseUrl: 'http://127.0.0.1:${primarySrv.port}',
          localCameraIp: '127.0.0.1',
          secondaryCameras: [
            SecondaryCameraConfig(
              id: 'sec-1',
              name: 'Garage',
              serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
              adminPassword: sec1Password,
              connectionMode: CameraConnectionMode.localOnly,
              directBaseUrl: 'http://127.0.0.1:${sec1Srv.port}',
              localCameraIp: '127.0.0.1',
              autoUpdate: false,
            ),
            SecondaryCameraConfig(
              id: 'sec-2',
              name: 'Jardin',
              serverId: 'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
              adminPassword: sec2Password,
              connectionMode: CameraConnectionMode.localOnly,
              directBaseUrl: 'http://127.0.0.1:${sec2Srv.port}',
              localCameraIp: '127.0.0.1',
              autoUpdate: false,
            ),
          ],
        ),
      );

      final container = ProviderContainer(
        overrides: [settingsStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.future);
      final sub = container.listen(openQiaraProvider, (_, __) {});
      addTearDown(sub.close);
      await Future<void>.delayed(const Duration(milliseconds: 120));

      // 1. Si la caméra principale échoue -> aucune secondaire n'est modifiée
      await expectLater(
        () => container
            .read(openQiaraProvider.notifier)
            .changeAdminPassword('NewPass2026'),
        throwsA(isA<DioException>()),
      );
      expect(primaryPassword, 'OldPass2026');
      expect(sec1Password, 'OldPass2026');
      expect(sec2Password, 'OldPass2026');
      expect((await storage.load()).adminPassword, 'OldPass2026');

      // 2. Principale réussit + sec1 joignable + sec2 injoignable
      primaryFailPasswordUpdate = false;
      final pending = await container
          .read(openQiaraProvider.notifier)
          .changeAdminPassword('NewPass2026');
      expect(pending, 1);
      expect(primaryPassword, 'NewPass2026');
      expect(sec1Password, 'NewPass2026');
      expect(sec2Password, 'OldPass2026');

      var saved = await storage.load();
      expect(saved.adminPassword, 'NewPass2026');
      expect(saved.secondaryCameras[0].adminPassword, 'NewPass2026');
      expect(saved.secondaryCameras[1].adminPassword, 'OldPass2026');
      expect(saved.hasPendingSecondaryPasswordSync, isTrue);

      // 3. sec2 redevient joignable -> synchro automatique aligne son mot de passe
      sec2Online = true;
      final syncedCount = await container
          .read(settingsProvider.notifier)
          .syncPendingSecondaryPasswords(
            container.read(secondaryCameraControllerProvider),
          );
      expect(syncedCount, 1);
      expect(sec2Password, 'NewPass2026');

      saved = await storage.load();
      expect(saved.secondaryCameras[1].adminPassword, 'NewPass2026');
      expect(saved.hasPendingSecondaryPasswordSync, isFalse);
    }, _PassthroughHttpOverrides());
  });

  test('Changement global de autoUpdate : priorité caméra principale, conservation si secondaire injoignable et synchro différée', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      var primaryFailUpdate = true;
      var primaryAuto = false;

      var sec2Online = false;
      var sec1Auto = false;
      var sec2Auto = false;

      Future<HttpServer> startMockCamera({
        required bool Function() getAuto,
        required void Function(bool) setAuto,
        required bool Function() isOnline,
        bool Function()? shouldFailPut,
      }) async {
        final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => srv.close(force: true));
        srv.listen((req) async {
          if (!isOnline()) {
            req.response.statusCode = 503;
            await req.response.close();
            return;
          }
          if (req.uri.path == '/api/v1/config/update') {
            if (req.method == 'PUT') {
              if (shouldFailPut != null && shouldFailPut()) {
                req.response.statusCode = 500;
                await req.response.close();
                return;
              }
              final body = await utf8.decoder.bind(req).join();
              final decoded = jsonDecode(body) as Map<String, dynamic>;
              setAuto(decoded['auto'] == true);
            }
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.write('{"auto":${getAuto()}}');
            await req.response.close();
            return;
          }
          if (req.uri.path == '/api/v1/events') {
            req.response.bufferOutput = false;
            req.response.statusCode = 200;
            req.response.headers.set('content-type', 'text/event-stream');
            req.response.write(': connected\n\n');
            await req.response.flush();
            return;
          }
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            '{"uptime":1,"mqtt_connected":false,"sensor_count":0,"version":"1.0"}',
          );
          await req.response.close();
        });
        return srv;
      }

      final primarySrv = await startMockCamera(
        getAuto: () => primaryAuto,
        setAuto: (v) => primaryAuto = v,
        isOnline: () => true,
        shouldFailPut: () => primaryFailUpdate,
      );
      final sec1Srv = await startMockCamera(
        getAuto: () => sec1Auto,
        setAuto: (v) => sec1Auto = v,
        isOnline: () => true,
      );
      final sec2Srv = await startMockCamera(
        getAuto: () => sec2Auto,
        setAuto: (v) => sec2Auto = v,
        isOnline: () => sec2Online,
      );

      final storage = _FakeSettingsStorage();
      await storage.save(
        AppSettings(
          serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
          adminPassword: '',
          backgroundMonitoring: false,
          connectionMode: CameraConnectionMode.localOnly,
          directBaseUrl: 'http://127.0.0.1:${primarySrv.port}',
          localCameraIp: '127.0.0.1',
          autoUpdate: false,
          secondaryCameras: [
            SecondaryCameraConfig(
              id: 'sec-1',
              name: 'Garage',
              serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
              adminPassword: '',
              connectionMode: CameraConnectionMode.localOnly,
              directBaseUrl: 'http://127.0.0.1:${sec1Srv.port}',
              localCameraIp: '127.0.0.1',
              autoUpdate: false,
            ),
            SecondaryCameraConfig(
              id: 'sec-2',
              name: 'Jardin',
              serverId: 'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
              adminPassword: '',
              connectionMode: CameraConnectionMode.localOnly,
              directBaseUrl: 'http://127.0.0.1:${sec2Srv.port}',
              localCameraIp: '127.0.0.1',
              autoUpdate: false,
            ),
          ],
        ),
      );

      final container = ProviderContainer(
        overrides: [settingsStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      await container.read(settingsProvider.future);
      final sub = container.listen(openQiaraProvider, (_, __) {});
      addTearDown(sub.close);
      await Future<void>.delayed(const Duration(milliseconds: 120));

      // 1. Si la caméra principale échoue -> aucune secondaire n'est modifiée
      await expectLater(
        () => container.read(openQiaraProvider.notifier).setAutoUpdate(true),
        throwsA(isA<DioException>()),
      );
      expect(primaryAuto, isFalse);
      expect(sec1Auto, isFalse);
      expect(sec2Auto, isFalse);

      // 2. Principale réussit + sec1 joignable + sec2 injoignable
      primaryFailUpdate = false;
      final pending =
          await container.read(openQiaraProvider.notifier).setAutoUpdate(true);
      expect(pending, 1);
      expect(primaryAuto, isTrue);
      expect(sec1Auto, isTrue);
      expect(sec2Auto, isFalse);

      var saved = await storage.load();
      expect(saved.autoUpdate, isTrue);
      expect(saved.secondaryCameras[0].autoUpdate, isTrue);
      expect(saved.secondaryCameras[1].autoUpdate, isFalse);
      expect(saved.hasPendingSecondaryAutoUpdateSync, isTrue);

      // 3. sec2 redevient joignable -> synchro différée aligne autoUpdate
      sec2Online = true;
      final synced = await container
          .read(settingsProvider.notifier)
          .syncPendingSecondarySettings(
            container.read(secondaryCameraControllerProvider),
          );
      expect(synced, 1);
      expect(sec2Auto, isTrue);

      saved = await storage.load();
      expect(saved.secondaryCameras[1].autoUpdate, isTrue);
      expect(saved.hasPendingSecondaryAutoUpdateSync, isFalse);
    }, _PassthroughHttpOverrides());
  });

  testWidgets('SecondaryCameraCard affiche le statut de connexion, se replie/déplie et gère Lire, Stop, Renommer, Supprimer et Retourner', (
    WidgetTester tester,
  ) async {
    bool played = false;
    bool stopped = false;
    String? renamedTo;
    bool deleted = false;
    bool expanded = false;
    bool isPlaying = false;
    bool upsideDown = false;
    bool? toggledUpsideDownTo;

    const cam = SecondaryCameraConfig(
      id: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
      name: 'Caméra 2',
      serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
      adminPassword: 'SecondPass2026',
      connectionMode: CameraConnectionMode.localOnly,
      directBaseUrl: 'http://192.168.1.70',
      localCameraIp: '192.168.1.70',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: SecondaryCameraCard(
                camera: cam,
                connectionStatus: CameraTileConnectionStatus.unreachable,
                expanded: expanded,
                onToggleExpand: () => setState(() => expanded = !expanded),
                activeVideoController: null,
                isPlaying: isPlaying,
                actionInProgress: false,
                upsideDown: upsideDown,
                onToggleUpsideDown: (next) async {
                  toggledUpsideDownTo = next;
                  setState(() => upsideDown = next);
                },
                onPlay: () async {
                  played = true;
                  setState(() => isPlaying = true);
                },
                onStop: () async {
                  stopped = true;
                  setState(() => isPlaying = false);
                },
                onRename: (name) async => renamedTo = name,
                onDelete: () async => deleted = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Repliée par défaut : nom + statut de connexion uniquement, pas de boutons ni statut vidéo
    expect(find.text('Caméra 2'), findsOneWidget);
    expect(find.text('Injoignable'), findsOneWidget);
    expect(find.text('Arrêté'), findsNothing);
    expect(find.text('Lire'), findsNothing);
    expect(find.text('Renommer'), findsNothing);
    expect(find.text('Retourner'), findsNothing);

    // Dépliage par tap sur l'en-tête
    await tester.tap(find.text('Caméra 2'));
    await tester.pumpAndSettle();
    expect(find.text('Lire'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.text('Retourner'), findsOneWidget);

    final flipBtnFinder = find.byKey(const ValueKey('camera_upside_down_button'));
    expect(flipBtnFinder, findsOneWidget);

    // Vérifie l'ordre (Retourner, Renommer, Supprimer) et l'alignement sur la même ligne
    await tester.ensureVisible(flipBtnFinder);
    await tester.pumpAndSettle();
    final flipCenter = tester.getCenter(find.text('Retourner'));
    final renameCenter = tester.getCenter(find.text('Renommer'));
    final deleteCenter = tester.getCenter(find.text('Supprimer'));
    expect((renameCenter.dy - deleteCenter.dy).abs(), lessThan(2.0));
    expect((renameCenter.dy - flipCenter.dy).abs(), lessThan(2.0));
    expect(flipCenter.dx, lessThan(renameCenter.dx));
    expect(renameCenter.dx, lessThan(deleteCenter.dx));

    // État repos : Retourner, Lire et Stop ont tous le même style (OutlinedButton, police bleue) que Renommer
    final renameBtnFinder = find.widgetWithText(OutlinedButton, 'Renommer');
    final deleteBtnFinder = find.widgetWithText(OutlinedButton, 'Supprimer');
    final playBtnFinder = find.ancestor(
      of: find.text('Lire'),
      matching: find.byType(OutlinedButton),
    );
    final stopBtnFinder = find.ancestor(
      of: find.text('Stop'),
      matching: find.byType(OutlinedButton),
    );
    final restingFlipStyle = tester.widget<OutlinedButton>(flipBtnFinder).style!;
    final renameStyle = tester.widget<OutlinedButton>(renameBtnFinder).style!;
    final playStyle = tester.widget<OutlinedButton>(playBtnFinder).style!;
    final stopStyle = tester.widget<OutlinedButton>(stopBtnFinder).style!;
    final primaryBlue = renameStyle.foregroundColor?.resolve({});
    expect(restingFlipStyle.foregroundColor?.resolve({}), primaryBlue);
    expect(playStyle.foregroundColor?.resolve({}), primaryBlue);
    expect(stopStyle.foregroundColor?.resolve({}), primaryBlue);

    // Les 3 boutons Retourner/Renommer/Supprimer sont justifiés sur la même largeur totale que Lire/Stop
    final playRect = tester.getRect(playBtnFinder);
    final stopRect = tester.getRect(stopBtnFinder);
    final flipRect = tester.getRect(flipBtnFinder);
    final deleteRect = tester.getRect(deleteBtnFinder);
    expect((flipRect.left - playRect.left).abs(), lessThan(1.0));
    expect((deleteRect.right - stopRect.right).abs(), lessThan(1.0));

    // État relâché (OutlinedButton) -> appui -> état enfoncé/actif (FilledButton)
    expect(tester.widget(flipBtnFinder), isA<OutlinedButton>());
    expect(tester.widget<OutlinedButton>(flipBtnFinder).onPressed, isNotNull);
    await tester.tap(flipBtnFinder);
    await tester.pumpAndSettle();
    expect(toggledUpsideDownTo, isTrue);
    expect(tester.widget(flipBtnFinder), isA<FilledButton>());
    expect(tester.widget<FilledButton>(flipBtnFinder).onPressed, isNotNull);

    await tester.ensureVisible(find.text('Lire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lire'));
    await tester.pumpAndSettle();
    expect(played, isTrue);

    // En cours de lecture vidéo, les 3 boutons Retourner, Renommer et Supprimer sont grisés
    expect(tester.widget<FilledButton>(flipBtnFinder).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(renameBtnFinder).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(deleteBtnFinder).onPressed, isNull);

    await tester.ensureVisible(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(stopped, isTrue);
    expect(tester.widget<FilledButton>(flipBtnFinder).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(renameBtnFinder).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(deleteBtnFinder).onPressed, isNotNull);

    // Nouvel appui -> revient à l'état relâché (OutlinedButton)
    await tester.ensureVisible(flipBtnFinder);
    await tester.pumpAndSettle();
    await tester.tap(flipBtnFinder);
    await tester.pumpAndSettle();
    expect(toggledUpsideDownTo, isFalse);
    expect(tester.widget(flipBtnFinder), isA<OutlinedButton>());

    // Renommer
    await tester.ensureVisible(find.text('Renommer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renommer'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Garage',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(renamedTo, 'Garage');

    // Supprimer
    await tester.ensureVisible(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
  });

  testWidgets('Accordéon des tuiles Caméra : une seule ouverte (principale par défaut) et arrêt du flux au repli', (
    WidgetTester tester,
  ) async {
    String? expandedId = 'primary';
    String? playingId;
    final stoppedIds = <String>[];

    const secondaryCam = SecondaryCameraConfig(
      id: 'cam-2',
      name: 'Garage',
      serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
      adminPassword: 'SecondPass2026',
      connectionMode: CameraConnectionMode.localOnly,
      directBaseUrl: 'http://192.168.1.70',
      localCameraIp: '192.168.1.70',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              void toggle(String id) {
                setState(() {
                  if (expandedId == id) {
                    if (playingId == id) {
                      stoppedIds.add(id);
                      playingId = null;
                    }
                    expandedId = null;
                  } else {
                    if (playingId != null && playingId != id) {
                      stoppedIds.add(playingId!);
                      playingId = null;
                    }
                    expandedId = id;
                  }
                });
              }

              return SingleChildScrollView(
                child: Column(
                  children: [
                    CameraTileCard(
                      cameraKey: 'primary',
                      name: 'Caméra principale',
                      connectionStatus: CameraTileConnectionStatus.connected,
                      expanded: expandedId == 'primary',
                      onToggleExpand: () => toggle('primary'),
                      activeVideoController: null,
                      isPlaying: playingId == 'primary',
                      actionInProgress: false,
                      onPlay: () async => setState(() => playingId = 'primary'),
                      onStop: () async => setState(() => playingId = null),
                    ),
                    SecondaryCameraCard(
                      camera: secondaryCam,
                      connectionStatus: CameraTileConnectionStatus.connected,
                      expanded: expandedId == secondaryCam.id,
                      onToggleExpand: () => toggle(secondaryCam.id),
                      activeVideoController: null,
                      isPlaying: playingId == secondaryCam.id,
                      actionInProgress: false,
                      onPlay: () async =>
                          setState(() => playingId = secondaryCam.id),
                      onStop: () async => setState(() => playingId = null),
                      onRename: (_) async {},
                      onDelete: () async {},
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Par défaut : principale dépliée (1 bouton Lire), secondaire repliée
    // Sur la caméra principale, Renommer et Supprimer sont affichés mais toujours grisés (désactivés)
    expect(find.text('Caméra principale'), findsOneWidget);
    expect(find.text('Garage'), findsOneWidget);
    expect(find.text('Connectée'), findsNWidgets(2));
    expect(
      tester.widget<Text>(find.text('Connectée').first).style?.color,
      Colors.green,
    );
    expect(find.text('Lire'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Renommer'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Supprimer'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Renommer'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Supprimer'),
          )
          .onPressed,
      isNull,
    );

    // Lance la lecture sur la caméra principale -> bouton Lire grisé, puis déplie Garage -> stoppe et replie la principale
    OutlinedButton playButton() => tester.widget<OutlinedButton>(
          find.ancestor(
            of: find.text('Lire'),
            matching: find.byType(OutlinedButton),
          ),
        );
    expect(playButton().onPressed, isNotNull);

    await tester.ensureVisible(find.text('Lire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lire'));
    await tester.pumpAndSettle();
    expect(playingId, 'primary');
    expect(playButton().onPressed, isNull);

    await tester.ensureVisible(find.text('Garage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garage'));
    await tester.pumpAndSettle();
    expect(stoppedIds, ['primary']);
    expect(expandedId, 'cam-2');
    expect(find.text('Lire'), findsOneWidget);
    expect(playButton().onPressed, isNotNull);
    expect(find.text('Renommer'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Renommer'),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Supprimer'),
          )
          .onPressed,
      isNotNull,
    );

    // Lance la lecture sur Garage -> bouton Lire grisé, puis replie Garage -> stoppe Garage
    await tester.ensureVisible(find.text('Lire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lire'));
    await tester.pumpAndSettle();
    expect(playingId, 'cam-2');
    expect(playButton().onPressed, isNull);

    await tester.ensureVisible(find.text('Garage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garage'));
    await tester.pumpAndSettle();
    expect(stoppedIds, ['primary', 'cam-2']);
    expect(expandedId, isNull);
    expect(find.text('Lire'), findsNothing);
  });

  test('IpResolverClient.fetchPublicIpv4 interroge les services en cascade et n\'accepte que les IPv4 valides', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final requestedPaths = <String>[];
      server.listen((req) {
        requestedPaths.add(req.uri.path);
        if (req.uri.path == '/fail') {
          req.response.statusCode = 503;
          req.response.close();
          return;
        }
        if (req.uri.path == '/ipv6') {
          req.response.statusCode = 200;
          req.response.write('2001:db8::1\n');
          req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.write('92.162.140.242\n');
        req.response.close();
      });

      final client = IpResolverClient();
      final base = 'http://127.0.0.1:${server.port}';
      final ip = await client.fetchPublicIpv4(
        endpoints: ['$base/fail', '$base/ipv6', '$base/ok'],
      );
      expect(ip, '92.162.140.242');
      expect(requestedPaths, ['/fail', '/ipv6', '/ok']);
    }, _PassthroughHttpOverrides());
  });

  test('refreshDynamicPublicIpIfAtHome met à jour principale et secondaires dynamiques uniquement au domicile', () async {
    final storage = _FakeSettingsStorage();
    await storage.save(
      const AppSettings(
        serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
        adminPassword: 'PrimaryPass2026',
        connectionMode: CameraConnectionMode.dynamicIdIpOq,
        directBaseUrl: 'http://92.162.140.10:8353',
        localCameraIp: '192.168.1.50',
        secondaryCameras: [
          SecondaryCameraConfig(
            id: 'sec-dyn',
            name: 'Jardin',
            serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
            adminPassword: 'PrimaryPass2026',
            connectionMode: CameraConnectionMode.dynamicIdIpOq,
            directBaseUrl: 'http://92.162.140.10:8354',
            localCameraIp: '192.168.1.70',
            externalPort: 8354,
          ),
          SecondaryCameraConfig(
            id: 'sec-local',
            name: 'Garage',
            serverId: 'bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb-bbbb',
            adminPassword: 'PrimaryPass2026',
            connectionMode: CameraConnectionMode.localOnly,
            directBaseUrl: 'http://192.168.1.71',
            localCameraIp: '192.168.1.71',
          ),
        ],
      ),
    );

    final resolver = _FakeIpResolverClient()..publicIp = '92.162.140.99';
    var atHome = false;

    Future<LocalCameraProbeResult> probe(
      String baseUrl, {
      String adminPassword = '',
    }) async {
      if (!atHome) throw Exception('Hors réseau local');
      expect(baseUrl, 'http://192.168.1.50');
      expect(adminPassword, 'PrimaryPass2026');
      return const LocalCameraProbeResult(
        cameraIp: '192.168.1.50',
        authState: CameraAuthProbeState.authenticated,
      );
    }

    final container = ProviderContainer(
      overrides: [settingsStorageProvider.overrideWithValue(storage)],
    );
    addTearDown(container.dispose);
    await container.read(settingsProvider.future);

    // 1. Hors du domicile (4G/5G ou autre Wi-Fi) -> aucune modification !
    final updatedAway = await container
        .read(settingsProvider.notifier)
        .refreshDynamicPublicIpIfAtHome(probe: probe, resolver: resolver);
    expect(updatedAway, isFalse);
    expect((await storage.load()).directBaseUrl, 'http://92.162.140.10:8353');
    expect(
      (await storage.load()).secondaryCameras[0].directBaseUrl,
      'http://92.162.140.10:8354',
    );

    // 2. Au domicile + IP publique inchangée -> aucune écriture inutile
    atHome = true;
    resolver.publicIp = '92.162.140.10';
    final updatedSame = await container
        .read(settingsProvider.notifier)
        .refreshDynamicPublicIpIfAtHome(probe: probe, resolver: resolver);
    expect(updatedSame, isFalse);

    // 3. Au domicile + nouvelle IP publique -> met à jour principale (:8353) et secondaire dynamique (:8354),
    // sans toucher à la caméra secondaire en mode local
    resolver.publicIp = '92.162.140.99';
    final updatedChanged = await container
        .read(settingsProvider.notifier)
        .refreshDynamicPublicIpIfAtHome(probe: probe, resolver: resolver);
    expect(updatedChanged, isTrue);

    final saved = await storage.load();
    expect(saved.directBaseUrl, 'http://92.162.140.99:8353');
    expect(
      saved.secondaryCameras[0].directBaseUrl,
      'http://92.162.140.99:8354',
    );
    expect(
      saved.secondaryCameras[1].directBaseUrl,
      'http://192.168.1.71',
    );
  });

  testWidgets('CameraStartupCountdown décompte 12→1 puis bascule en attente fluide au-delà de 12 s', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 202,
            child: CameraStartupCountdown(),
          ),
        ),
      ),
    );

    expect(find.text('12'), findsOneWidget);
    expect(find.text('Ouverture du flux vidéo…'), findsOneWidget);

    for (var expected = 11; expected >= 1; expected--) {
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('$expected'), findsOneWidget);
    }

    // Au-delà de 12 secondes : pas de "0" figé, bascule sur l'icône caméra + libellé connexion
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0'), findsNothing);
    expect(
      find.byKey(const ValueKey('countdown_connecting_icon')),
      findsOneWidget,
    );
    expect(find.text('Connexion au flux…'), findsOneWidget);
  });

  testWidgets('CameraTileCard affiche le compte à rebours (12 s) et l\'arrête dès que le flux démarre', (
    WidgetTester tester,
  ) async {
    bool isLoading = true;
    late void Function(VoidCallback) update;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return SingleChildScrollView(
                child: CameraTileCard(
                  cameraKey: 'primary',
                  name: 'Caméra principale',
                  connectionStatus: CameraTileConnectionStatus.connected,
                  expanded: true,
                  onToggleExpand: () {},
                  activeVideoController: null,
                  isPlaying: false,
                  isLoadingStream: isLoading,
                  actionInProgress: false,
                  onPlay: () async {},
                  onStop: () async {},
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.pump();
    expect(find.byType(CameraStartupCountdown), findsOneWidget);
    expect(find.text('12'), findsOneWidget);

    // Simule un démarrage rapide après 3 s (sans attendre 0)
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('9'), findsOneWidget);

    final playBtn = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Lire'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(playBtn.onPressed, isNull);

    // Le flux démarre -> arrêt immédiat et masquage du compte à rebours
    update(() => isLoading = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CameraStartupCountdown), findsNothing);
  });

  test('isCameraFirstFrameReady détecte correctement l\'arrivée de la première image vidéo', () {
    expect(isCameraFirstFrameReady(const PlayerState()), isFalse);
    expect(
      isCameraFirstFrameReady(
        const PlayerState(playing: true, buffering: false),
      ),
      isFalse,
    );
    expect(
      isCameraFirstFrameReady(
        const PlayerState(
          playing: false,
          width: 1280,
          height: 720,
          buffering: false,
        ),
      ),
      isFalse,
    );
    // Dès que les dimensions vidéo arrivent en lecture (même si HLS signale buffering), la vidéo est prête
    expect(
      isCameraFirstFrameReady(
        const PlayerState(
          playing: true,
          width: 1280,
          height: 720,
          buffering: true,
          position: Duration.zero,
        ),
      ),
      isTrue,
    );
    expect(
      isCameraFirstFrameReady(
        const PlayerState(
          playing: true,
          videoParams: VideoParams(w: 1280, h: 720),
          buffering: true,
        ),
      ),
      isTrue,
    );
    expect(
      isCameraFirstFrameReady(
        const PlayerState(
          playing: true,
          width: 1280,
          height: 720,
          buffering: false,
        ),
      ),
      isTrue,
    );
    expect(
      isCameraFirstFrameReady(
        const PlayerState(
          playing: true,
          position: Duration(milliseconds: 250),
        ),
      ),
      isTrue,
    );
  });

  test('SecondaryCameraController lit et règle upside_down via GET/PUT /api/v1/config/camera de la caméra ciblée', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      var serverUpsideDown = false;
      String? lastAuthHeader;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        lastAuthHeader = req.headers.value('authorization');
        if (req.uri.path == '/api/v1/config/camera' && req.method == 'GET') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"upside_down":$serverUpsideDown}');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/v1/config/camera' && req.method == 'PUT') {
          final body = await utf8.decoder.bind(req).join();
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          serverUpsideDown = decoded['upside_down'] == true;
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"upside_down":$serverUpsideDown}');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final cam = SecondaryCameraConfig(
        id: 'sec-flip',
        name: 'Jardin',
        serverId: 'aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa-aaaa',
        adminPassword: 'SecretPass2026',
        connectionMode: CameraConnectionMode.localOnly,
        directBaseUrl: 'http://127.0.0.1:${server.port}',
        localCameraIp: '127.0.0.1',
      );
      final controller = SecondaryCameraController();

      expect(await controller.fetchUpsideDown(cam), isFalse);
      expect(await controller.setUpsideDown(cam, true), isTrue);
      expect(serverUpsideDown, isTrue);
      expect(await controller.fetchUpsideDown(cam), isTrue);
      expect(
        lastAuthHeader,
        'Basic ${base64Encode(utf8.encode('admin:SecretPass2026'))}',
      );
    }, _PassthroughHttpOverrides());
  });

  testWidgets('Parcours d\'association caméra principale : accepte son propre ID/IP, refuse ID/IP d\'une caméra secondaire avec message dédié', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    await storage.save(
      const AppSettings(
        serverId: '0123-4567-89ab-cdef-0123-4567-89ab-cdef',
        adminPassword: 'PrimaryPass2026',
        connectionMode: CameraConnectionMode.localOnly,
        directBaseUrl: 'http://192.168.1.50',
        localCameraIp: '192.168.1.50',
        secondaryCameras: [
          SecondaryCameraConfig(
            id: '1111-2222-3333-4444-5555-6666-7777-8888',
            name: 'Garage',
            serverId: '1111-2222-3333-4444-5555-6666-7777-8888',
            adminPassword: 'PrimaryPass2026',
            connectionMode: CameraConnectionMode.localOnly,
            directBaseUrl: 'http://192.168.1.60',
            localCameraIp: '192.168.1.60',
          ),
        ],
      ),
    );

    String nextAutoProbeIp = '192.168.1.60';

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(storage),
          openQiaraProvider.overrideWith(_FakeOpenQiaraNotifier.new),
          ipResolverProvider.overrideWithValue(_FakeIpResolverClient()),
          localCameraProbeProvider.overrideWithValue((
            String baseUrl, {
            String adminPassword = '',
          }) async {
            final resolvedIp = baseUrl.contains('openqiara.local')
                ? nextAutoProbeIp
                : IpResolverClient.extractCleanHost(baseUrl);
            return LocalCameraProbeResult(
              cameraIp: resolvedIp,
              authState: CameraAuthProbeState.authenticated,
            );
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsForm())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Associer la caméra OpenQiara'));
    await tester.pumpAndSettle();

    // Étape 1/6 : ID d'une caméra secondaire associée -> refusé avec message dédié
    final idField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(idField, '11112222333344445555666677778888');
    await tester.pump();
    expect(
      find.text(
        'Identifiant d\'une caméra secondaire associée. Supprimer la caméra secondaire dans l\'onglet Caméras, et recommencer',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Valider'))
          .onPressed,
      isNull,
    );

    // Étape 1/6 : ID de la caméra principale -> accepté, continue le parcours
    await tester.enterText(idField, '0123456789abcdef0123456789abcdef');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Valider'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();

    // Étape 2/6 : IP locale d'une caméra secondaire saisie -> refusée avec message dédié
    final ipField = find.widgetWithText(
      TextFormField,
      'IP locale de la caméra (optionnel)',
    );
    await tester.enterText(ipField, '192.168.1.60');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pump();
    expect(
      find.text(
        'IP locale d\'une caméra secondaire associée. Supprimer la caméra secondaire dans l\'onglet Caméras, et recommencer',
      ),
      findsOneWidget,
    );

    // Étape 2/6 : IP locale d'une caméra secondaire trouvée automatiquement -> refusée aussi
    await tester.enterText(ipField, '');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'IP locale d\'une caméra secondaire associée. Supprimer la caméra secondaire dans l\'onglet Caméras, et recommencer',
      ),
      findsOneWidget,
    );

    // Étape 2/6 : IP locale de la caméra principale -> acceptée, passe à l'étape 4/6
    nextAutoProbeIp = '192.168.1.50';
    await tester.enterText(ipField, '192.168.1.50');
    await tester.tap(find.text('Connexion Caméra'));
    await tester.pumpAndSettle();
    expect(find.text('Étape 4/6 — Mode de connexion'), findsOneWidget);
  });
}

class _PassthroughHttpOverrides extends HttpOverrides {}
