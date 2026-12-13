import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../l10n.dart';
import '../providers.dart';

/// 하단 탭 5칸 (웹 모바일 바와 같은 순서: 홈 · 찜 · 글쓰기(+) · 쪽지 · 내 정보)
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  StreamSubscription<Map<String, dynamic>>? _sseSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(unreadCountProvider).refresh();
      ref.read(alertUnreadCountProvider).refresh();
      final realtime = ref.read(realtimeClientProvider)..start();
      _sseSub = realtime.events.listen((event) {
        if (!mounted) return;
        final type = event['type'] as String?;
        if (type == null || type.contains('message') || type.contains('offer')) {
          ref.read(unreadCountProvider).refresh();
        }
        if (type == null || type.contains('notification') || type.contains('alert')) {
          ref.read(alertUnreadCountProvider).refresh();
        }
      });
    });
  }

  @override
  void dispose() {
    _sseSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unreadController = ref.watch(unreadCountProvider);
    final localeController = ref.watch(localeProvider);
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<AppLang>(
      valueListenable: localeController,
      builder: (context, lang, _) => ValueListenableBuilder<int>(
        valueListenable: unreadController,
        builder: (context, unread, _) {
          Widget mailIcon(IconData icon) => Badge.count(
                count: unread,
                isLabelVisible: unread > 0,
                maxCount: 99,
                child: Icon(icon),
              );

          // 웹 하단 탭 바처럼 글쓰기는 보라색 원형 '+' 버튼으로 강조한다.
          final writeCircle = Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
            child: const Icon(Icons.add, color: Colors.white, size: 20),
          );

          return Scaffold(
            body: Column(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: ref.watch(offlineProvider),
                  builder: (context, offline, _) {
                    if (!offline) return const SizedBox.shrink();
                    return Material(
                      key: const Key('offline-banner'),
                      color: cs.errorContainer,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          child: Row(
                            children: [
                              Icon(Icons.wifi_off, size: 16, color: cs.onErrorContainer),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '인터넷 연결을 확인해 주세요.',
                                  style: TextStyle(fontSize: 12.5, color: cs.onErrorContainer, fontWeight: FontWeight.w600),
                                ),
                              ),
                              TextButton(
                                onPressed: () => ref.read(offlineProvider).value = false,
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.onErrorContainer,
                                  minimumSize: const Size(44, 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                child: const Text('닫기', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Expanded(child: widget.shell),
              ],
            ),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
              child: NavigationBar(
                selectedIndex: widget.shell.currentIndex,
                onDestinationSelected: (index) {
                  widget.shell.goBranch(index, initialLocation: index == widget.shell.currentIndex);
                  if (index == 3) unreadController.refresh();
                },
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.home_outlined),
                    selectedIcon: const Icon(Icons.home),
                    label: tr(lang, 'tab.home'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.favorite_border),
                    selectedIcon: const Icon(Icons.favorite),
                    label: tr(lang, 'tab.wishlist'),
                  ),
                  NavigationDestination(
                    icon: writeCircle,
                    selectedIcon: writeCircle,
                    label: tr(lang, 'tab.write'),
                  ),
                  NavigationDestination(
                    icon: mailIcon(Icons.mail_outline),
                    selectedIcon: mailIcon(Icons.mail),
                    label: tr(lang, 'tab.messages'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.person_outline),
                    selectedIcon: const Icon(Icons.person),
                    label: tr(lang, 'tab.me'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
