import 'dart:convert';
import 'package:dio/dio.dart';
import '../models/openqiara_models.dart';

class SseMessage {
  final String event;
  final String data;
  const SseMessage(this.event, this.data);
}

class OpenQiaraClient {
  final String baseUrl;
  final String adminPassword;
  final Dio _dio;

  OpenQiaraClient({
    required String baseUrl,
    required this.adminPassword,
  })  : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _dio = Dio(
          BaseOptions(
            baseUrl: baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 10),
            headers: {
              'Accept': 'application/json',
              ...buildAuthHeaders(adminPassword),
            },
          ),
        );

  static Map<String, String> buildAuthHeaders(String password) {
    if (password.isEmpty) return {};
    final encoded = base64Encode(utf8.encode('admin:$password'));
    return {'Authorization': 'Basic $encoded'};
  }

  /// Normalise une adresse locale saisie par l'utilisateur (ex. `192.168.1.50` → `http://192.168.1.50`).
  static String normalizeLocalCameraUrl(String hostOrIp) {
    final trimmed = hostOrIp.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'http://$trimmed';
  }

  /// GET /api/v1/status : vérifie la connectivité et lit l'état du serveur openqiarad
  Future<ServerStatus> fetchStatus() async {
    final res = await _dio.get('/api/v1/status');
    if (res.data is! Map) {
      throw const FormatException('Réponse /api/v1/status invalide.');
    }
    return ServerStatus.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  /// GET /api/v1/alarm : lit l'état courant de l'alarme
  Future<AlarmStatus?> fetchAlarm() async {
    final res = await _dio.get('/api/v1/alarm');
    if (res.data is! Map) return null;
    return AlarmStatus.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<List<Sensor>> fetchSensors() async {
    final res = await _dio.get('/api/v1/sensors');
    if (res.data is! List) return [];
    return (res.data as List)
        .map((e) => Sensor.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// PUT /api/v1/sensors/{id} : met à jour label, night_allowed et/ou instant
  Future<void> updateSensor(
    dynamic sensorId, {
    String? label,
    bool? nightAllowed,
    bool? instant,
  }) async {
    final body = <String, dynamic>{
      if (label != null) 'label': label,
      if (nightAllowed != null) 'night_allowed': nightAllowed,
      if (instant != null) 'instant': instant,
    };
    if (body.isEmpty) return;
    await _dio.put('/api/v1/sensors/$sensorId', data: body);
  }

  /// DELETE /api/v1/sensors/{id} : retire le capteur de la centrale
  Future<void> deleteSensor(dynamic sensorId) async {
    await _dio.delete('/api/v1/sensors/$sensorId');
  }

  Future<void> sendAlarmCommand(AlarmCommand command) async {
    await _dio.post(
      '/api/v1/commands/alarm',
      data: {'action': command.apiValue},
    );
  }

  Future<void> startCameraStream() async {
    await _dio.post('/api/v1/commands/stream/start');
  }

  /// POST /api/v1/commands/shutter : ouvre ou ferme le cache objectif
  Future<bool> setShutter({required bool open}) async {
    final res = await _dio.post(
      '/api/v1/commands/shutter',
      data: {'open': open},
    );
    if (res.data is Map && (res.data as Map)['open'] is bool) {
      return (res.data as Map)['open'] as bool;
    }
    return open;
  }

  /// POST /api/v1/commands/siren/test : lance le son de test discret de la sirène (10 s)
  Future<void> testSiren() async {
    await _dio.post('/api/v1/commands/siren/test');
  }

  /// GET /api/v1/config/alarm : lit la configuration alarme (dont shutter_follows)
  Future<Map<String, dynamic>> fetchAlarmConfig() async {
    final res = await _dio.get('/api/v1/config/alarm');
    if (res.data is Map) {
      return Map<String, dynamic>.from(res.data as Map);
    }
    return {};
  }

  /// PUT /api/v1/config/alarm : modification partielle de la configuration d'alarme / sirène
  Future<void> updateAlarmConfig(Map<String, dynamic> body) async {
    if (body.isEmpty) return;
    await _dio.put('/api/v1/config/alarm', data: body);
  }

  /// PUT /api/v1/config/alarm : met à jour le paramètre shutter_follows ("away", "all", "none")
  Future<void> setShutterFollows(String mode) =>
      updateAlarmConfig({'shutter_follows': mode});

  /// GET /api/v1/config/update : lit l'état des mises à jour automatiques
  Future<bool> fetchAutoUpdate() async {
    final res = await _dio.get('/api/v1/config/update');
    if (res.data is Map) {
      return (res.data as Map)['auto'] == true;
    }
    return false;
  }

  /// PUT /api/v1/config/update : active ou désactive les mises à jour automatiques
  Future<bool> setAutoUpdate(bool auto) async {
    final res = await _dio.put(
      '/api/v1/config/update',
      data: {'auto': auto},
    );
    if (res.data is Map && (res.data as Map)['auto'] is bool) {
      return (res.data as Map)['auto'] as bool;
    }
    return auto;
  }

  /// GET /api/v1/config/web : lit l'état de l'interface web embarquée
  Future<bool> fetchWebEnabled() async {
    final res = await _dio.get('/api/v1/config/web');
    if (res.data is Map) {
      return (res.data as Map)['enabled'] == true;
    }
    return false;
  }

  /// PUT /api/v1/config/web : active ou désactive l'interface web embarquée.
  /// Retourne `true` si le serveur indique `restart_required: true`.
  Future<bool> setWebEnabled(bool enabled) async {
    final res = await _dio.put(
      '/api/v1/config/web',
      data: {'enabled': enabled},
    );
    if (res.data is Map) {
      return (res.data as Map)['restart_required'] == true;
    }
    return false;
  }

  /// GET /api/v1/config/homekit : lit la configuration HomeKit (`pin` masqué)
  Future<Map<String, dynamic>> fetchHomeKitConfig() async {
    final res = await _dio.get('/api/v1/config/homekit');
    if (res.data is Map) {
      return Map<String, dynamic>.from(res.data as Map);
    }
    return {};
  }

  /// PUT /api/v1/config/homekit : active ou désactive HomeKit tout en préservant
  /// les champs existants (`pin` masqué, `name`, `camera`).
  Future<void> setHomeKitEnabled(
    bool enabled, {
    Map<String, dynamic>? currentConfig,
  }) async {
    final payload = <String, dynamic>{
      if (currentConfig != null) ...currentConfig,
      'enabled': enabled,
    };
    await _dio.put('/api/v1/config/homekit', data: payload);
  }

  /// GET /api/v1/config/camera : lit l'orientation de la caméra (`upside_down`)
  Future<bool> fetchCameraUpsideDown() async {
    final res = await _dio.get('/api/v1/config/camera');
    if (res.data is Map) {
      return (res.data as Map)['upside_down'] == true;
    }
    return false;
  }

  /// PUT /api/v1/config/camera : retourne l'image de 180° sur tous les flux
  Future<bool> setCameraUpsideDown(bool upsideDown) async {
    final res = await _dio.put(
      '/api/v1/config/camera',
      data: {'upside_down': upsideDown},
    );
    if (res.data is Map && (res.data as Map)['upside_down'] is bool) {
      return (res.data as Map)['upside_down'] as bool;
    }
    return upsideDown;
  }

  /// GET /api/v1/config/admin : indique si un mot de passe admin est défini sur la caméra
  Future<bool?> fetchAdminPasswordSet() async {
    final res = await _dio.get('/api/v1/config/admin');
    if (res.data is Map && (res.data as Map)['password_set'] is bool) {
      return (res.data as Map)['password_set'] as bool;
    }
    return null;
  }

  /// PUT /api/v1/config/admin : modifie le mot de passe admin de la caméra (8 car. min.)
  Future<void> setAdminPassword(String password) async {
    await _dio.put(
      '/api/v1/config/admin',
      data: {'password': password},
    );
  }

  /// POST /api/v1/commands/reboot : redémarre la caméra
  Future<void> rebootCamera() async {
    await _dio.post('/api/v1/commands/reboot');
  }

  /// GET /api/v1/kpd/codes[?sensor_id=N]
  Future<KpdCodesResponse> fetchKpdCodes({int? sensorId}) async {
    final res = await _dio.get(
      '/api/v1/kpd/codes',
      queryParameters: sensorId != null ? {'sensor_id': sensorId} : null,
    );
    return KpdCodesResponse.fromJson(
      Map<String, dynamic>.from(res.data as Map),
    );
  }

  /// PUT /api/v1/kpd/codes[?sensor_id=N] (remplace la liste complète)
  Future<void> saveKpdCodes(List<KpdCode> codes, {int? sensorId}) async {
    await _dio.put(
      '/api/v1/kpd/codes',
      queryParameters: sensorId != null ? {'sensor_id': sensorId} : null,
      data: {'codes': codes.map((c) => c.toJson()).toList()},
    );
  }

  /// POST /api/v1/sensors/pair : démarre une session d'appairage pour un type (DWS, PIR, SRN, KPD)
  Future<String> startSensorPairing(String type) async {
    final res = await _dio.post(
      '/api/v1/sensors/pair',
      data: {'type': type},
    );
    final data = Map<String, dynamic>.from(res.data as Map);
    return data['session']?.toString() ?? '';
  }

  /// GET /api/v1/sensors/pair/{session} : vérifie l'avancement de l'appairage
  Future<Map<String, dynamic>> pollSensorPairing(String session) async {
    final res = await _dio.get('/api/v1/sensors/pair/$session');
    return Map<String, dynamic>.from(res.data as Map);
  }

  /// DELETE /api/v1/sensors/pair/{session} : annule une session d'appairage
  Future<void> cancelSensorPairing(String session) async {
    await _dio.delete('/api/v1/sensors/pair/$session');
  }

  /// Ouvre le flux SSE GET /api/v1/events et émet des SseMessage décodés
  Future<Stream<SseMessage>> openEventsStream(CancelToken cancelToken) async {
    final response = await _dio.get<ResponseBody>(
      '/api/v1/events',
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: Duration.zero,
        headers: {
          'Accept': 'text/event-stream',
          'Cache-Control': 'no-cache',
        },
      ),
    );

    final byteStream = response.data!.stream
        .handleError(
          (_) {},
          test: (error) =>
              cancelToken.isCancelled ||
              (error is DioException && error.type == DioExceptionType.cancel),
        )
        .cast<List<int>>();

    return _parseSseLines(
      byteStream.transform(utf8.decoder).transform(const LineSplitter()),
      cancelToken: cancelToken,
    );
  }

  Stream<SseMessage> _parseSseLines(
    Stream<String> lines, {
    CancelToken? cancelToken,
  }) async* {
    String event = '';
    final dataBuffer = StringBuffer();

    try {
      await for (final line in lines) {
        if (line.startsWith(':')) {
          // Commentaire serveur (: connected ou ping 30s)
          continue;
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          if (dataBuffer.isNotEmpty) dataBuffer.write('\n');
          dataBuffer.write(line.substring(5).trim());
        } else if (line.isEmpty) {
          if (dataBuffer.isNotEmpty) {
            yield SseMessage(event, dataBuffer.toString());
            event = '';
            dataBuffer.clear();
          }
        }
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel ||
          (cancelToken?.isCancelled ?? false)) {
        return;
      }
      rethrow;
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      rethrow;
    }
  }

  static String formatDioError(DioException e) {
    final body = e.response?.data;
    if (body is Map && body['error'] != null) {
      return 'HTTP ${e.response?.statusCode ?? "?"} : ${body['error']}';
    }
    return 'HTTP ${e.response?.statusCode ?? "ERR"} : ${e.message ?? e.type.name}';
  }
}