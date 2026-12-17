import 'dart:convert';
import 'package:dio/dio.dart';
import '../models/app_settings.dart';
import '../models/openqiara_models.dart';

class SseMessage {
  final String event;
  final String data;
  const SseMessage(this.event, this.data);
}

class OpenQiaraClient {
  final AppSettings settings;
  final Dio _dio;

  OpenQiaraClient(this.settings)
      : _dio = Dio(
          BaseOptions(
            baseUrl: settings.normalizedBaseUrl,
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 10),
            headers: {
              'Accept': 'application/json',
              ...buildAuthHeaders(settings.adminPassword),
            },
          ),
        );

  static Map<String, String> buildAuthHeaders(String password) {
    if (password.isEmpty) return {};
    final encoded = base64Encode(utf8.encode('admin:$password'));
    return {'Authorization': 'Basic $encoded'};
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

  /// PUT /api/v1/config/alarm : met à jour le paramètre shutter_follows ("away", "all", "none")
  Future<void> setShutterFollows(String mode) async {
    await _dio.put(
      '/api/v1/config/alarm',
      data: {'shutter_follows': mode},
    );
  }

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

    return _parseSseLines(
      response.data!.stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter()),
    );
  }

  Stream<SseMessage> _parseSseLines(Stream<String> lines) async* {
    String event = '';
    final dataBuffer = StringBuffer();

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
  }

  static String formatDioError(DioException e) {
    final body = e.response?.data;
    if (body is Map && body['error'] != null) {
      return 'HTTP ${e.response?.statusCode ?? "?"} : ${body['error']}';
    }
    return 'HTTP ${e.response?.statusCode ?? "ERR"} : ${e.message ?? e.type.name}';
  }
}