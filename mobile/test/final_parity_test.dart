import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/screens/alerts_screen.dart';
import 'package:campus_books/screens/chat_screen.dart';
import 'package:campus_books/screens/me_screen.dart';
import 'package:campus_books/screens/post_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('채팅방에서 직거래 약속을 제안하고 상대 약속을 수락할 수 있다', (tester) async {
    final messages = <Map<String, dynamic>>[
      {
        'id': 1,
        'sender_id': 9,
        'is_mine': false,
        'content': '약속 제안',
        'created_at': '2026-12-02T10:00:00',
        'has_image': false,
        'appointment': {
          'event': 'PROPOSED',
          'id': 3,
          'status': 'PROPOSED',
          'starts_at': '2026-12-10T14:00:00',
          'place_name': '중앙도서관 1층',
          'is_mine': false,
          'is_past': false,
        },
      },
    ];
    final api = FakeApi({
      '/conversations/10': (_) => jsonBody(200, {
            'id': 10,
            'post': {'id': 1, 'title': '자료구조', 'status': 'ON_SALE'},
            'partner': {'id': 9, 'nickname': '판매자', 'withdrawn': false},
            'my_role': 'BUYER',
            'last_message': null,
            'unread_count': 0,
            'created_at': '2026-12-01T10:00:00',
            'last_message_at': '2026-12-01T10:00:00',
            'can_send': true,
            'blocked_by_me': false,
          }),
      '/conversations/10/messages': (_) => jsonBody(200, {'items': messages, 'has_more': false}),
      '/conversations/10/offer': (_) => jsonBody(200, {'offer': null, 'can_propose': false, 'original_price': 10000}),
      '/conversations/10/meeting-places': (_) => jsonBody(200, {'items': []}),
      '/conversations/10/appointments': (_) => jsonBody(201, {
            'id': 2,
            'sender_id': 1,
            'is_mine': true,
            'content': '약속 제안',
            'created_at': '2026-12-02T10:05:00',
            'has_image': false,
            'appointment': {
              'event': 'PROPOSED',
              'id': 4,
              'status': 'PROPOSED',
              'starts_at': '2026-12-11T14:00:00',
              'place_name': '학생회관 앞',
              'is_mine': true,
              'is_past': false,
            },
          }),
      '/appointments/3/accept': (_) => jsonBody(201, {
            'id': 3,
            'sender_id': 1,
            'is_mine': true,
            'content': '약속 수락',
            'created_at': '2026-12-02T10:06:00',
            'has_image': false,
          }),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 10),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.byKey(const Key('appointment-card-3')), findsOneWidget);
    await tester.tap(find.byKey(const Key('appt-accept-3')));
    await settle(tester);
    expect(api.sent('/appointments/3/accept').length, 1);

    await tester.tap(find.byKey(const Key('chat-propose-appointment')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('appt-place-input')), '학생회관 앞');
    await tester.tap(find.byKey(const Key('appt-submit-btn')));
    await settle(tester);
    expect(api.sent('/conversations/10/appointments').length, 1);
  });

  testWidgets('내 정보에서 학교·본인 확인 질문·비밀번호를 변경할 수 있다', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(900, 2600);
    addTearDown(tester.view.reset);

    final session = Session(signedIn: true);
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {
            'id': 1,
            'email': 'u@campus.ac.kr',
            'nickname': '학생',
            'campus_verified': true,
          }),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
      '/schools': (_) => jsonBody(200, {
            'items': [{'id': 2, 'name': '한빛대학교'}],
          }),
      '/users/me/school': (_) => jsonBody(200, {'school': {'id': 2, 'name': '한빛대학교'}}),
      '/auth/security-questions': (_) => jsonBody(200, {
            'items': [{'key': 'SCHOOL_CLUB', 'text': '동아리 이름은?'}],
          }),
      '/users/me/security-question': (_) => jsonBody(200, {
            'id': 1,
            'email': 'u@campus.ac.kr',
            'nickname': '학생',
            'campus_verified': true,
          }),
      '/users/me/password': (_) => jsonBody(200, {'access_token': 'new-tok', 'token_type': 'bearer'}),
      '/auth/logout': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: session,
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    // 1) 학교 변경
    await tester.tap(find.byKey(const Key('edit-school-btn')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('school-save-btn')));
    await settle(tester);
    expect(api.sent('/users/me/school').where((r) => r.method == 'PUT').length, 1);

    // 2) 본인 확인 질문 변경
    await tester.tap(find.byKey(const Key('edit-question-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('sq-answer-input')), '밴드부');
    await tester.enterText(find.byKey(const Key('sq-password-input')), 'oldpass123');
    await tester.tap(find.byKey(const Key('sq-save-btn')));
    await settle(tester);
    expect(api.sent('/users/me/security-question').length, 1);

    // 3) 비밀번호 변경 → 로그아웃
    await tester.tap(find.byKey(const Key('edit-password-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('pw-current-input')), 'oldpass123');
    await tester.enterText(find.byKey(const Key('pw-new-input')), 'NewPass1234!');
    await tester.enterText(find.byKey(const Key('pw-confirm-input')), 'NewPass1234!');
    await tester.tap(find.byKey(const Key('pw-save-btn')));
    await settle(tester);
    expect(api.sent('/users/me/password').length, 1);
    expect(session.signedIn, isFalse);
  });

  testWidgets('판매글 상세 신고와 알림 모두 읽음 버튼이 동작한다', (tester) async {
    final api = FakeApi({
      '/posts/5': (_) => jsonBody(200, {
            'id': 5,
            'title': '수상한 글',
            'book_title': '교재',
            'course_name': null,
            'condition': 'GOOD',
            'price': 5000,
            'description': '설명',
            'status': 'ON_SALE',
            'seller': {'id': 9, 'nickname': '남의계정'},
            'school': null,
            'thumbnail_url': null,
            'created_at': '2026-12-01T10:00:00',
            'open_chat_url': null,
            'images': [],
          }),
      '/users/me': (_) => jsonBody(200, {'id': 1, 'nickname': '나', 'email': 'me@a.ac.kr'}),
      '/posts/5/reports': (_) => jsonBody(201, {'id': 1, 'created_at': '2026-12-02T10:00:00'}),
      '/notifications': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 50}),
      '/notifications/reviews': (_) => jsonBody(200, {'items': [], 'total': 0}),
      '/notifications/read-all': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const PostDetailScreen(postId: 5),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.byKey(const Key('report-post-btn')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('report-submit-btn')));
    await settle(tester);
    expect(api.sent('/posts/5/reports').length, 1);

    await tester.pumpWidget(appWith(
      api,
      const AlertsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.byKey(const Key('alerts-read-all')));
    await settle(tester);
    expect(api.sent('/notifications/read-all').length, 1);
  });

  testWidgets('내 정보에 매너 학점이 표시되고 알림 화면에 오늘의 약속 알림이 표시된다', (tester) async {
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {
            'id': 1,
            'email': 'u@campus.ac.kr',
            'nickname': '김철홍',
            'created_at': '2026-11-10T00:00:00',
            'campus_verified': true,
          }),
      '/users/1': (_) => jsonBody(200, {
            'id': 1,
            'nickname': '김철홍',
            'manner': {'gpa': 3.7, 'grade': 'B+', 'good': 2, 'bad': 0, 'total': 2},
          }),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
      '/notifications': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 50}),
      '/notifications/reviews': (_) => jsonBody(200, {'items': [], 'total': 0}),
      '/users/me/appointment-reminders': (_) => jsonBody(200, {
            'items': [
              {
                'appointment_id': 7,
                'conversation_id': 10,
                'partner_nickname': '판매자',
                'post_title': '자료구조',
                'starts_at': '2026-12-03T14:00:00',
                'place_name': '중앙도서관 1층',
              },
            ],
            'total': 1,
          }),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);
    expect(find.textContaining('매너 학점: 3.7 / 4.5 (B+) · 좋아요 2 · 아쉬워요 0'), findsOneWidget);

    await tester.pumpWidget(appWith(
      api,
      const AlertsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);
    expect(find.byKey(const Key('alert-appt-10')), findsOneWidget);
    expect(find.textContaining('중앙도서관 1층'), findsOneWidget);
  });
}
