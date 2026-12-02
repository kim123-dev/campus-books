import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../posts/post_card.dart';
import '../posts/post_format.dart';
import '../posts/post_models.dart';
import '../providers.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';

/// 알림 화면: 찾는 교재 알림과 안 쓴 거래 후기 알림을 시간순으로 섞어 보여준다.
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  List<_AlertRow> _rows = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _rows.isEmpty;
      _error = null;
    });
    try {
      final dio = ref.read(dioProvider);
      final results = await Future.wait<dynamic>([
        dio.get<dynamic>('/notifications', queryParameters: {'page': 1, 'size': 50}),
        dio.get<dynamic>('/notifications/reviews'),
      ]);
      if (!mounted) return;

      final notifItems = ((results[0].data as Map)['items'] as List).cast<Map<String, dynamic>>();
      final reviewItems = ((results[1].data as Map)['items'] as List).cast<Map<String, dynamic>>();

      final rows = <_AlertRow>[
        for (final item in notifItems)
          _AlertRow.book(
            id: item['id'] as int?,
            createdAt: parseServerTime(item['created_at'] as String),
            unread: item['read_at'] == null,
            keyword: (item['keyword'] as String?) ?? '',
            post: item['post'] as Map<String, dynamic>,
          ),
        for (final r in reviewItems)
          _AlertRow.review(
            createdAt: parseServerTime(r['created_at'] as String),
            conversationId: r['conversation_id'] as int,
            partnerNickname: (r['partner_nickname'] as String?) ?? '',
            postTitle: (r['post_title'] as String?) ?? '',
            daysLeft: r['days_left'] as int?,
          ),
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      setState(() {
        _rows = rows;
        _error = null;
      });

      // 안 읽은 찾는 교재 알림이 있으면 읽음 처리한다(실패해도 화면은 유지).
      if (notifItems.any((item) => item['read_at'] == null)) {
        dio.post<dynamic>('/notifications/read-all').catchError((_) => results[0]);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markAllRead() async {
    try {
      await ref.read(dioProvider).post<dynamic>('/notifications/read-all');
      if (!mounted) return;
      setState(() {
        _rows = [
          for (final r in _rows)
            r.isReview
                ? r
                : _AlertRow.book(
                    id: r.id,
                    createdAt: r.createdAt,
                    unread: false,
                    keyword: r.keyword ?? '',
                    post: r.post ?? const {},
                  ),
        ];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('모든 알림을 읽음 처리했습니다.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final imageBase = ref.watch(dioProvider).options.baseUrl;
    return Scaffold(
      appBar: AppBar(
        title: const Text('알림'),
        actions: [
          TextButton(
            key: const Key('alerts-read-all'),
            onPressed: _markAllRead,
            child: const Text('모두 읽음'),
          ),
          TextButton(
            key: const Key('open-book-alerts'),
            onPressed: () => context.push('/book-alerts'),
            child: const Text('조건 관리'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const PostListSkeleton(count: 4)
            : _error != null
                ? ErrorView(message: _error!, onRetry: _load)
                : _rows.isEmpty
                    ? const MessageView(
                        icon: Icons.notifications_none_outlined,
                        title: '받은 알림이 없습니다',
                        body: '찾는 교재나 작성할 거래 후기가 생기면 이곳에 표시됩니다.',
                      )
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        itemCount: _rows.length,
                        itemBuilder: (context, index) => _AlertCard(
                          row: _rows[index],
                          imageBase: imageBase,
                        ),
                      ),
      ),
    );
  }
}

class _AlertRow {
  const _AlertRow.book({
    this.id,
    required this.createdAt,
    required this.unread,
    required this.keyword,
    required this.post,
  })  : isReview = false,
        conversationId = null,
        partnerNickname = null,
        postTitle = null,
        daysLeft = null;

  const _AlertRow.review({
    required this.createdAt,
    required this.conversationId,
    required this.partnerNickname,
    required this.postTitle,
    required this.daysLeft,
  })  : id = null,
        isReview = true,
        unread = true,
        keyword = null,
        post = null;

  final int? id;
  final bool isReview;
  final DateTime createdAt;
  final bool unread;
  final String? keyword;
  final Map<String, dynamic>? post;
  final int? conversationId;
  final String? partnerNickname;
  final String? postTitle;
  final int? daysLeft;
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.row, required this.imageBase});

  final _AlertRow row;
  final String imageBase;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sideColor = row.unread ? cs.primary : cs.outlineVariant;

    if (row.isReview) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Material(
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: sideColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: row.conversationId == null ? null : () => context.push('/chat/${row.conversationId}'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('거래 후기', style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
                      if (row.daysLeft != null && row.daysLeft! <= 3) ...[
                        const SizedBox(width: 6),
                        Text('D-${row.daysLeft}', style: theme.textTheme.labelSmall?.copyWith(color: cs.error, fontWeight: FontWeight.w700)),
                      ],
                      const Spacer(),
                      Text(formatPostedAt(row.createdAt), style: theme.textTheme.bodySmall?.copyWith(color: cs.outline)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('${row.partnerNickname}님과의 거래 후기를 남겨 주세요.', style: theme.textTheme.titleSmall),
                  if ((row.postTitle ?? '').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(row.postTitle!, style: theme.textTheme.bodySmall?.copyWith(color: cs.outline), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final post = row.post!;
    final thumb = post['thumbnail_url'] as String?;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: sideColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/posts/${post['id']}'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                PostThumbnail(url: thumb == null ? null : '$imageBase$thumb', size: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.unread ? '새 알림 · "${row.keyword}"' : '알림 · "${row.keyword}"',
                        style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(post['title'] as String, style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          StatusBadge(status: post['status'] as String),
                          const SizedBox(width: 6),
                          Text(formatPrice(post['price'] as int), style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Text(formatPostedAt(row.createdAt), style: theme.textTheme.bodySmall?.copyWith(color: cs.outline)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
