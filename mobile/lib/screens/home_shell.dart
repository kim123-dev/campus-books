import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers.dart';

/// 하단 탭 4칸 (웹과 같은 순서: 홈 · 글쓰기 · 쪽지 · 내 정보)
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  @override
  void initState() {
    super.initState();
    // 로그인 상태로 진입하면 안 읽은 쪽지 배지를 바로 불러온다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(unreadCountProvider).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final unreadController = ref.watch(unreadCountProvider);
    return ValueListenableBuilder<int>(
      valueListenable: unreadController,
      builder: (context, unread, _) {
        Widget mailIcon(IconData icon) => Badge.count(
              count: unread,
              isLabelVisible: unread > 0,
              maxCount: 99,
              child: Icon(icon),
            );

        return Scaffold(
          body: widget.shell,
          bottomNavigationBar: NavigationBar(
            selectedIndex: widget.shell.currentIndex,
            // 지금 탭을 다시 누르면 그 탭의 첫 화면으로
            onDestinationSelected: (index) {
              widget.shell.goBranch(index, initialLocation: index == widget.shell.currentIndex);
              unreadController.refresh();
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: '홈',
              ),
              const NavigationDestination(
                icon: Icon(Icons.edit_outlined),
                selectedIcon: Icon(Icons.edit),
                label: '글쓰기',
              ),
              NavigationDestination(
                icon: mailIcon(Icons.mail_outline),
                selectedIcon: mailIcon(Icons.mail),
                label: '쪽지',
              ),
              const NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person),
                label: '내 정보',
              ),
            ],
          ),
        );
      },
    );
  }
}
