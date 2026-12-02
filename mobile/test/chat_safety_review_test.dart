import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/screens/blocks_screen.dart';
import 'package:campus_books/screens/chat_screen.dart';
import 'package:campus_books/screens/conversations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('채팅방에서 거래 후기를 작성하고 신고·차단·나가기를 수행할 수 있다', (tester) async {
    var reviewWritten = false;
    var blockedByMe = false;

    Map<String, dynamic> detailJson() => {
          'id': 10,
          'post': {'id': 1, 'title': '알고리즘 교재', 'status': 'SOLD'},
          'partner': {'id': 9, 'nickname': '판매자킴', 'withdrawn': false},
          'my_role': 'BUYER',
          'last_message': null,
          'unread_count': 0,
          'created_at': '2026-12-01T10:00:00',
          'last_message_at': '2026-12-01T10:00:00',
          'can_send': !blockedByMe,
          'blocked_by_me': blockedByMe,
          'trade': {
            'trade_id': 42,
            'written': reviewWritten,
            'can_write': !reviewWritten,
            'deadline': '2026-12-15T10:00:00',
          },
        };

    final api = FakeApi({
      '/conversations/10': (_) => jsonBody(200, detailJson()),
      '/conversations/10/messages': (_) => jsonBody(200, {'items': [], 'has_more': false}),
      '/conversations/10/offer': (_) => jsonBody(200, {'offer': null, 'can_propose': false, 'original_price': 15000}),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
      '/trades/42/reviews': (_) {
        reviewWritten = true;
        return jsonBody(201, {
          'id': 1,
          'rating': 'GOOD',
          'content': '친절했어요',
          'reviewer_nickname': '나',
          'reviewee_role': 'SELLER',
          'book_title': '알고리즘',
          'created_at': '2026-12-02T10:00:00',
        });
      },
      '/users/9/reports': (_) => jsonBody(201, {'id': 7, 'created_at': '2026-12-02T10:00:00'}),
      '/users/9/block': (_) {
        blockedByMe = true;
        return jsonBody(201, {'user_id': 9, 'is_blocked': true});
      },
      '/conversations/10/leave': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 10),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    // 1) 후기 작성 배지 → 작성 후 완료 배너로 전환
    expect(find.byKey(const Key('review-banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('write-review-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('review-content-input')), '친절했어요');
    await tester.tap(find.byKey(const Key('review-submit-btn')));
    await settle(tester);
    expect(api.sent('/trades/42/reviews').length, 1);
    expect(find.byKey(const Key('review-done-banner')), findsOneWidget);

    // 2) 상대 신고
    await tester.tap(find.byKey(const Key('chat-more-menu')));
    await settle(tester);
    await tester.tap(find.text('상대 신고'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('report-submit-btn')));
    await settle(tester);
    expect(api.sent('/users/9/reports').length, 1);

    // 3) 상대 차단
    await tester.tap(find.byKey(const Key('chat-more-menu')));
    await settle(tester);
    await tester.tap(find.text('상대 차단'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-block-btn')));
    await settle(tester);
    expect(api.sent('/users/9/block').length, 1);
  });

  testWidgets('차단 목록 화면에서 차단을 해제할 수 있다', (tester) async {
    final api = FakeApi({
      '/users/me/blocks': (_) => jsonBody(200, {
            'items': [
              {
                'user': {'id': 9, 'nickname': '차단유저'},
                'created_at': '2026-12-01T10:00:00',
              },
            ],
            'total': 1,
            'page': 1,
            'size': 20,
          }),
      '/users/9/block': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const BlocksScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('차단유저'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unblock-9')));
    await settle(tester);
    expect(api.sent('/users/9/block').length, 1);
    expect(find.text('차단한 사용자가 없습니다.'), findsOneWidget);
  });

  testWidgets('쪽지함 목록에서 삭제 버튼으로 대화방을 삭제(나가기)할 수 있다', (tester) async {
    final api = FakeApi({
      '/conversations': (_) => jsonBody(200, {
            'items': [
              {
                'id': 15,
                'post': {'id': 2, 'title': '컴퓨터구조', 'status': 'ON_SALE'},
                'partner': {'id': 8, 'nickname': '구매자박', 'withdrawn': false},
                'my_role': 'SELLER',
                'last_message': {
                  'content': '구매 가능할까요?',
                  'is_mine': false,
                  'created_at': '2026-12-02T12:00:00',
                  'has_image': false,
                },
                'unread_count': 1,
                'created_at': '2026-12-02T12:00:00',
                'last_message_at': '2026-12-02T12:00:00',
              },
            ],
            'total': 1,
            'page': 1,
            'size': 20,
          }),
      '/conversations/15/leave': (_) => jsonBody(204, {}),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ConversationsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('구매자박'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leave-conv-15')));
    await settle(tester);
    await tester.tap(find.text('쪽지 삭제 (나가기)'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-leave-conv-btn')));
    await settle(tester);

    expect(api.sent('/conversations/15/leave').length, 1);
    expect(find.text('구매자박'), findsNothing);
  });
}
