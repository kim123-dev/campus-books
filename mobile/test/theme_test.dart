import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/providers.dart';
import 'package:campus_books/screens/me_screen.dart';
import 'package:campus_books/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  test('ThemeModeController 파싱·직렬화·토글이 정확히 동작한다', () async {
    String? saved;
    final ctrl = ThemeModeController(
      initial: ThemeMode.system,
      onPersist: (v) async => saved = v,
    );

    expect(ThemeModeController.parse('dark'), ThemeMode.dark);
    expect(ThemeModeController.parse('light'), ThemeMode.light);
    expect(ThemeModeController.parse(null), ThemeMode.system);

    await ctrl.toggle(Brightness.light);
    expect(ctrl.value, ThemeMode.dark);
    expect(saved, 'dark');

    await ctrl.toggle(Brightness.dark);
    expect(ctrl.value, ThemeMode.light);
    expect(saved, 'light');

    ctrl.dispose();
  });

  testWidgets('내 정보 화면에서 다크 모드로 전환할 수 있다', (tester) async {
    final api = FakeApi({
      '/users/me': (_) => jsonBody(200, {'id': 1, 'nickname': '테스터', 'email': 't@campus.ac.kr'}),
      '/users/me/posts': (_) => jsonBody(200, {'items': [], 'total': 0, 'page': 1, 'size': 100}),
    });
    final themeCtrl = ThemeModeController(initial: ThemeMode.light);
    addTearDown(themeCtrl.dispose);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        themeModeProvider.overrideWithValue(themeCtrl),
      ],
      child: appWith(
        api,
        const MeScreen(),
        session: Session(signedIn: true),
        storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
      ),
    ));
    await settle(tester);

    expect(buildDarkTheme().brightness, Brightness.dark);
    await tester.scrollUntilVisible(find.text('다크'), 200);
    await tester.ensureVisible(find.text('다크'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('다크'));
    await tester.pumpAndSettle();
    expect(themeCtrl.value, ThemeMode.dark);
  });
}
