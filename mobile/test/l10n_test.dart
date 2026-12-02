import 'package:campus_books/l10n.dart';
import 'package:campus_books/local_prefs.dart';
import 'package:campus_books/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('홈 상단 🌐 메뉴로 한국어·English·简体中文 언어를 즉시 전환할 수 있다', (tester) async {
    final locale = LocaleController(MemoryKeyValueStore());
    final api = FakeApi({
      '/posts': (_) => jsonBody(200, {
            'items': [
              {
                'id': 1,
                'title': '미분적분학',
                'book_title': 'Calculus',
                'course_name': 'Math',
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

    await tester.pumpWidget(appWith(api, const HomeScreen(), locale: locale));
    await settle(tester);

    expect(find.text('필터'), findsOneWidget);
    expect(find.text('무료 나눔만'), findsOneWidget);

    // English 전환
    await tester.tap(find.byKey(const Key('lang-menu')));
    await settle(tester);
    await tester.tap(find.text('English'));
    await settle(tester);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Free only'), findsOneWidget);
    expect(find.text('For sale'), findsOneWidget);

    // 简体中文 전환
    await tester.tap(find.byKey(const Key('lang-menu')));
    await settle(tester);
    await tester.tap(find.text('简体中文'));
    await settle(tester);
    expect(find.text('筛选'), findsOneWidget);
    expect(find.text('仅看免费赠送'), findsOneWidget);
    expect(find.text('在售'), findsOneWidget);
  });
}
