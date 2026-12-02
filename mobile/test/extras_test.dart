import 'package:campus_books/api/token_storage.dart';
import 'package:campus_books/auth/auth_service.dart';
import 'package:campus_books/posts/post_form.dart';
import 'package:campus_books/screens/post_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('상세 화면에서 재학생 인증 배지가 보이고 내 글을 끌올할 수 있다', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);

    final postJson = {
      'id': 5,
      'title': '운영체제 공룡책',
      'book_title': 'Operating System Concepts',
      'course_name': '운영체제',
      'condition': 'GOOD',
      'price': 18000,
      'description': '필기 없음',
      'status': 'ON_SALE',
      'seller': {'id': 7, 'nickname': '컴공선배', 'campus_verified': true},
      'school': {'id': 1, 'name': '한빛대학교'},
      'thumbnail_url': null,
      'created_at': '2026-11-17T10:00:00',
      'open_chat_url': null,
      'images': [],
    };
    final api = FakeApi({
      '/posts/5': (_) => jsonBody(200, postJson),
      '/posts/5/bump': (_) => jsonBody(200, {...postJson, 'bumped_at': '2026-12-02T14:00:00'}),
      '/users/me': (_) => jsonBody(200, {'id': 7, 'nickname': '컴공선배', 'email': 's@campus.ac.kr'}),
    });

    await tester.pumpWidget(appWith(
      api,
      const PostDetailScreen(postId: 5),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    expect(find.byKey(const Key('campus-verified-badge')), findsOneWidget);
    expect(find.text('재학생 인증'), findsOneWidget);

    await tester.tap(find.byKey(const Key('bump-post')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.sent('/posts/5/bump').length, 1);
    expect(find.text('판매글을 맨 위로 올렸습니다.'), findsOneWidget);
  });

  testWidgets('글쓰기 폼에서 ISBN을 조회하면 교재명과 제목이 자동으로 채워진다', (tester) async {
    final api = FakeApi({
      '/schools': (_) => jsonBody(200, {'items': []}),
      '/users/me/school': (_) => jsonBody(200, {'school': null}),
      '/posts/isbn/9791192932477': (_) => jsonBody(200, {
            'isbn': '9791192932477',
            'title': 'Do it! 점프 투 파이썬',
            'authors': '박응용',
            'publisher': '이지스퍼블리싱',
          }),
    });

    await tester.pumpWidget(appWith(
      api,
      Scaffold(
        body: PostForm(
          submitLabel: '등록',
          onSubmit: (_) async {},
        ),
      ),
      session: Session(signedIn: true),
      storage: MemoryTokenStorage(const TokenPair(accessToken: 'a', refreshToken: 'r')),
    ));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('isbn-input')), '979-11-92932-47-7');
    await tester.tap(find.byKey(const Key('isbn-lookup')));
    await settle(tester);

    expect(find.text('Do it! 점프 투 파이썬'), findsWidgets);
  });
}
