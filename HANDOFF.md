# HANDOFF.md — État exact de la session OpenQiara

## 1. Ce qui est déjà implémenté et fonctionnel
Le squelette complet et modulaire de l'application a été rédigé et compile en cible Linux Desktop (`✓ Built build/linux/x64/debug/bundle/openqiara_app`).

*   `pubspec.yaml` : Dépendances configurées (`dio`, `flutter_riverpod`, `flutter_secure_storage`, `media_kit`, `media_kit_video`, `media_kit_libs_video`).
*   `lib/main.dart` : Initialisation `MediaKit.ensureInitialized()`, `ProviderScope` et thème Material 3 adaptatif clair/sombre.
*   `lib/models/app_settings.dart` : Gestion de `serverId` (32 hex, 8 blocs de 4 `XXXX-...-XXXX`), `adminPassword` et `backgroundMonitoring`.
*   `lib/services/ip_resolver_client.dart` : Résolution de l'IP du serveur OpenQiara par IP fixe `GET https://15.236.93.108:6328/api/ip/{id}` (TLS validé par `assets/certs/root.crt`) → `http://<ip>:8353` (flux HLS `http://<ip>:8353/stream/720p/HLS_TEST.m3u8`) + décodage QR code octet/caractère → hexadécimal.
*   `lib/ui/qr_scanner_screen.dart` : Scanner QR code (`mobile_scanner`) accessible depuis l'onglet Réglages pour remplir automatiquement l'ID de la caméra.
*   `lib/models/openqiara_models.dart` : Modèles typés `AlarmStateValue`, `AlarmCommand`, `ServerStatus`, `AlarmStatus`, `Sensor` (avec `mergeJson` pour patchs SSE), `KpdCode`, `KpdCodesResponse`.
*   `lib/services/settings_storage.dart` : Persistance chiffrée via `flutter_secure_storage` (incluant `backgroundMonitoring`).
*   `lib/services/notification_service.dart` : Notifications locales (`flutter_local_notifications` — canal urgent sur `triggered` avec résolution du capteur déclencheur, canal standard sur `disarmed` / `armed_night` / `armed_away`) + pilotage du Foreground Service Android natif (`OpenQiaraMonitorService.kt` via `MethodChannel`).
*   `lib/services/openqiara_client.dart` :
    *   Authentification HTTP Basic (`admin`).
    *   `fetchSensors()`, `sendAlarmCommand()`, `startCameraStream()`, `setShutter()`.
    *   `fetchKpdCodes()`, `saveKpdCodes()`.
    *   `openEventsStream()` avec parseur SSE ligne par ligne.
*   `lib/providers/app_providers.dart` :
    *   `settingsProvider` (`AsyncNotifier`).
    *   `openQiaraProvider` (`Notifier`) avec gestion SSE, *exponential backoff* (1s → 30s), `pauseForBackground()`, `resumeFromBackground()`, `forceReconnect()`, et délégation des commandes alarme/caméra/shutter/KPD.
*   `lib/ui/dashboard_screen.dart` : Shell à 4 onglets (`Accueil`, `Alarme`, `Caméra`, `Réglages`) avec barre de navigation basse, pastille de statut connexion en AppBar, liste des capteurs avec état/batterie, onglet Caméra (`Lire` ouvre le cache avant le flux ; `Stop` ferme le cache sauf si l'alarme est en mode total) et gestion `WidgetsBindingObserver`.
*   `lib/ui/widgets/alarm_card.dart` : Bloc Alarme réutilisable (liseré vertical, icône bouclier, état, 3 boutons alignés sur une ligne `Armer total` / `Armer nuit` / `Désarmer`).
*   `lib/ui/widgets/camera_sensor_card.dart` : Carte capteur `Caméra` toujours affichée en 1re position dans `Mes capteurs` (statut mouvement + position du cache, sans batterie, option dépliable `Autoriser en mode nuit` liée à `shutter_follows` via `GET/PUT /api/v1/config/alarm`).
*   `lib/ui/widgets/sensor_card.dart` : Carte capteur dépliable avec état, batterie, options `Autoriser en mode nuit` / `Déclenchement instantané` (`PUT /api/v1/sensors/{id}`), `Renommer` (`PUT`) et `Supprimer` (`DELETE` avec confirmation).
*   `lib/ui/widgets/keypad_codes_card.dart` : Bloc Codes du clavier intégré dans l'onglet Alarme (liste masquée par défaut, ajout inline 4 chiffres + libellé, limite 10 codes, sélecteur multi-clavier anti-409, confirmation suppression dernier code).
*   `lib/ui/sensor_pairing_screen.dart` : Écran d'appairage (`POST/GET/DELETE /api/v1/sensors/pair`) accessible depuis `+ Ajouter` sur l'onglet Accueil.
*   `lib/ui/fullscreen_camera_screen.dart` : Mode plein écran paysage immersif sur mobile avec overlay masquable au clic, sans couper le flux vidéo.
*   `lib/ui/keypad_codes_screen.dart` : Écran standalone wrappant `KeypadCodesCard`.
*   `lib/ui/settings_screen.dart` : Formulaire de saisie et sauvegarde des identifiants/URLs (`SettingsForm` intégré dans l'onglet Réglages + wrapper `SettingsScreen`).

---

## 2. Problèmes rencontrés et solutions appliquées

### Crash C++ au lancement Linux Desktop (`std::runtime_error` / `terminate called recursively`)
*   **Symptôme :** Le binaire `./build/linux/x64/debug/bundle/openqiara_app` crashait immédiatement après `package:media_kit_libs_linux registered.`.
*   **Cause racine identifiée via `gdb` :** Le plugin `volume_controller` (dépendance transitive de `media_kit_video`) lève une exception C++ dans `AudioController::get_mixer_element` / `find_playback_element` car le conteneur Distrobox `ubuntu:24.04` nu ne possède pas de pont ALSA vers PipeWire/PulseAudio de l'hôte (aucun contrôle de mixeur `Master`/`PCM` trouvé).
*   **Correctif appliqué et validé :** Les paquets `pipewire-alsa`, `libasound2-plugins` et `alsa-utils` installés dans `flutter-dev` suffisent : `amixer scontrols` expose bien `Simple mixer control 'Master',0` et `'Capture',0` sans nécessiter de `~/.asoundrc`. `flutter run -d linux` démarre sans crash (`media_kit` et `NativeVideoController` initialisés, rendu S/W dans le conteneur).

---

## 3. Problèmes ouverts / blocages actuels
*   **Test réel sur matériel non encore effectué :** L'application n'a pas encore été validée sur smartphone Android physique contre le serveur `openqiarad` réel (à vérifier : flux SSE, latence RTSP vs HLS, comportement de reprise vidéo `_player.play()` vs reconnexion `_playCamera(openShutter: false)` après une longue veille).
*   **Architecture de notifications Push non tranchée / non implémentée :**
    *   `openqiarad` n'embarque pas de push natif (FCM/APNs).
    *   Options étudiées :
        1. **SSE + Foreground Service Android** (autonome sans modifier `openqiarad`, mais Android uniquement et nécessite VPN ou exposition en 4G/5G).
        2. **`ntfy`** (`https://ntfy.sh` gratuit avec topic aléatoire ou instance Docker auto-hébergée) — utilisable soit via UnifiedPush / app `ntfy` + deep link, soit via client SSE intégré dans Flutter.
        3. **Évolution de l'API `openqiarad`** : ajout d'un système de webhooks / `push_url` inspiré du modèle `mobile_app` de Home Assistant.
*   **Publication Play Store non démarrée :** Les étapes de préparation (`applicationId` dédié, `targetSdk = 36`, keystore `.jks`, politique de confidentialité, test fermé 12 testeurs / 14 jours) ont été documentées mais pas encore appliquées au projet.

---

## 4. Prochaines étapes immédiates (TODO priorisé)
1. ~~**Confirmer le lancement Linux Desktop** dans `flutter-dev`~~ — **Fait** (`amixer scontrols` OK avec `Master`/`Capture`, `flutter run -d linux` validé sans crash ; pas besoin de `~/.asoundrc` ni de neutraliser `volume_controller`).
2. ~~**Vérifier les permissions natives** dans `android/app/src/main/AndroidManifest.xml` et `ios/Runner/Info.plist`~~ — **Fait** (`android:usesCleartextTraffic="true"` déplacé sur `<application>` + `android:label="OpenQiara"`, clés `NSLocalNetworkUsageDescription` et `NSAppTransportSecurity/NSAllowsLocalNetworking` ajoutées dans `Info.plist`, et `test/widget_test.dart` corrigé avec 5 tests passants).
3. **Déployer et tester sur le smartphone Android** (`flutter devices` puis `flutter run --release` ou `flutter build apk --release`) connecté au serveur `openqiarad` réel :
   *   Valider la connexion SSE (`/api/v1/events`) et la reconnexion après bascule Wi-Fi / arrière-plan.
   *   Valider l'armement/désarmement, l'ouverture/fermeture du cache objectif et la lecture RTSP/HLS + plein écran.
   *   Valider la lecture/écriture des codes clavier (`/api/v1/kpd/codes`).
4. ~~**Trancher et implémenter les notifications d'alarme**~~ — **Fait** (option retenue : notifications locales `flutter_local_notifications` + Foreground Service Android natif `OpenQiaraMonitorService.kt` maintenant le flux SSE actif en arrière-plan ; alerte urgente sur `triggered` avec nom du capteur, et notifications de changement de mode `disarmed` / `armed_night` / `armed_away`).
5. **Fonctionnalités API restantes (si souhaitées) :** édition des capteurs (`PUT /api/v1/sensors/{id}` : `label`, `night_allowed`, `instant`) et écran d'appairage (`POST /api/v1/sensors/pair`).
6. **Préparation distribution / Store :** remplacer `com.example`, passer `compileSdk` / `targetSdk` à `36`, générer `upload-keystore.jks` + `android/key.properties`, personnaliser l'icône et compiler le `.aab` (`flutter build appbundle --release`).

---

## 5. Extraits de code ou configurations critiques (à vérifier localement)

### Correctif audio ALSA dans le conteneur `flutter-dev` (pour `volume_controller`)
```bash
sudo apt update && sudo apt install -y pipewire-alsa libasound2-plugins alsa-utils
```
Si `amixer scontrols` ne renvoie pas `Simple mixer control 'Master',0` :
```bash
cat << 'EOF' > ~/.asoundrc
pcm.!default {
  type pulse
}
ctl.!default {
  type pulse
}
EOF
```

### Permissions Android (`android/app/src/main/AndroidManifest.xml`)
```xml
<uses-permission android:name="android.permission.INTERNET" />

<application
    ...
    android:label="OpenQiara"
    android:usesCleartextTraffic="true">
```
*(Pour la production, remplacer `usesCleartextTraffic="true"` par un `network_security_config.xml` restreint au réseau local ou passer en HTTPS.)*

### Permissions iOS (`ios/Runner/Info.plist`)
```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Accès requis pour communiquer avec votre centrale OpenQiara et la caméra sur le réseau local.</string>
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
```

### Commandes de build Android de référence (dans `flutter-dev`)
```bash
# Test direct sur téléphone USB en mode autonome
flutter run --release

# APK autonome (ou --split-per-abi pour un fichier plus léger arm64-v8a)
flutter build apk --release

# Bundle pour Google Play Store (après configuration keystore + targetSdk 36)
flutter build appbundle --release
```