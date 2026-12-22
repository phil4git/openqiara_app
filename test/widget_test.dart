import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openqiara_app/models/app_settings.dart';
import 'package:openqiara_app/models/openqiara_models.dart';
import 'package:openqiara_app/providers/app_providers.dart';
import 'package:openqiara_app/services/ip_resolver_client.dart';
import 'package:openqiara_app/services/notification_service.dart';
import 'package:openqiara_app/services/openqiara_client.dart';
import 'package:openqiara_app/services/settings_storage.dart';
import 'package:openqiara_app/ui/settings_screen.dart';
import 'package:openqiara_app/ui/widgets/alarm_card.dart';
import 'package:openqiara_app/ui/widgets/camera_sensor_card.dart';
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
  Future<void> setAutoUpdate(bool enabled) async {
    lastAutoUpdate = enabled;
    state = state.copyWith(autoUpdateEnabled: enabled);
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
  Future<void> changeAdminPassword(String newPassword) async {
    lastNewPassword = newPassword;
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
  final List<String> associatedIds = [];
  Object? associateError;

  @override
  Future<String> associateServerId(String serverId) async {
    final normalized = IpResolverClient.normalizeServerId(serverId);
    associatedIds.add(normalized);
    if (associateError != null) {
      throw associateError!;
    }
    return '203.0.113.42';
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
      );
      expect(settings.isConfigured, isTrue);
      expect(settings.normalizedServerId, lowerId);
      expect(IpResolverClient.normalizeServerId(compactId), lowerId);

      expect(IpResolverClient.directoryBaseUrl, 'https://15.236.93.108:6328');
      expect(IpResolverClient.rootCertAssetPath, 'assets/certs/root.crt');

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
          localCameraSetAdminPasswordProvider.overrideWithValue(
            (String baseUrl, String newPassword) async {
              configuredPasswords.add((baseUrl: baseUrl, password: newPassword));
            },
          ),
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
      'Expérimental : l\'application OpenQiara enregistre automatiquement mon IP publique. '
      'Dans le cas d\'une IP dynamique, renouveler l\'association avec la caméra quand l\'IP aura été modifiée par l\'opérateur.',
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

    // Étape 6/6 : Déclaration ID-IP-OQ réussie
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(
      fakeResolver.associatedIds,
      ['0123-4567-89ab-cdef-0123-4567-89ab-cdef'],
    );
    expect(
      find.text('Association à la caméra OpenQiara terminée'),
      findsOneWidget,
    );

    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();

    final saved = await storage.load();
    expect(saved.serverId, '0123-4567-89ab-cdef-0123-4567-89ab-cdef');
    expect(saved.adminPassword, 'NouveauMdp2026');
    expect(saved.connectionMode, CameraConnectionMode.dynamicIdIpOq);
    expect(saved.directBaseUrl, isEmpty);
    expect(saved.localCameraIp, '192.168.1.50');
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

    expect(fakeResolver.associatedIds, isEmpty);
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
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP publique fixe'),
      '203.0.113.42',
    );
    await tester.pump();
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
    expect(fakeResolver.associatedIds, isEmpty);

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
    expect(fakeResolver.associatedIds, isEmpty);
  });

  testWidgets('Parcours d\'association (Option 3) annule sans enregistrer si l\'étape 6 échoue', (
    WidgetTester tester,
  ) async {
    final storage = _FakeSettingsStorage();
    final fakeResolver = _FakeIpResolverClient()
      ..associateError = Exception('Serveur annuaire injoignable');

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
      'Expérimental : l\'application OpenQiara enregistre automatiquement mon IP publique',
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

    expect(find.textContaining('Serveur annuaire injoignable'), findsOneWidget);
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

  testWidgets('SettingsForm gère carte Caméra et carte Système (version, mises à jour, interface web, HomeKit, mot de passe, redémarrage)', (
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

    // 0. Carte Caméra : switch Caméra montée à l'envers
    await tester.scrollUntilVisible(
      find.text('Caméra montée à l\'envers'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Caméra'), findsOneWidget);
    expect(find.text('Caméra montée à l\'envers'), findsOneWidget);
    await tester.tap(find.text('Caméra montée à l\'envers'));
    await tester.pumpAndSettle();
    expect(fakeNotifier.lastCameraUpsideDown, isTrue);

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
}

class _PassthroughHttpOverrides extends HttpOverrides {}
