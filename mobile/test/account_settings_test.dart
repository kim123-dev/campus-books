import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/screens/me_screen.dart';
import 'package:campus_books/screens/reset_password_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('이메일 6자리 인증 코드로 비밀번호를 재설정할 수 있다', (tester) async {
    final api = FakeApi({
      '/auth/password-reset/methods': (_) => jsonBody(200, {'email_code': true}),
      '/auth/password-reset/email/send': (_) => jsonBody(200, {
            'message': '인증 코드를 보냈어요.',
            'expires_in': 600,
            'cooldown_seconds': 60,
          }),
      '/auth/password-reset/email/verify': (_) => jsonBody(200, {
            'reset_token': 'tok-123',
            'expires_in': 600,
          }),
      '/auth/password-reset': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const ResetPasswordScreen(),
      session: Session(signedIn: false),
    ));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('reset-email')), 'user@campus.ac.kr');
    await tester.tap(find.byKey(const Key('reset-step1-btn')));
    await settle(tester);
    expect(api.sent('/auth/password-reset/email/send').length, 1);

    await tester.enterText(find.byKey(const Key('reset-verify-input')), '123456');
    await tester.tap(find.byKey(const Key('reset-step2-btn')));
    await settle(tester);
    expect(api.sent('/auth/password-reset/email/verify').length, 1);

    await tester.enterText(find.byKey(const Key('reset-new-password')), 'NewPass1234!');
    await tester.enterText(find.byKey(const Key('reset-confirm-password')), 'NewPass1234!');
    await tester.tap(find.byKey(const Key('reset-step3-btn')));
    await settle(tester);
    expect(api.sent('/auth/password-reset').length, 1);
  });

  testWidgets('내 정보에서 대학 이메일 인증과 닉네임 변경, 회원 탈퇴를 수행할 수 있다', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(900, 2600);
    addTearDown(tester.view.reset);

    var verified = false;
    var nickname = '옛닉네임';
    final session = Session(signedIn: true);

    final api = FakeApi({
      '/users/me': (req) {
        if (req.method == 'PATCH') {
          nickname = (req.data as Map)['nickname'] as String;
        }
        return jsonBody(200, {
          'id': 1,
          'email': 'u@campus.ac.kr',
          'nickname': nickname,
          'campus_verified': verified,
          'campus_domain': verified ? 'snu.ac.kr' : null,
          'campus_verification_enabled': true,
        });
      },
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
      '/users/me/campus-verification/send': (_) => jsonBody(200, {
            'message': '인증 코드를 보냈어요.',
            'expires_in': 600,
            'cooldown_seconds': 60,
          }),
      '/users/me/campus-verification/verify': (_) {
        verified = true;
        return jsonBody(200, {'verified': true, 'domain': 'snu.ac.kr'});
      },
      '/users/me/withdraw': (_) => jsonBody(204, {}),
      '/auth/logout': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: session,
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    // 1) 재학생 인증
    await tester.tap(find.byKey(const Key('campus-verify-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('campus-email-input')), 'me@snu.ac.kr');
    await tester.tap(find.byKey(const Key('campus-send-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('campus-code-input')), '654321');
    await tester.tap(find.byKey(const Key('campus-verify-submit-btn')));
    await settle(tester);
    expect(find.text('재학생 인증 (snu.ac.kr)'), findsOneWidget);

    // 2) 닉네임 변경
    await tester.tap(find.byKey(const Key('edit-nickname-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('nickname-input')), '새닉네임');
    await tester.tap(find.byKey(const Key('nickname-save-btn')));
    await settle(tester);
    expect(find.text('새닉네임'), findsOneWidget);

    // 3) 회원 탈퇴
    await tester.tap(find.byKey(const Key('withdraw-btn')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('withdraw-password-input')), 'secret1234');
    await tester.tap(find.byKey(const Key('withdraw-confirm-btn')));
    await settle(tester);
    expect(api.sent('/users/me/withdraw').length, 1);
    expect(session.signedIn, isFalse);
  });

  testWidgets('OAuth 사용자는 비밀번호 변경·보안 질문이 숨겨지고, 로그아웃은 확인 후 실행된다', (tester) async {
    final session = Session(signedIn: true);
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {
            'id': 1,
            'email': 'oauth@gmail.com',
            'nickname': '소셜유저',
            'role': 'USER',
            'campus_verified': false,
            'campus_verification_enabled': true,
            'oauth_providers': ['google'],
          }),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 20}),
      '/users/me/school': (_) => jsonBody(200, {'school': null}),
      '/auth/logout': (_) => jsonBody(204, {}),
    });

    await tester.pumpWidget(appWith(
      api,
      const MeScreen(),
      session: session,
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.byKey(const Key('edit-password-btn')), findsNothing);
    expect(find.byKey(const Key('edit-question-btn')), findsNothing);

    // 로그아웃 버튼 -> 확인 다이얼로그 표시(아직 로그아웃 안 됨)
    await tester.tap(find.byKey(const Key('me-logout-btn')));
    await settle(tester);
    expect(find.text('정말 로그아웃하시겠습니까?'), findsOneWidget);
    expect(session.signedIn, isTrue);

    // 확인 버튼 클릭 시 로그아웃 완료
    await tester.tap(find.byKey(const Key('confirm-logout-btn')));
    await settle(tester);
    expect(session.signedIn, isFalse);
  });
}
