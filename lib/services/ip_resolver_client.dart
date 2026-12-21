import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';

/// Client d'interrogation du service d'annuaire IP OpenQiara (`https://15.236.93.108:6328`)
/// validé par le certificat racine interne embarqué (`assets/certs/root.crt`).
class IpResolverClient {
  static const String directoryHost = '15.236.93.108';
  static const String directoryBaseUrl = 'https://$directoryHost:6328';
  static const String rootCertAssetPath = 'assets/certs/root.crt';
  static const String openQiaraScheme = 'http';
  static const int openQiaraPort = 8353;

  static final RegExp _dashedIdPattern = RegExp(
    r'^[0-9a-fA-F]{4}(-[0-9a-fA-F]{4}){7}$',
  );
  static final RegExp _compactHexPattern = RegExp(r'^[0-9a-fA-F]{32}$');

  Dio? _dio;
  Future<Dio>? _dioFuture;

  IpResolverClient({Dio? dio}) : _dio = dio;

  Future<Dio> _getDio() {
    if (_dio != null) return Future.value(_dio!);
    return _dioFuture ??= _createPinnedDio();
  }

  Future<Dio> _createPinnedDio() async {
    final certData = await rootBundle.load(rootCertAssetPath);
    final securityContext = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(certData.buffer.asUint8List());

    final dio = Dio(
      BaseOptions(
        baseUrl: directoryBaseUrl,
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 10),
        headers: const {'Accept': 'application/json'},
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient(context: securityContext),
    );
    _dio = dio;
    return dio;
  }

  /// Vérifie le format `XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`
  /// (32 caractères hexadécimaux en 8 blocs de 4, ou 32 caractères hexadécimaux contigus).
  static bool isValidServerId(String raw) {
    final trimmed = raw.trim();
    return _dashedIdPattern.hasMatch(trimmed) ||
        _compactHexPattern.hasMatch(trimmed);
  }

  /// Formate 32 caractères hexadécimaux en 8 blocs de 4 minuscules séparés par `-`.
  static String formatHexAsServerId(String hex32) {
    final clean = hex32.toLowerCase();
    final blocks = <String>[];
    for (var i = 0; i < clean.length; i += 4) {
      blocks.add(clean.substring(i, i + 4));
    }
    return blocks.join('-');
  }

  /// Normalise un identifiant en minuscules `xxxx-xxxx-xxxx-xxxx-xxxx-xxxx-xxxx-xxxx`.
  static String normalizeServerId(String raw) {
    final trimmed = raw.trim();
    final compact = trimmed.replaceAll('-', '');
    if (_compactHexPattern.hasMatch(compact)) {
      return formatHexAsServerId(compact);
    }
    return trimmed.toLowerCase();
  }

  static const Map<String, int> _asciiControlNames = {
    'NUL': 0x00, 'SOH': 0x01, 'STX': 0x02, 'ETX': 0x03,
    'EOT': 0x04, 'ENQ': 0x05, 'ACK': 0x06, 'BEL': 0x07,
    'BS': 0x08, 'HT': 0x09, 'LF': 0x0A, 'VT': 0x0B,
    'FF': 0x0C, 'CR': 0x0D, 'SO': 0x0E, 'SI': 0x0F,
    'DLE': 0x10, 'DC1': 0x11, 'DC2': 0x12, 'DC3': 0x13,
    'DC4': 0x14, 'NAK': 0x15, 'SYN': 0x16, 'ETB': 0x17,
    'CAN': 0x18, 'EM': 0x19, 'SUB': 0x1A, 'ESC': 0x1B,
    'FS': 0x1C, 'GS': 0x1D, 'RS': 0x1E, 'US': 0x1F,
    'DEL': 0x7F,
  };

  static final RegExp _escapedTokenPattern = RegExp(
    r'^<(?:U\+([0-9a-fA-F]{1,2})|([A-Z0-9]{2,3}))>',
  );

  /// Convertit une chaîne (caractères ISO-8859-1 et/ou jetons `<U+XX>`, `<BS>`, `<ENQ>`, etc.)
  /// en liste d'octets (`0x00..0xFF`). Retourne `null` si un caractère dépasse `0xFF`.
  static List<int>? decodeTextToBytes(String raw) {
    final bytes = <int>[];
    var i = 0;
    while (i < raw.length) {
      if (raw.codeUnitAt(i) == 0x3C /* '<' */) {
        final match = _escapedTokenPattern.firstMatch(raw.substring(i));
        if (match != null) {
          final hexGroup = match.group(1);
          final ctrlGroup = match.group(2);
          if (hexGroup != null) {
            bytes.add(int.parse(hexGroup, radix: 16));
            i += match.end;
            continue;
          }
          if (ctrlGroup != null && _asciiControlNames.containsKey(ctrlGroup)) {
            bytes.add(_asciiControlNames[ctrlGroup]!);
            i += match.end;
            continue;
          }
        }
      }
      final unit = raw.codeUnitAt(i);
      if (unit < 0 || unit > 0xFF) return null;
      bytes.add(unit);
      i++;
    }
    return bytes;
  }

  /// Convertit chaque caractère (code unit 0x00..0xFF, ex. `"\ÿ"` → `"5cff"`)
  /// ou jeton `<U+XX>` / `<BS>` en sa représentation hexadécimale sur 2 chiffres.
  /// Retourne `null` si la chaîne contient un caractère hors plage 0x00..0xFF.
  static String? encodeCharsToHex(String raw) {
    final bytes = decodeTextToBytes(raw);
    if (bytes == null) return null;
    return encodeBytesToHex(bytes);
  }

  /// Convertit une séquence d'octets en chaîne hexadécimale minuscule (2 chiffres par octet).
  static String encodeBytesToHex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write((b & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Décode un identifiant serveur OpenQiara (8 blocs de 4 hex = 16 octets) depuis un QR code.
  ///
  /// Prend en charge :
  /// 1. Un QR code contenant déjà l'identifiant hexadécimal (`0123-4567-...` ou 32 hex).
  /// 2. Un QR code binaire de 16 ou 32 octets bruts (`rawBytes`), en extrayant les 16 premiers octets
  ///    (format de l'étiquette caméra Qiara : 16 octets ID + 16 octets complémentaires).
  /// 3. Une chaîne de 16 ou 32 octets en caractères ISO-8859-1 / jetons `<U+XX>` (`rawValue`).
  static String? decodeServerIdFromQr({
    Uint8List? rawBytes,
    String? rawValue,
  }) {
    if (rawValue != null && isValidServerId(rawValue)) {
      return normalizeServerId(rawValue);
    }

    if (rawBytes != null && (rawBytes.length == 16 || rawBytes.length == 32)) {
      return formatHexAsServerId(encodeBytesToHex(rawBytes.sublist(0, 16)));
    }

    if (rawValue != null) {
      final decoded = decodeTextToBytes(rawValue);
      if (decoded != null && (decoded.length == 16 || decoded.length == 32)) {
        return formatHexAsServerId(encodeBytesToHex(decoded.sublist(0, 16)));
      }
    }

    return null;
  }

  /// Construit l'URL de base du serveur OpenQiara à partir de l'IP résolue
  /// (`http://<ip>:8353` par défaut, ou `http://[<ipv6>]:8353` pour IPv6).
  static String buildOpenQiaraBaseUrl(
    String ip, {
    String scheme = openQiaraScheme,
    int port = openQiaraPort,
  }) {
    final trimmed = ip.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed.replaceAll(RegExp(r'/+$'), '');
    }
    final isIpv6 = trimmed.contains(':') && !trimmed.startsWith('[');
    final host = isIpv6 ? '[$trimmed]' : trimmed;
    final isDefaultPort =
        (scheme == 'http' && port == 80) || (scheme == 'https' && port == 443);
    return isDefaultPort ? '$scheme://$host' : '$scheme://$host:$port';
  }

  /// Nettoie une IP ou un nom d'hôte saisi manuellement (retire schéma, chemin et port éventuel).
  static String extractCleanHost(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.host.isNotEmpty) {
        return uri.host;
      }
    }
    final withoutSlash = trimmed.split('/').first.trim();
    // Si IPv6 sans crochets (plusieurs ':'), retourne tel quel
    if (InternetAddress.tryParse(withoutSlash) != null) {
      return withoutSlash;
    }
    final uri = Uri.tryParse('http://$withoutSlash');
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return withoutSlash;
  }

  /// Vérifie qu'une chaîne correspond à une adresse IPv4 ou IPv6 valide.
  static bool isValidIpAddress(String raw) {
    final host = extractCleanHost(raw);
    return host.isNotEmpty && InternetAddress.tryParse(host) != null;
  }

  /// Vérifie qu'une chaîne correspond à un nom de domaine valide (ex. `maison.exemple.fr`).
  static bool isValidDomainName(String raw) {
    final host = extractCleanHost(raw);
    if (host.isEmpty || host.contains(RegExp(r'\s'))) return false;
    if (InternetAddress.tryParse(host) != null) return false;
    return RegExp(
      r'^(?=.{1,253}$)(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$',
    ).hasMatch(host);
  }

  /// Construit l'URL locale de la caméra sur le port 80 : `http://<IP LOCALE>`.
  static String buildLocalCameraBaseUrl(String localIpOrHost) {
    final host = extractCleanHost(localIpOrHost);
    return buildOpenQiaraBaseUrl(host, port: 80);
  }

  /// Construit l'URL extérieure de la caméra sur le port 8353 : `http://<IP ou DOMAINE>:8353`.
  static String buildExternalCameraBaseUrl(String ipOrDomain) {
    final host = extractCleanHost(ipOrDomain);
    return buildOpenQiaraBaseUrl(host, port: openQiaraPort);
  }

  /// Déclare l'identifiant auprès du service ID-IP-OQ (`POST /api/associate`)
  /// via son IP fixe (`https://15.236.93.108:6328`) en mode automatique
  /// (l'API enregistre l'IP publique de l'appelant).
  /// Retourne l'adresse IP enregistrée par l'API.
  Future<String> associateServerId(String serverId) async {
    final normalized = normalizeServerId(serverId);
    if (!isValidServerId(normalized)) {
      throw const FormatException(
        'Identifiant serveur invalide (32 caractères hexadécimaux attendus).',
      );
    }

    final dio = await _getDio();
    final res = await dio.post(
      '/api/associate',
      data: {'id': normalized},
      options: Options(contentType: Headers.jsonContentType),
    );
    if (res.data is! Map) {
      throw const FormatException(
        'Réponse invalide du service d\'association ID-IP.',
      );
    }
    final data = res.data as Map;
    final status = data['status']?.toString().toLowerCase();
    if (status != null && status != 'ok') {
      throw FormatException(
        'Échec de l\'association ID-IP (statut : $status).',
      );
    }
    return data['ip']?.toString().trim() ?? '';
  }

  /// Interroge `GET /api/ip/{identifier}` et retourne l'adresse IP associée.
  Future<String> resolveIp(String serverId) async {
    final normalized = normalizeServerId(serverId);
    if (!isValidServerId(normalized)) {
      throw const FormatException(
        'Identifiant serveur invalide (32 caractères hexadécimaux attendus).',
      );
    }

    final dio = await _getDio();
    final res = await dio.get('/api/ip/${Uri.encodeComponent(normalized)}');
    if (res.data is! Map) {
      throw const FormatException(
        'Réponse invalide du service de résolution IP.',
      );
    }
    final ip = (res.data as Map)['ip']?.toString().trim() ?? '';
    if (ip.isEmpty) {
      throw const FormatException(
        'Aucune adresse IP retournée pour cet identifiant.',
      );
    }
    return ip;
  }

  /// Résout l'identifiant et retourne l'URL complète `http://<ip>:8353`.
  Future<String> resolveBaseUrl(String serverId) async {
    final ip = await resolveIp(serverId);
    return buildOpenQiaraBaseUrl(ip);
  }

  static String formatError(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 400) {
        return 'Identifiant OpenQiara invalide (HTTP 400).';
      }
      if (code == 404) {
        return 'Identifiant OpenQiara inconnu dans l\'annuaire (HTTP 404).';
      }
      if (code == 422) {
        return 'Format de requête invalide pour l\'annuaire IP (HTTP 422).';
      }
      final body = error.response?.data;
      if (body is Map && body['detail'] != null) {
        return 'Annuaire IP HTTP ${code ?? "?"} : ${body['detail']}';
      }
      return 'Annuaire IP HTTP ${code ?? "ERR"} : ${error.message ?? error.type.name}';
    }
    return error.toString();
  }
}
