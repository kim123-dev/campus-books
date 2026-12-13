import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/screens/chat_screen.dart';
import 'package:campus_books/screens/conversations_screen.dart';
import 'package:campus_books/screens/post_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

Map<String, dynamic> _conversation({
  int id = 1,
  int unreadCount = 2,
  bool canSend = true,
}) =>
    {
      'id': id,
      'post': {'id': 5, 'title': '운영체제 공룡책', 'status': 'ON_SALE'},
      'partner': {'id': 2, 'nickname': '김철홍', 'withdrawn': false},
      'my_role': 'BUYER',
      'last_message': {
        'content': '내일 공학관 앞에서 뵐게요',
        'is_mine': false,
        'created_at': '2026-12-02T10:15:00Z',
        'has_image': false,
      },
      'unread_count': unreadCount,
      'created_at': '2026-12-02T10:00:00Z',
      'last_message_at': '2026-12-02T10:15:00Z',
      'can_send': canSend,
      'blocked_by_me': false,
    };

Map<String, dynamic> _message({
  required int id,
  required bool isMine,
  required String content,
}) =>
    {
      'id': id,
      'sender_id': isMine ? 1 : 2,
      'is_mine': isMine,
      'content': content,
      'created_at': '2026-12-02T10:10:00Z',
      'read_at': null,
      'has_image': false,
    };

void main() {
  testWidgets('쪽지함에 대화방 목록과 안 읽은 수가 표시된다', (tester) async {
    final api = FakeApi({
      '/conversations': (_) => jsonBody(200, {
            'items': [_conversation(id: 1, unreadCount: 3)],
            'total': 1,
            'page': 1,
            'size': 20,
          }),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 3}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ConversationsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('김철홍'), findsOneWidget);
    expect(find.text('판매 중'), findsOneWidget);
    expect(find.text('운영체제 공룡책'), findsOneWidget);
    expect(find.text('내일 공학관 앞에서 뵐게요'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('쪽지함이 비어 있으면 빈 화면 안내를 보여준다', (tester) async {
    final api = FakeApi({
      '/conversations': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ConversationsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('아직 주고받은 쪽지가 없습니다'), findsOneWidget);
  });

  testWidgets('채팅방에서 메시지 목록을 보고 새 메시지를 보낼 수 있다', (tester) async {
    final api = FakeApi({
      '/conversations/1': (_) => jsonBody(200, _conversation(id: 1)),
      '/conversations/1/messages': (options) {
        if (options.method == 'POST') {
          final text = (options.data as Map)['content'] as String;
          return jsonBody(201, _message(id: 11, isMine: true, content: text));
        }
        if (options.queryParameters['before_id'] == 10) {
          return jsonBody(200, {
            'items': [_message(id: 9, isMine: false, content: '이전 메시지입니다')],
            'has_more': false,
          });
        }
        return jsonBody(200, {
          'items': [_message(id: 10, isMine: false, content: '안녕하세요!')],
          'has_more': true,
        });
      },
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 1),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('김철홍'), findsOneWidget);
    expect(find.text('안녕하세요!'), findsOneWidget);
    expect(find.text('이전 메시지 보기'), findsOneWidget);

    // 이전 메시지 더 불러오기
    await tester.tap(find.text('이전 메시지 보기'));
    await settle(tester);
    expect(find.text('이전 메시지입니다'), findsOneWidget);

    // 새 메시지 전송
    await tester.enterText(find.byKey(const Key('chat-input')), '네, 내일 봐요!');
    await tester.tap(find.byKey(const Key('chat-send')));
    await settle(tester);
    expect(find.text('네, 내일 봐요!'), findsOneWidget);
  });

  testWidgets('차단된 대화방에서는 입력창 대신 안내 문구를 보여준다', (tester) async {
    final api = FakeApi({
      '/conversations/1': (_) => jsonBody(200, _conversation(id: 1, canSend: false)),
      '/conversations/1/messages': (_) => jsonBody(200, {'items': [], 'has_more': false}),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 1),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('이 사용자에게는 쪽지를 보낼 수 없습니다.'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
  });

  testWidgets('글 상세에서 쪽지 보내기를 누르면 대화 시작 API를 호출한다', (tester) async {
    final api = FakeApi({
      '/posts/5': (_) => jsonBody(200, {
            'id': 5,
            'title': '자료구조 팝니다',
            'book_title': 'C로 배우는 자료구조',
            'course_name': '자료구조',
            'condition': 'GOOD',
            'price': 15000,
            'description': '깨끗해요',
            'status': 'ON_SALE',
            'seller': {'id': 7, 'nickname': '판매자'},
            'school': {'id': 1, 'name': '한빛대학교'},
            'thumbnail_url': null,
            'created_at': '2026-11-17T10:00:00',
            'open_chat_url': null,
            'images': [],
          }),
      '/users/me': (_) => jsonBody(200, {'id': 1, 'nickname': '구매자', 'email': 'buyer@campus.ac.kr'}),
      '/posts/5/conversations': (_) => jsonBody(201, _conversation(id: 42)),
    });

    await tester.pumpWidget(appWith(
      api,
      const PostDetailScreen(postId: 5),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.byKey(const Key('start-chat')));
    await settle(tester);
    expect(api.sent('/posts/5/conversations').length, 1);
  });

  testWidgets('채팅방에서 구매자가 가격을 제안하고 X로 배너를 닫을 수 있다', (tester) async {
    var offered = false;
    final api = FakeApi({
      '/conversations/1': (_) => jsonBody(200, _conversation(id: 1)),
      '/conversations/1/messages': (_) => jsonBody(200, {'items': [], 'has_more': false}),
      '/conversations/1/offer': (_) => jsonBody(200, {
            'offer': offered
                ? {'id': 9, 'offered_price': 12000, 'status': 'PENDING', 'proposer_id': 1}
                : null,
            'can_propose': !offered,
            'original_price': 18000,
          }),
      '/conversations/1/offers': (_) {
        offered = true;
        return jsonBody(201, {'id': 9, 'offered_price': 12000, 'status': 'PENDING', 'proposer_id': 1});
      },
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 1),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.byKey(const Key('offer-open-form')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('offer-input')), '12000');
    await tester.tap(find.byKey(const Key('offer-submit')));
    await settle(tester);

    expect(find.textContaining('12,000원'), findsOneWidget);
    await tester.tap(find.byKey(const Key('offer-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('offer-banner')), findsNothing);
  });

  testWidgets('채팅방에서 판매자가 가격 제안을 수락할 수 있다', (tester) async {
    var status = 'PENDING';
    final sellerConv = {..._conversation(id: 1), 'my_role': 'SELLER'};
    final api = FakeApi({
      '/conversations/1': (_) => jsonBody(200, sellerConv),
      '/conversations/1/messages': (_) => jsonBody(200, {'items': [], 'has_more': false}),
      '/conversations/1/offer': (_) => jsonBody(200, {
            'offer': {'id': 9, 'offered_price': 14000, 'status': status, 'proposer_id': 2},
            'can_propose': false,
            'original_price': 18000,
          }),
      '/conversations/1/offers/9/respond': (_) {
        status = 'ACCEPTED';
        return jsonBody(200, {'id': 9, 'offered_price': 14000, 'status': 'ACCEPTED', 'proposer_id': 2});
      },
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 1),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.byKey(const Key('offer-accept')));
    await settle(tester);
    expect(find.text('가격 제안 수락됨 · 14,000원'), findsOneWidget);
  });

  testWidgets('쪽지함에서 검색어와 안 읽은 대화 필터로 목록을 거르고 초기화할 수 있다', (tester) async {
    final recordedQueries = <Map<String, dynamic>>[];
    final api = FakeApi({
      '/conversations': (options) {
        recordedQueries.add(Map<String, dynamic>.from(options.queryParameters));
        final q = options.queryParameters['q'] as String?;
        final unreadOnly = options.queryParameters['unread_only'] == true;
        if (q == '없는책') {
          return jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20});
        }
        if (unreadOnly) {
          return jsonBody(200, {
            'items': [_conversation(id: 2, unreadCount: 4)],
            'total': 1,
            'page': 1,
            'size': 20,
          });
        }
        return jsonBody(200, {
          'items': [_conversation(id: 1, unreadCount: 0)],
          'total': 1,
          'page': 1,
          'size': 20,
        });
      },
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 4}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ConversationsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    // 안 읽은 대화만 필터 토글 -> unread_only=true 전달
    await tester.tap(find.byKey(const Key('inbox-unread-filter')));
    await settle(tester);
    expect(recordedQueries.last['unread_only'], isTrue);
    expect(find.text('4'), findsOneWidget);

    // 검색어 입력 후 제출 -> q=없는책 전달 및 필터 빈 상태 노출
    await tester.enterText(find.byKey(const Key('inbox-search-input')), '없는책');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(recordedQueries.last['q'], '없는책');
    expect(find.text('조건에 맞는 대화가 없습니다'), findsOneWidget);

    // 필터 초기화 버튼 -> q·unread_only 제거 후 전체 목록 복원
    await tester.tap(find.byKey(const Key('inbox-reset-filters')));
    await settle(tester);
    expect(recordedQueries.last.containsKey('q'), isFalse);
    expect(recordedQueries.last.containsKey('unread_only'), isFalse);
    expect(find.text('김철홍'), findsOneWidget);
  });

  testWidgets('채팅방에서 입력 시 typing 신호를 쓰로틀링하여 전송한다', (tester) async {
    var typingCalls = 0;
    final api = FakeApi({
      '/conversations/1': (_) => jsonBody(200, _conversation(id: 1)),
      '/conversations/1/messages': (_) => jsonBody(200, {'items': [], 'has_more': false}),
      '/conversations/1/typing': (options) {
        if (options.method == 'POST') typingCalls += 1;
        return jsonBody(204, {});
      },
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ChatScreen(conversationId: 1),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('chat-input')), '안녕');
    await settle(tester);
    expect(typingCalls, 1);

    // 2초 이내 연속 입력은 추가 전송하지 않는다.
    await tester.enterText(find.byKey(const Key('chat-input')), '안녕하세요');
    await settle(tester);
    expect(typingCalls, 1);
  });

  testWidgets('쪽지함 대화를 길게 눌러 상대방을 차단할 수 있다', (tester) async {
    var blocked = false;
    final api = FakeApi({
      '/conversations': (_) => jsonBody(200, {
            'items': [_conversation(id: 1, unreadCount: 0)],
            'total': 1,
            'page': 1,
            'size': 20,
          }),
      '/conversations/unread-count': (_) => jsonBody(200, {'unread_count': 0}),
      '/users/2/block': (options) {
        if (options.method == 'POST') blocked = true;
        return jsonBody(201, {});
      },
    });

    await tester.pumpWidget(appWith(
      api,
      const ConversationsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.longPress(find.byKey(const Key('conv-tile-1')));
    await settle(tester);
    expect(find.byKey(const Key('sheet-block-conv-1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet-block-conv-1')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-block-conv-btn')));
    await settle(tester);

    expect(blocked, isTrue);
  });
}
