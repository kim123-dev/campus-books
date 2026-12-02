import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_error.dart';
import '../chat/chat_models.dart';
import '../posts/post_format.dart';
import '../providers.dart';
import '../widgets/state_views.dart';

/// 내가 차단한 사용자 목록 관리 화면.
class BlocksScreen extends ConsumerStatefulWidget {
  const BlocksScreen({super.key});

  @override
  ConsumerState<BlocksScreen> createState() => _BlocksScreenState();
}

class _BlocksScreenState extends ConsumerState<BlocksScreen> {
  List<BlockedUserItem>? _items;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await ref.read(chatApiProvider).listBlocks();
      if (!mounted) return;
      setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _unblock(BlockedUserItem item) async {
    try {
      await ref.read(chatApiProvider).unblockUser(item.userId);
      if (!mounted) return;
      setState(() {
        _items = _items?.where((x) => x.userId != item.userId).toList();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${item.nickname}님 차단을 해제했습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('차단 목록')),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : items == null || items.isEmpty
                  ? const Center(child: Text('차단한 사용자가 없습니다.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return ListTile(
                            key: Key('blocked-user-${item.userId}'),
                            title: Text(item.nickname),
                            subtitle: Text('${formatPostedAt(item.createdAt)} 차단'),
                            trailing: OutlinedButton(
                              key: Key('unblock-${item.userId}'),
                              onPressed: () => _unblock(item),
                              child: const Text('차단 해제'),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}
