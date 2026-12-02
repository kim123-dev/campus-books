import 'package:campus_books/chat/realtime_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('SseEventParser는 청크로 쪼개진 data 라인과 ping 주석을 안전하게 파싱한다', () {
    final parser = SseEventParser();

    // 주석(ping)과 반쯤 도착한 data 라인
    expect(parser.addChunk(': ping\n\nevent: connected\ndata: {"ok":'), isEmpty);

    // 나머지 조각 + 새 메시지 이벤트
    final events = parser.addChunk('true}\n\ndata: {"type":"message","conversation_id":7}\n\n');
    expect(events.length, 2);
    expect(events[0]['ok'], true);
    expect(events[1]['type'], 'message');
    expect(events[1]['conversation_id'], 7);

    // 깨진 JSON은 예외 없이 무시한다.
    expect(parser.addChunk('data: {broken\n\n'), isEmpty);
  });
}
