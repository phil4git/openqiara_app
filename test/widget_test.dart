import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openqiara_app/models/app_settings.dart';
import 'package:openqiara_app/models/openqiara_models.dart';
import 'package:openqiara_app/providers/app_providers.dart';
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

void main() {
  group('AppSettings', () {
    test('normalise baseUrl et applique le fallback HLS natif', () {
      const settings = AppSettings(
        baseUrl: 'http://192.168.1.50///',
        adminPassword: '',
        streamUrl: '',
      );

      expect(settings.isConfigured, isTrue);
      expect(settings.normalizedBaseUrl, 'http://192.168.1.50');
      expect(
        settings.effectiveStreamUrl,
        'http://192.168.1.50/stream/HLS_TEST.m3u8',
      );
    });

    test('conserve streamUrl explicite lorsqu\'elle est renseignée', () {
      const settings = AppSettings(
        baseUrl: 'http://192.168.1.50',
        adminPassword: 'secret',
        streamUrl: 'rtsp://192.168.1.50:554/stream',
      );

      expect(settings.effectiveStreamUrl, 'rtsp://192.168.1.50:554/stream');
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

  testWidgets('SettingsScreen affiche les champs et valide l\'URL requise', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsStorageProvider.overrideWithValue(_FakeSettingsStorage()),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Paramètres OpenQiara'), findsOneWidget);
    expect(find.text('Enregistrer et reconnecter'), findsOneWidget);

    await tester.tap(find.text('Enregistrer et reconnecter'));
    await tester.pump();

    expect(find.text('URL requise'), findsOneWidget);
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

    final checkboxesAuto = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(checkboxesAuto.length, 2);
    expect(checkboxesAuto[0].value, isTrue);
    expect(checkboxesAuto[0].onChanged, isNotNull);
    expect(checkboxesAuto[1].value, isFalse);
    expect(checkboxesAuto[1].onChanged, isNotNull);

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

    final checkboxesManual =
        tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    // Autoriser en mode nuit est grisé, Mode manuel est coché
    expect(checkboxesManual[0].value, isFalse);
    expect(checkboxesManual[0].onChanged, isNull);
    expect(checkboxesManual[1].value, isTrue);
    expect(checkboxesManual[1].onChanged, isNotNull);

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
}
