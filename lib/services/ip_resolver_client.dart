import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

/// Utilitaire d'identifiant OpenQiara, de construction d'URLs et de détection
/// autonome de l'adresse IPv4 publique (AWS -> Cloudflare -> ipify).
class IpResolverClient {
  static const List<String> publicIpEndpoints = [
    'https://checkip.amazonaws.com',
    'https://ipv4.icanhazip.com',
    'https://api.ipify.org',
  ];
  static const String openQiaraScheme = 'http';
  static const int openQiaraPort = 8353;

  static final RegExp _dashedIdPattern = RegExp(
    r'^[0-9a-fA-F]{4}(-[0-9a-fA-F]{4}){7}$',
  );
  static final RegExp _compactHexPattern = RegExp(r'^[0-9a-fA-F]{32}$');

  Dio? _dio;

  IpResolverClient({Dio? dio}) : _dio = dio;

  Dio _getDio() {
    return _dio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 3),
        responseType: ResponseType.plain,
      ),
    );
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

  /// Vérifie qu'une chaîne correspond à une adresse IPv4 valide.
  static bool isValidIpv4Address(String raw) {
    final host = extractCleanHost(raw);
    if (host.isEmpty) return false;
    final addr = InternetAddress.tryParse(host);
    return addr != null && addr.type == InternetAddressType.IPv4;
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

  /// Construit l'URL extérieure de la caméra sur le port attribué (8353 par défaut) :
  /// `http://<IP ou DOMAINE>:<port>`.
  static String buildExternalCameraBaseUrl(
    String ipOrDomain, {
    int port = openQiaraPort,
  }) {
    final host = extractCleanHost(ipOrDomain);
    return buildOpenQiaraBaseUrl(host, port: port);
  }

  /// Détecte l'adresse IPv4 publique du réseau courant en interrogeant en cascade
  /// AWS (`checkip.amazonaws.com`), Cloudflare (`ipv4.icanhazip.com`) et ipify (`api.ipify.org`).
  Future<String> fetchPublicIpv4({
    List<String> endpoints = publicIpEndpoints,
  }) async {
    final dio = _getDio();
    Object? lastError;

    for (final endpoint in endpoints) {
      try {
        final res = await dio.get<String>(
          endpoint,
          options: Options(
            responseType: ResponseType.plain,
            sendTimeout: const Duration(seconds: 3),
            receiveTimeout: const Duration(seconds: 3),
          ),
        );
        final candidate = (res.data ?? '').trim();
        if (isValidIpv4Address(candidate)) {
          return candidate;
        }
      } catch (e) {
        lastError = e;
      }
    }

    if (lastError != null) {
      throw FormatException(
        'Impossible de déterminer l\'IP publique (${formatError(lastError)}).',
      );
    }
    throw const FormatException(
      'Impossible de déterminer l\'IP publique (aucune IPv4 valide retournée).',
    );
  }

  static String formatError(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      return 'HTTP ${code ?? "ERR"} : ${error.message ?? error.type.name}';
    }
    if (error is FormatException) {
      return error.message;
    }
    return error.toString();
  }
}
