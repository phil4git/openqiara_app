# GEMINI.md — Contexte et règles permanentes du projet OpenQiara

## 1. Objectif de l'application
Application client mobile et desktop développée en **Flutter** permettant de piloter et superviser une centrale d'alarme **OpenQiara** (`openqiarad`) :
*   Afficher en temps réel l'état du serveur, de l'alarme (`disarmed`, `armed_away`, `armed_night`, `arming`, `pending`, `triggered`) et des capteurs.
*   Armer (Absent / Nuit) et désarmer l'alarme.
*   Visionner le flux vidéo de la caméra en **RTSP** ou en **HLS natif** (`/stream/HLS_TEST.m3u8`), y compris en plein écran, et contrôler le cache objectif (*shutter*).
*   Gérer les codes du ou des claviers physiques (**KPD**).

**Plateformes cibles :**
*   **Android** (cible principale, distribution par APK local ou Google Play Store `.aab`).
*   **iOS** (compatibilité prévue dès la conception ; compilation ultérieure via macOS/Xcode en CI cloud type Codemagic/GitHub Actions ou sur un Mac dédié).
*   **Linux Desktop** (utilisé pour le prototypage et les tests rapides sur le poste de développement).

---

## 2. Stack et environnement

### Stack Flutter / Dart
*   **SDK Dart :** `>=3.4.0 <4.0.0` (branche Flutter `stable`).
*   **Gestion d'état :** `flutter_riverpod: ^2.6.1` (`Notifier` / `AsyncNotifier`, **sans** génération de code `build_runner`).
*   **Packages clés (`pubspec.yaml`) :**
    *   `dio: ^5.7.0` — Requêtes REST HTTP Basic et lecture du flux SSE (`ResponseType.stream`).
    *   `flutter_secure_storage: ^9.2.2` — Stockage chiffré des paramètres et du mot de passe `admin` (EncryptedSharedPreferences sur Android, Keychain `first_unlock` sur iOS, `libsecret` sur Linux).
    *   `media_kit: ^1.1.11`, `media_kit_video: ^1.2.5`, `media_kit_libs_video: ^1.0.5` — Lecteur vidéo basé sur `libmpv` compatible RTSP et HLS sur Android, iOS et Linux.
    *   `flutter_lints: ^5.0.0` (`dev_dependencies`).

### Environnement de développement et de build
*   **Machine hôte :** PC sous Ubuntu (`HAL-LIN`), projet situé dans `~/Downloads/openqiara_app` (monté dans `/run/host/home/phil/Downloads/openqiara_app` côté conteneur).
*   **Isolation obligatoire :** Conteneur **Distrobox** nommé `flutter-dev` (image `ubuntu:24.04`, `--home ~/dev-envs/flutter-home`) tournant sur **Podman** (mode *rootless*, sans Docker) afin de ne pas polluer le système Ubuntu hôte.
*   **SDKs installés dans le conteneur :**
    *   Flutter cloné via Git dans `~/sdks/flutter` (pas de paquet Snap).
    *   Android Command-Line Tools dans `~/sdks/android` (`ANDROID_HOME`), sans Android Studio complet, avec `openjdk-17-jdk`.
    *   Dépendances Linux Desktop dans le conteneur : `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `mpv`, `libmpv-dev`, `libsecret-1-dev`, `libjsoncpp-dev`.
    *   Règles USB côté hôte Ubuntu pour `adb` : `android-sdk-platform-tools-common`.
*   **IDE :** VS Code (connecté à Google Antigravity) avec les extensions `Dart-Code.flutter` et `Dart-Code.dart-code`.

---

## 3. Architecture et conventions

### Arborescence (`lib/`)
```text
lib/
├── main.dart                     # Point d'entrée, MediaKit.ensureInitialized(), ProviderScope
├── models/
│   ├── app_settings.dart         # Modèle de configuration (baseUrl, adminPassword, streamUrl)
│   └── openqiara_models.dart     # Enums et modèles typés (ServerStatus, AlarmStatus, Sensor, KpdCode, KpdCodesResponse)
├── services/
│   ├── settings_storage.dart     # Persistance via flutter_secure_storage
│   └── openqiara_client.dart     # Client Dio (HTTP Basic, endpoints REST, parseur SSE)
├── providers/
│   └── app_providers.dart        # settingsProvider + openQiaraProvider (état global, reconnexion SSE)
└── ui/
    ├── dashboard_screen.dart     # Écran principal (Alarme, Caméra, Capteurs, cycle de vie)
    ├── fullscreen_camera_screen.dart # Lecteur vidéo plein écran (paysage immersif mobile)
    ├── keypad_codes_screen.dart  # Gestion des codes clavier KPD
    └── settings_screen.dart      # Formulaire de configuration
```

### Règles d'interface et patterns retenus
*   **UI :** Material 3 (`useMaterial3: true`), `ThemeMode.system` (clair/sombre automatique), palette `ColorScheme.fromSeed(seedColor: Colors.blueGrey)`.
*   **Réactivité Riverpod :** `openQiaraProvider` observe (`ref.watch`) `settingsProvider` ; toute sauvegarde dans `SettingsScreen` ferme l'ancienne session (`_teardown`) et reconnecte automatiquement.
*   **Cycle de vie mobile :** `DashboardScreen` implémente `WidgetsBindingObserver` pour suspendre le flux SSE (`pauseForBackground`) et mettre la vidéo en pause en arrière-plan, puis resynchroniser (`resumeFromBackground`) au retour au premier plan.
*   **Plein écran vidéo :** Réutilisation du même `VideoController` dans `FullscreenCameraScreen` pour ne pas couper ni reconnecter le flux RTSP/HLS lors de la bascule.

### Contraintes strictes de l'API OpenQiara (`docs/api.md`)
Source de référence : `https://github.com/Caligone/openqiara/blob/master/docs/api.md`
*   **Préfixe obligatoire :** Toutes les routes sont sous `/api/v1` (les anciennes routes non versionnées répondent `410 Gone`, les routes inconnues `404`). Port `:80` par défaut, corps de requête limité à 64 Kio (caméra 128 Mo de RAM sans swap).
*   **Authentification :** **HTTP Basic** avec utilisateur fixe `admin` (si aucun mot de passe n'est défini côté serveur, l'API est ouverte).
*   **Commandes vs Ressources :**
    *   `POST /api/v1/commands/alarm` (`{"action": "arm_away" | "arm_night" | "disarm"}`) renvoie un `200` **optimiste** (notamment en mode `alarmo` via MQTT). Ne jamais considérer ce `200` comme l'état final : toujours se baser sur le flux SSE ou `GET /api/v1/alarm`.
    *   `POST /api/v1/commands/stream/start` ouvre le cache objectif et relance HLS. Sans ouverture du cache, `/stream/HLS_TEST.m3u8` renvoie `503` après 10 s.
    *   `POST /api/v1/commands/shutter` (`{"open": true|false}`) contrôle manuellement le cache objectif.
*   **Temps réel SSE (`GET /api/v1/events`) :**
    *   Flux `text/event-stream` (`receiveTimeout: Duration.zero`) émettant `status`, `alarm`, `sensor`, `sensors`, avec commentaires `: connected` et ping toutes les 30 s.
    *   Le serveur rejoue le dernier événement de chaque type dès la connexion (inutile de faire du polling).
    *   Reconnexion automatique par *exponential backoff* (1s, 2s, 4s, 8s, 16s, max 30s).
*   **Codes clavier (`GET/PUT /api/v1/kpd/codes[?sensor_id=N]`) :**
    *   `PUT` remplace la liste complète (relire, modifier, renvoyer) ; les codes partent au prochain réveil du clavier.
    *   Contraintes : exactement 4 chiffres, sans doublon, 10 codes max. `404` si aucun clavier, `409` si plusieurs claviers sans `sensor_id`.
    *   Sécurité : `GET` renvoie les codes en clair → les masquer par défaut dans l'UI (`••••`) et ne jamais exposer l'API OpenQiara directement sur Internet.
*   **Réseau & Vidéo :**
    *   Forcer `rtsp-transport=tcp` sur `NativePlayer` lorsque l'URL commence par `rtsp://`.
    *   Transmettre les en-têtes Basic Auth à `Media(...)` pour les flux `http`/`https` (HLS).
    *   Autoriser le trafic local non chiffré (`usesCleartextTraffic` / `network_security_config.xml` sur Android ; `NSLocalNetworkUsageDescription` et `NSAllowsLocalNetworking` dans `ios/Runner/Info.plist`).

---

## 4. Décisions d'architecture validées (et options écartées)
*   **Flutter retenu — Kotlin/Jetpack Compose écarté :** La compatibilité iOS est souhaitée et le prototypage en fenêtre Linux Desktop est plus direct en Flutter. Ne pas proposer de migration vers Kotlin natif ou Compose Multiplatform.
*   **Flutter retenu — Rust (Tauri 2.0 / Slint / Dioxus / `flutter_rust_bridge`) écarté :** Les WebViews de Tauri ne lisent pas le RTSP nativement (imposerait un relais WebRTC/HLS), et les frameworks 100 % Rust n'ont pas de lecteur RTSP mobile prêt à l'emploi.
*   **Distrobox + Podman retenu — VM dédiée (KVM/VirtualBox) et Docker écartés :** Une VM alourdit la RAM, complique le *nested KVM* / *USB passthrough* et l'accélération vidéo RTSP. Docker n'est pas nécessaire puisque Podman fonctionne en *rootless*. Ne pas proposer de migrer l'environnement vers une VM ou Snap.
*   **`media_kit` retenu — `flutter_vlc_player` écarté :** `media_kit` (`libmpv`) offre un meilleur support multiplateforme (Android, iOS, Linux Desktop) et une faible latence RTSP/HLS.
*   **Riverpod sans `build_runner` retenu :** Choisi pour éviter la lourdeur de génération de code.