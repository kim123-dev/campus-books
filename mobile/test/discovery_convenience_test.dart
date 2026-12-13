import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/local_prefs.dart';
import 'package:campus_books/posts/post_form.dart';
import 'package:campus_books/screens/book_alerts_screen.dart';
import 'package:campus_books/screens/home_screen.dart';
import 'package:campus_books/screens/post_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('홈 퀵 칩(우리 학교만·무료 나눔만)과 최근 검색어가 동작한다', (tester) async {
    final prefs = LocalPrefs(MemoryKeyValueStore());
    final api = FakeApi({
      '/users/me/school': (_) => jsonBody(200, {'school': {'id': 3, 'name': '한빛대'}}),
      '/posts': (_) => jsonBody(200, {
            'items': [
              {
                'id': 1,
                'title': '자료구조 교재',
                'book_title': '자료구조',
                'course_name': '자료구조',
                'condition': 'GOOD',
                'price': 0,
                'status': 'ON_SALE',
                'seller': {'id': 1, 'nickname': '판매자'},
                'thumbnail_url': null,
                'created_at': '2026-12-01T10:00:00',
              },
            ],
            'total': 1,
            'page': 1,
            'size': 20,
          }),
    });

    await tester.pumpWidget(appWith(
      api,
      const HomeScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
      prefs: prefs,
    ));
    await settle(tester);

    // 우리 학교만 보기 칩
    await tester.tap(find.byKey(const Key('chip-my-school')));
    await settle(tester);
    expect(api.sent('/posts').last.queryParameters['school_id'], 3);

    // 무료 나눔만 칩
    await tester.tap(find.byKey(const Key('chip-free-only')));
    await settle(tester);
    expect(api.sent('/posts').last.queryParameters['max_price'], 0);

    // 검색 실행 → 최근 검색어 칩 표시
    await tester.enterText(find.byKey(const Key('search')), '미분적분학');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.byKey(const Key('recent-searches')), findsOneWidget);
    expect(find.text('미분적분학'), findsWidgets);
  });

  testWidgets('찾는 교재 알림 조건을 등록하고 삭제할 수 있다', (tester) async {
    final alerts = <Map<String, dynamic>>[];
    final api = FakeApi({
      '/users/me/alerts': (req) {
        if (req.method == 'POST') {
          final body = req.data as Map;
          final created = {
            'id': 11,
            'keyword': body['keyword'],
            'max_price': body['max_price'],
            'created_at': '2026-12-02T10:00:00',
          };
          alerts.add(created);
          return jsonBody(201, created);
        }
        return jsonBody(200, {'items': alerts, 'max_count': 10});
      },
      '/users/me/alerts/11': (_) {
        alerts.clear();
        return jsonBody(204, {});
      },
    });

    await tester.pumpWidget(appWith(
      api,
      const BookAlertsScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('alert-keyword-input')), '운영체제');
    await tester.enterText(find.byKey(const Key('alert-max-price-input')), '20000');
    await tester.tap(find.byKey(const Key('alert-add-btn')));
    await settle(tester);
    expect(find.byKey(const Key('book-alert-11')), findsOneWidget);
    expect(find.text('20,000원 이하'), findsOneWidget);

    await tester.tap(find.byKey(const Key('delete-alert-11')));
    await settle(tester);
    expect(find.byKey(const Key('book-alert-11')), findsNothing);
  });

  testWidgets('글쓰기 폼에서 저장된 임시저장 초안을 불러올 수 있다', (tester) async {
    final store = MemoryKeyValueStore();
    final prefs = LocalPrefs(store);
    await prefs.saveDraft({'title': '임시저장 제목', 'book_title': '임시저장 교재'});

    final api = FakeApi({
      '/schools': (_) => jsonBody(200, {'items': []}),
      '/users/me/school': (_) => jsonBody(200, {'school': null}),
    });

    await tester.pumpWidget(appWith(
      api,
      Scaffold(body: PostForm(submitLabel: '등록', onSubmit: (_) async {})),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
      prefs: prefs,
    ));
    await settle(tester);

    expect(find.byKey(const Key('draft-restore-banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('draft-restore-btn')));
    await settle(tester);

    expect(find.text('임시저장 제목'), findsOneWidget);
    expect(find.byKey(const Key('draft-restore-banner')), findsNothing);
  });

  testWidgets('글 상세 하단에 비슷한 교재 추천 목록이 표시된다', (tester) async {
    final api = FakeApi({
      '/posts/10': (_) => jsonBody(200, {
            'id': 10,
            'title': '운영체제 공룡책 팝니다',
            'book_title': '운영체제',
            'course_name': '운영체제',
            'condition': 'GOOD',
            'price': 18000,
            'status': 'ON_SALE',
            'description': '필기 거의 없어요',
            'seller': {'id': 2, 'nickname': '판매자A'},
            'images': [],
            'created_at': '2026-12-01T10:00:00',
            'updated_at': '2026-12-01T10:00:00',
            'is_wishlisted': false,
            'wishlist_count': 1,
          }),
      '/posts/10/similar': (_) => jsonBody(200, [
            {
              'id': 21,
              'title': '운영체제 10판 깨끗함',
              'book_title': '운영체제',
              'course_name': '운영체제',
              'condition': 'LIKE_NEW',
              'price': 16000,
              'status': 'ON_SALE',
              'seller': {'id': 3, 'nickname': '판매자B'},
              'thumbnail_url': null,
              'created_at': '2026-12-02T10:00:00',
            },
          ]),
    });

    await tester.pumpWidget(appWith(api, const PostDetailScreen(postId: 10)));
    await settle(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('similar-posts-section')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('similar-posts-section')), findsOneWidget);
    expect(find.text('비슷한 교재'), findsOneWidget);
    expect(find.text('운영체제 10판 깨끗함'), findsOneWidget);
    expect(find.text('16,000원'), findsOneWidget);
  });

  testWidgets('홈에서 내 동네를 설정하고 2km 반경 필터와 거리 배지를 확인할 수 있다', (tester) async {
    final queries = <Map<String, dynamic>>[];
    final api = FakeApi({
      '/locations/search': (_) => jsonBody(200, {
            'items': [
              {'region_name': '관악구 봉천동', 'lat': 37.4812, 'lng': 126.9527},
            ],
          }),
      '/posts': (options) {
        queries.add(Map<String, dynamic>.from(options.queryParameters));
        return jsonBody(200, {
          'items': [
            {
              'id': 31,
              'title': '선형대수학 교재',
              'book_title': '선형대수학',
              'course_name': '선형대수학',
              'condition': 'GOOD',
              'price': 14000,
              'status': 'ON_SALE',
              'seller': {'id': 2, 'nickname': '판매자'},
              'thumbnail_url': null,
              'location': {'region_name': '관악구 봉천동', 'lat': 37.4865, 'lng': 126.958},
              'distance_km': 0.8,
              'created_at': '2026-12-01T10:00:00',
            },
          ],
          'total': 1,
          'page': 1,
          'size': 20,
        });
      },
    });

    await tester.pumpWidget(appWith(api, const HomeScreen()));
    await settle(tester);

    // 내 동네 설정 버튼 클릭 -> 동네 검색 후 선택
    await tester.tap(find.byKey(const Key('home-location-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('location-search-input')), '봉천동');
    await tester.tap(find.byKey(const Key('location-search-submit')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('location-result-0')));
    await settle(tester);

    expect(find.text('관악구 봉천동'), findsOneWidget);
    expect(find.text('📍 관악구 봉천동 · 800m'), findsOneWidget);
    expect(queries.last['lat'], 37.4812);
    expect(queries.last['lng'], 126.9527);

    // 2km 반경 필터 클릭
    await tester.tap(find.byKey(const Key('radius-chip-2')));
    await settle(tester);
    expect(queries.last['radius_km'], 2.0);
  });
}
