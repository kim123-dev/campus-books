import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../chat/chat_api.dart';
import '../chat/chat_models.dart';
import '../posts/post_format.dart';
import '../providers.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';

/// 쪽지함(내 대화방 목록). 최신 메시지순으로 보여주고 당겨서 새로고침할 수 있다.
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key});

  @override
  ConsumerState<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  final _scroll = ScrollController();
  List<ConversationSummary> _items = [];
  int _page = 1;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  bool get _hasMore => _items.length < _total;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
      _load(reset: false);
    }
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
      });
    } else {
      if (_loadingMore) return;
      setState(() => _loadingMore = true);
    }

    final nextPage = reset ? 1 : _page + 1;
    try {
      final res = await ref.read(chatApiProvider).listConversations(
            page: nextPage,
            size: conversationPageSize,
          );
      if (!mounted) return;
      setState(() {
        _page = res.page;
        _total = res.total;
        if (reset) {
          _items = res.items;
        } else {
          final seen = _items.map((e) => e.id).toSet();
          _items = [..._items, ...res.items.where((e) => seen.add(e.id))];
        }
        _error = null;
      });
      // 목록을 새로 받을 때 하단 탭 배지도 함께 맞춘다.
      if (reset) ref.read(unreadCountProvider).refresh();
    } catch (e) {
      if (!mounted) return;
      final message = ApiError.from(e).message;
      if (reset && _items.isEmpty) {
        setState(() => _error = message);
      } else {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _openChat(ConversationSummary conv) async {
    await context.push('/chat/${conv.id}');
    if (!mounted) return;
    // 대화방에서 메시지를 읽거나 보냈을 수 있으므로 돌아오면 목록과 배지를 갱신한다.
    await _load(reset: true);
  }

  /// 쪽지함 목록에서 대화방을 바로 삭제(나가기)한다. 내 목록에서만 숨겨진다.
  Future<bool> _confirmAndLeave(ConversationSummary conv) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('쪽지 삭제'),
        content: Text('${conv.partner.nickname}님과의 대화방을 내 쪽지함에서 삭제할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('취소')),
          FilledButton(
            key: const Key('confirm-leave-conv-btn'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    try {
      await ref.read(chatApiProvider).leaveConversation(conv.id);
      if (!mounted) return false;
      setState(() {
        _items = _items.where((e) => e.id != conv.id).toList();
        if (_total > 0) _total -= 1;
      });
      ref.read(unreadCountProvider).refresh();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('대화방을 쪽지함에서 삭제했습니다.')));
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('쪽지함')),
      body: RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const PostListSkeleton(count: 4);
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: () => _load(reset: true));
    }
    if (_items.isEmpty) {
      return const MessageView(
        icon: Icons.mail_outline,
        title: '아직 주고받은 쪽지가 없습니다',
        body: '관심 있는 교재에서 판매자에게 쪽지를 보내 보세요.',
      );
    }
    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _items.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final conv = _items[index];
        return Dismissible(
          key: ValueKey('conv-${conv.id}'),
          direction: DismissDirection.endToStart,
          confirmDismiss: (_) => _confirmAndLeave(conv),
          background: Container(
            color: Theme.of(context).colorScheme.error,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.onError),
          ),
          child: _ConversationTile(
            conversation: conv,
            onTap: () => _openChat(conv),
            onDelete: () => _confirmAndLeave(conv),
          ),
        );
      },
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({required this.conversation, required this.onTap, required this.onDelete});

  final ConversationSummary conversation;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final post = conversation.post;
    final last = conversation.lastMessage;
    final roleLabel = conversation.myRole == 'BUYER' ? '문의한 글' : '받은 문의';

    String preview;
    if (last == null) {
      preview = '아직 메시지가 없습니다';
    } else {
      final body = last.hasImage
          ? (last.content.isNotEmpty ? '사진 · ${last.content}' : '사진')
          : last.content;
      preview = last.isMine ? '나: $body' : body;
    }

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          conversation.partner.nickname,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.secondaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          roleLabel,
                          style: theme.textTheme.labelSmall?.copyWith(color: cs.onSecondaryContainer),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _formatShortTime(last?.createdAt ?? conversation.lastMessageAt),
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    post != null ? '[${statusLabels[post.status] ?? post.status}] ${post.title}' : '삭제된 게시글',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: post != null ? cs.onSurfaceVariant : cs.outline,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          preview,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: conversation.unreadCount > 0 ? FontWeight.w600 : FontWeight.normal,
                            color: last == null ? cs.outline : cs.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (conversation.unreadCount > 0) ...[
                        const SizedBox(width: 8),
                        Badge.count(count: conversation.unreadCount),
                      ],
                      IconButton(
                        key: Key('leave-conv-${conversation.id}'),
                        tooltip: '쪽지 삭제',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        icon: Icon(Icons.delete_outline, size: 18, color: cs.outline),
                        onPressed: onDelete,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatShortTime(DateTime dt) {
  final now = DateTime.now();
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
  return '${dt.month}/${dt.day}';
}
