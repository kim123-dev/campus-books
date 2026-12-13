import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../auth/auth_service.dart';
import '../chat/chat_api.dart';
import '../chat/chat_models.dart';
import '../l10n.dart';
import '../posts/post_card.dart';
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
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  late final Session _session;
  List<ConversationSummary> _items = [];
  int _page = 1;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _query = '';
  bool _unreadOnly = false;

  bool get _hasMore => _items.length < _total;
  bool get _hasActiveFilter => _unreadOnly || _query.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _session = ref.read(sessionProvider)..addListener(_onSessionChanged);
    _scroll.addListener(_onScroll);
    if (_session.signedIn) _load(reset: true);
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.signedIn) {
      _load(reset: true);
    } else {
      setState(() {
        _items = [];
        _total = 0;
        _page = 1;
        _error = null;
        _query = '';
        _unreadOnly = false;
      });
      _searchController.clear();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _session.removeListener(_onSessionChanged);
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
            unreadOnly: _unreadOnly,
            query: _query,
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

  /// 쪽지함 목록에서 상대방을 차단한다(탈퇴한 사용자는 제외).
  Future<void> _confirmAndBlock(ConversationSummary conv) async {
    if (conv.partner.withdrawn) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('사용자 차단'),
        content: Text('${conv.partner.nickname}님을 차단할까요? 차단하면 서로 쪽지를 주고받을 수 없습니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('취소')),
          FilledButton(
            key: const Key('confirm-block-conv-btn'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('차단'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(chatApiProvider).blockUser(conv.partner.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${conv.partner.nickname}님을 차단했습니다.')));
      await _load(reset: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  /// 대화 카드를 길게 누르면 차단·삭제(나가기) 액션 시트를 띄운다.
  Future<void> _openConversationActions(ConversationSummary conv, AppLang lang) async {
    final cs = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!conv.partner.withdrawn)
              ListTile(
                key: Key('sheet-block-conv-${conv.id}'),
                leading: Icon(Icons.block, color: cs.error),
                title: Text('${conv.partner.nickname}님 차단', style: TextStyle(color: cs.error)),
                onTap: () => Navigator.of(ctx).pop('block'),
              ),
            ListTile(
              key: Key('sheet-delete-conv-${conv.id}'),
              leading: Icon(Icons.delete_outline, color: cs.error),
              title: Text(tr(lang, 'inbox.delete'), style: TextStyle(color: cs.error)),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'block') {
      await _confirmAndBlock(conv);
    } else if (action == 'delete') {
      await _confirmAndLeave(conv);
    }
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

  /// 검색어 입력이 멈춘 뒤 300ms 후 목록을 다시 불러 불필요한 API 호출을 줄인다.
  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    setState(() => _query = value);
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _load(reset: true);
    });
  }

  /// 키보드 검색 버튼을 누르면 디바운스를 기다리지 않고 즉시 검색한다.
  void _onSearchSubmitted(String value) {
    _searchDebounce?.cancel();
    setState(() => _query = value);
    _load(reset: true);
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() => _query = '');
    _load(reset: true);
  }

  void _toggleUnreadOnly(bool selected) {
    setState(() => _unreadOnly = selected);
    _load(reset: true);
  }

  void _resetFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _query = '';
      _unreadOnly = false;
    });
    _load(reset: true);
  }

  Widget _buildFilterBar(AppLang lang) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('inbox-search-input'),
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: _onSearchChanged,
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText: tr(lang, 'inbox.search_hint'),
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      key: const Key('inbox-search-clear'),
                      onPressed: _clearSearch,
                      icon: const Icon(Icons.close, size: 18),
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilterChip(
            key: const Key('inbox-unread-filter'),
            label: Text(tr(lang, 'inbox.unread_only')),
            selected: _unreadOnly,
            onSelected: _toggleUnreadOnly,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLang>(
      valueListenable: ref.watch(localeProvider),
      builder: (context, lang, _) => Scaffold(
        appBar: AppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.menu_book_rounded, color: Colors.white, size: 15),
              ),
              const SizedBox(width: 8),
              Text(tr(lang, 'inbox.title')),
            ],
          ),
        ),
        body: Column(
          children: [
            _buildFilterBar(lang),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _load(reset: true),
                child: _buildBody(lang),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(AppLang lang) {
    if (_loading) return const PostListSkeleton(count: 4);
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: () => _load(reset: true));
    }
    if (_items.isEmpty) {
      if (_hasActiveFilter) {
        return MessageView(
          icon: Icons.search_off_rounded,
          title: tr(lang, 'inbox.filtered_empty_title'),
          body: tr(lang, 'inbox.filtered_empty_body'),
          action: OutlinedButton(
            key: const Key('inbox-reset-filters'),
            onPressed: _resetFilters,
            child: Text(tr(lang, 'inbox.reset_filters')),
          ),
        );
      }
      return MessageView(
        icon: Icons.mail_outline,
        title: tr(lang, 'inbox.empty_title'),
        body: '관심 있는 교재에서 판매자에게 쪽지를 보내 보세요.',
      );
    }
    return ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      itemCount: _items.length + 1 + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${tr(lang, 'inbox.count_prefix')}$_total${tr(lang, 'inbox.count_suffix')}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          );
        }
        final itemIdx = index - 1;
        if (itemIdx >= _items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final conv = _items[itemIdx];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Dismissible(
            key: ValueKey('conv-${conv.id}'),
            direction: DismissDirection.endToStart,
            confirmDismiss: (_) => _confirmAndLeave(conv),
            background: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.error,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.onError),
            ),
            child: _ConversationTile(
              conversation: conv,
              lang: lang,
              onTap: () => _openChat(conv),
              onLongPress: () => _openConversationActions(conv, lang),
              onBlock: () => _confirmAndBlock(conv),
              onDelete: () => _confirmAndLeave(conv),
            ),
          ),
        );
      },
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.conversation,
    required this.lang,
    required this.onTap,
    required this.onLongPress,
    required this.onBlock,
    required this.onDelete,
  });

  final ConversationSummary conversation;
  final AppLang lang;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onBlock;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final post = conversation.post;
    final last = conversation.lastMessage;
    final roleLabel = conversation.myRole == 'BUYER' ? tr(lang, 'inbox.role_buyer') : tr(lang, 'inbox.role_seller');

    String preview;
    if (last == null) {
      preview = '아직 메시지가 없습니다';
    } else {
      final body = last.hasImage
          ? (last.content.isNotEmpty ? '사진 · ${last.content}' : '사진')
          : last.content;
      preview = last.isMine ? '나: $body' : body;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Material(
            color: cs.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: cs.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('conv-tile-${conversation.id}'),
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            conversation.partner.nickname,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            roleLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _formatShortTime(last?.createdAt ?? conversation.lastMessageAt),
                          style: theme.textTheme.bodySmall?.copyWith(color: cs.outline, fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        if (post != null) ...[
                          StatusBadge(status: post.status, lang: lang),
                          const SizedBox(width: 7),
                        ],
                        Expanded(
                          child: Text(
                            post != null ? post.title : '삭제된 게시글',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: post != null ? cs.onSurface : cs.outline,
                              fontSize: 13.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: conversation.unreadCount > 0 ? FontWeight.w600 : FontWeight.normal,
                              color: last == null ? cs.outline : cs.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (conversation.unreadCount > 0) ...[
                          const SizedBox(width: 8),
                          Badge.count(count: conversation.unreadCount),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        PopupMenuButton<String>(
          key: Key('leave-conv-${conversation.id}'),
          tooltip: '대화 관리',
          icon: Icon(Icons.more_horiz, color: cs.outline),
          onSelected: (v) {
            if (v == 'block') onBlock();
            if (v == 'delete') onDelete();
          },
          itemBuilder: (_) => [
            if (!conversation.partner.withdrawn)
              PopupMenuItem(
                value: 'block',
                child: Text('사용자 차단', style: TextStyle(color: cs.error)),
              ),
            PopupMenuItem(
              value: 'delete',
              child: Text(tr(lang, 'inbox.delete'), style: TextStyle(color: cs.error)),
            ),
          ],
        ),
      ],
    );
  }
}

String _formatShortTime(DateTime dt) {
  final mo = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final h = dt.hour.toString().padLeft(2, '0');
  final m = dt.minute.toString().padLeft(2, '0');
  return '$mo.$d $h:$m';
}
