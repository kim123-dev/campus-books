import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../auth/auth_service.dart';

/// SSE `data: {...}` 라인을 파싱하는 상태 유지 파서.
class SseEventParser {
  String _buffer = '';

  /// 새로 도착한 문자열 청크를 누적하고 완성된 JSON 이벤트 목록을 돌려준다.
  List<Map<String, dynamic>> addChunk(String chunk) {
    _buffer += chunk;
    final events = <Map<String, dynamic>>[];
    while (true) {
      final idx = _buffer.indexOf('\n');
      if (idx < 0) break;
      final line = _buffer.substring(0, idx).replaceAll('\r', '');
      _buffer = _buffer.substring(idx + 1);
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty) continue;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map<String, dynamic>) {
          events.add(decoded);
        }
      } catch (_) {
        // 연결 확인이나 깨진 페이로드는 무시
      }
    }
    return events;
  }
}

/// GET /events/stream SSE 스트림 클라이언트.
/// 로그인 상태일 때만 연결을 유지하고, 끊기면 지수 백오프로 재연결한다.
class RealtimeClient {
  RealtimeClient({required this.dio, required this.session}) {
    session.addListener(_onSessionChanged);
  }

  final Dio dio;
  final Session session;

  final _controller = StreamController<Map<String, dynamic>>.broadcast();
  CancelToken? _cancelToken;
  Timer? _reconnectTimer;
  bool _started = false;
  bool _connecting = false;
  bool _connected = false;
  bool _disposed = false;
  int _backoffSeconds = 2;

  Stream<Map<String, dynamic>> get events => _controller.stream;

  /// SSE 스트림이 현재 연결되어 수신 중인지 여부.
  bool get isConnected => _connected;

  /// 첫 구독자가 생겼을 때 연결을 시작한다.
  void start() {
    if (_disposed || _started) return;
    _started = true;
    if (session.signedIn) _connect();
  }

  void _onSessionChanged() {
    if (_disposed || !_started) return;
    if (session.signedIn) {
      _backoffSeconds = 2;
      _connect();
    } else {
      _disconnect();
    }
  }

  Future<void> _connect() async {
    if (_disposed || _connecting || !session.signedIn) return;
    _connecting = true;
    _reconnectTimer?.cancel();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;

    try {
      final response = await dio.get<ResponseBody>(
        '/events/stream',
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: Duration.zero,
          headers: const {'Accept': 'text/event-stream'},
        ),
      );
      final stream = response.data?.stream;
      if (stream == null) return;
      _connected = true;
      _backoffSeconds = 2;
      final parser = SseEventParser();
      await for (final bytes in stream) {
        if (_disposed || cancelToken.isCancelled) break;
        final chunk = utf8.decode(bytes, allowMalformed: true);
        for (final event in parser.addChunk(chunk)) {
          if (!_controller.isClosed) _controller.add(event);
        }
      }
    } catch (_) {
      // 네트워크 끊김·오프라인·테스트 환경에서는 아래 재연결 로직(또는 기존 폴링)에 맡긴다.
    } finally {
      _connected = false;
      _connecting = false;
      if (!_disposed && _started && session.signedIn && !cancelToken.isCancelled) {
        _scheduleReconnect();
      }
    }
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    final delay = Duration(seconds: _backoffSeconds);
    _backoffSeconds = (_backoffSeconds * 2).clamp(2, 30);
    _reconnectTimer = Timer(delay, _connect);
  }

  void _disconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cancelToken?.cancel('signed_out');
    _cancelToken = null;
    _connected = false;
    _connecting = false;
  }

  void dispose() {
    _disposed = true;
    session.removeListener(_onSessionChanged);
    _disconnect();
    _controller.close();
  }
}
