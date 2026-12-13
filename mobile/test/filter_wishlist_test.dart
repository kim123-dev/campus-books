import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/screens/home_screen.dart';
import 'package:campus_books/screens/me_screen.dart';
import 'package:campus_books/screens/wishlist_screen.dart';
import 'package:campus_books/screens/post_detail_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

Map<String, dynamic> _postJson({int id = 5, bool wishlisted = false}) => {
      'id': id,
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
      'is_wishlisted': wishlisted,
    };

void main() {
  testWidgets('홈 필터 바텀 시트에서 과목명·가격 조건을 적용하면 GET /posts 쿼리로 전달된다', (tester) async {
    final api = FakeApi({
      '/posts': (_) => jsonBody(200, {'items': [_postJson()], 'total': 1, 'page': 1, 'size': 20}),
    });

    await tester.pumpWidget(appWith(api, const HomeScreen()));
    await settle(tester);

    await tester.tap(find.byKey(const Key('open-filter')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('filter-course')), '자료구조');
    await tester.enterText(find.byKey(const Key('filter-min-price')), '10000');
    await tester.enterText(find.byKey(const Key('filter-max-price')), '20000');
    await tester.tap(find.byKey(const Key('filter-apply')));
    await settle(tester);

    final last = api.sent('/posts').last;
    expect(last.queryParameters['course_name'], '자료구조');
    expect(last.queryParameters['min_price'], 10000);
    expect(last.queryParameters['max_price'], 20000);
  });

  testWidgets('상세 화면에서 찜하기와 찜 해제를 토글할 수 있다', (tester) async {
    final api = FakeApi({
      '/posts/5': (_) => jsonBody(200, _postJson(id: 5, wishlisted: false)),
      '/users/me': (_) => jsonBody(200, {'id': 1, 'nickname': '구매자', 'email': 'b@campus.ac.kr'}),
      '/posts/5/wishlist': (options) => options.method == 'POST'
          ? jsonBody(201, {'post_id': 5, 'is_wishlisted': true})
          : ResponseBody.fromString('', 204),
    });

    await tester.pumpWidget(appWith(
      api,
      const PostDetailScreen(postId: 5),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.text('찜'), findsOneWidget);
    await tester.tap(find.byKey(const Key('toggle-wishlist')));
    await settle(tester);
    expect(find.text('찜됨'), findsOneWidget);

    await tester.tap(find.byKey(const Key('toggle-wishlist')));
    await settle(tester);
    expect(find.text('찜'), findsOneWidget);
    expect(api.sent('/posts/5/wishlist').map((r) => r.method).toList(), ['POST', 'DELETE']);
  });

  testWidgets('내 정보 화면에서 찜한 글 탭을 누르면 찜 목록이 표시된다', (tester) async {
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {'id': 1, 'nickname': '구매자', 'email': 'b@campus.ac.kr'}),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 100}),
      '/users/me/wishlist': (_) => jsonBody(200, {'items': [_postJson(id: 9, wishlisted: true)], 'total': 1, 'page': 1, 'size': 100}),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.tap(find.text('찜한 글'));
    await settle(tester);
    expect(find.text('찜한 글 1개'), findsOneWidget);
    expect(find.text('자료구조 팝니다'), findsOneWidget);
  });

  testWidgets('독립 찜 탭 화면에서 내가 찜한 교재 목록이 표시된다', (tester) async {
    final api = FakeApi({
      '/users/me/wishlist': (_) => jsonBody(200, {
            'items': [_postJson(id: 9, wishlisted: true)],
            'total': 1,
            'page': 1,
            'size': 100,
          }),
    });

    await tester.pumpWidget(appWith(
      api,
      const WishlistScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.byKey(const Key('wishlist-count-label')), findsOneWidget);
    expect(find.text('자료구조 팝니다'), findsOneWidget);
  });
}
