import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/auth/pkce.dart';
import 'package:campus_books/screens/admin_screen.dart';
import 'package:campus_books/screens/login_screen.dart';
import 'package:campus_books/screens/me_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('로그인 화면에 활성화된 카카오·구글 소셜 로그인 버튼이 표시된다', (tester) async {
    final api = FakeApi({
      '/auth/oauth/providers': (_) => jsonBody(200, {'providers': ['kakao', 'google']}),
    });

    await tester.pumpWidget(appWith(api, const LoginScreen(), session: Session(signedIn: false)));
    await settle(tester);

    expect(find.byKey(const Key('oauth-kakao')), findsOneWidget);
    expect(find.byKey(const Key('oauth-google')), findsOneWidget);
  });

  test('OAuth 딥링크 콜백 URL에서 액세스·갱신 토큰을 파싱해 로그인을 완료한다', () async {
    final session = Session(signedIn: false);
    final storage = MemoryTokenStorage();
    final service = AuthService(dio: Dio(), storage: storage, session: session);

    await service.completeOAuthCallback('campusbooks://oauth-callback#access_token=acc1&refresh_token=ref1');
    expect(session.signedIn, isTrue);
    final saved = await storage.read();
    expect(saved?.accessToken, 'acc1');
    expect(saved?.refreshToken, 'ref1');

    expect(
      () => service.completeOAuthCallback('campusbooks://oauth-callback#oauth_error=banned'),
      throwsA(isA<FormatException>()),
    );
  });

  test('PKCE S256 챌린지가 RFC 7636 표준 벡터와 일치하고 1회용 코드를 POST로 교환한다', () async {
    // RFC 7636 Appendix B 표준 테스트 벡터
    expect(
      PkcePair.s256Challenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );

    final api = FakeApi({
      '/auth/oauth/exchange': (req) {
        final data = req.data as Map<String, dynamic>;
        expect(data['code'], 'one-time-code-xyz');
        expect(data['code_verifier'], 'verifier-abc-123');
        return jsonBody(200, {'access_token': 'pkce-acc', 'refresh_token': 'pkce-ref'});
      },
    });
    final session = Session(signedIn: false);
    final storage = MemoryTokenStorage();
    final dio = Dio(BaseOptions(baseUrl: 'https://campus-books.example'))..httpClientAdapter = api;
    final service = AuthService(dio: dio, storage: storage, session: session);

    await service.completeOAuthCallback(
      'campusbooks://oauth-callback?code=one-time-code-xyz',
      codeVerifier: 'verifier-abc-123',
    );
    expect(session.signedIn, isTrue);
    final saved = await storage.read();
    expect(saved?.accessToken, 'pkce-acc');
    expect(saved?.refreshToken, 'pkce-ref');
  });

  testWidgets('관리자 계정이면 내 정보에 관리자 페이지 버튼이 보이고 대시보드·신고 처리가 동작한다', (tester) async {
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {
            'id': 1,
            'email': 'admin@campus.ac.kr',
            'nickname': '관리자',
            'role': 'ADMIN',
          }),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);
    expect(find.byKey(const Key('open-admin-btn')), findsOneWidget);

    var resolved = false;
    final adminApi = FakeApi({
      '/admin/dashboard': (_) => jsonBody(200, {
            'today': '2026-12-03',
            'users': {'total': 12, 'suspended': 1, 'admins': 1, 'withdrawn': 0},
            'posts': {'total': 25, 'on_sale': 18, 'reserved': 3, 'sold': 4},
            'signups': {'today': 2, 'last_7_days': 7},
            'new_posts': {'today': 3, 'last_7_days': 11},
            'pending_reports': 2,
          }),
      '/admin/reports': (_) => jsonBody(200, {
            'items': resolved
                ? []
                : [
                    {
                      'id': 5,
                      'target_type': 'USER',
                      'target_id': 9,
                      'reason': 'SPAM',
                      'description': '도배 신고',
                      'status': 'PENDING',
                      'reported_user': {'id': 9, 'nickname': '스팸유저'},
                    },
                  ],
            'total': resolved ? 0 : 1,
            'page': 1,
            'size': 50,
          }),
      '/admin/reports/5/resolve': (_) {
        resolved = true;
        return jsonBody(200, {'action': 'DISMISS', 'resolved_ids': [5]});
      },
    });

    await tester.pumpWidget(appWith(
      adminApi,
      const AdminScreen(),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.byKey(const Key('admin-stat-pending-reports')), findsOneWidget);
    expect(find.text('2건'), findsOneWidget);

    await tester.tap(find.text('신고'));
    await settle(tester);
    expect(find.byKey(const Key('admin-report-5')), findsOneWidget);

    await tester.tap(find.byKey(const Key('resolve-report-5')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('resolve-submit-btn')));
    await settle(tester);
    expect(adminApi.sent('/admin/reports/5/resolve').length, 1);
    expect(find.text('해당하는 신고가 없습니다.'), findsOneWidget);
  });
}
