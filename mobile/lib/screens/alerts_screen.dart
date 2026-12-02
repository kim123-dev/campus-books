import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../l10n.dart';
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
        dio.get<dynamic>('/users/me/appointment-reminders').then<dynamic>((r) => r, onError: (_) => null),
      ]);
      if (!mounted) return;

      final notifItems = ((results[0].data as Map)['items'] as List).cast<Map<String, dynamic>>();
      final reviewItems = ((results[1].data as Map)['items'] as List).cast<Map<String, dynamic>>();
      final apptItems = results[2] == null
          ? const <Map<String, dynamic>>[]
          : ((results[2].data as Map)['items'] as List).cast<Map<String, dynamic>>();

      final rows = <_AlertRow>[
        for (final a in apptItems)
          _AlertRow.appointment(
            createdAt: parseServerTime(a['starts_at'] as String),
            conversationId: a['conversation_id'] as int,
            partnerNickname: (a['partner_nickname'] as String?) ?? '',
            postTitle: (a['post_title'] as String?) ?? '',
            placeName: (a['place_name'] as String?) ?? '',
          ),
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

      // 안 읽은 찾는 교재 알림이 있으면 읽음 처리하고 홈 종 배지도 갱신한다.
      if (notifItems.any((item) => item['read_at'] == null)) {
        dio.post<dynamic>('/notifications/read-all').then((_) {
          if (mounted) ref.read(alertUnreadCountProvider).refresh();
        }).catchError((_) {});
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
            (r.isReview || r.isAppointment)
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
      ref.read(alertUnreadCountProvider).refresh();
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
    return ValueListenableBuilder<AppLang>(
      valueListenable: ref.watch(localeProvider),
      builder: (context, lang, _) => Scaffold(
        appBar: AppBar(
          title: Text(tr(lang, 'alerts.title')),
          actions: [
            TextButton(
              key: const Key('alerts-read-all'),
              onPressed: _markAllRead,
              child: Text(tr(lang, 'alerts.read_all')),
            ),
            TextButton(
              key: const Key('open-book-alerts'),
              onPressed: () => context.push('/book-alerts'),
              child: Text(tr(lang, 'alerts.manage')),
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
        isAppointment = false,
        conversationId = null,
        partnerNickname = null,
        postTitle = null,
        daysLeft = null,
        placeName = null;

  const _AlertRow.review({
    required this.createdAt,
    required this.conversationId,
    required this.partnerNickname,
    required this.postTitle,
    required this.daysLeft,
  })  : id = null,
        isReview = true,
        isAppointment = false,
        unread = true,
        keyword = null,
        post = null,
        placeName = null;

  const _AlertRow.appointment({
    required this.createdAt,
    required this.conversationId,
    required this.partnerNickname,
    required this.postTitle,
    required this.placeName,
  })  : id = null,
        isReview = false,
        isAppointment = true,
        unread = true,
        keyword = null,
        post = null,
        daysLeft = null;

  final int? id;
  final bool isReview;
  final bool isAppointment;
  final DateTime createdAt;
  final bool unread;
  final String? keyword;
  final Map<String, dynamic>? post;
  final int? conversationId;
  final String? partnerNickname;
  final String? postTitle;
  final int? daysLeft;
  final String? placeName;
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

    if (row.isAppointment) {
      final dt = row.createdAt;
      final timeStr = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Material(
          key: Key('alert-appt-${row.conversationId}'),
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: cs.primary),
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
                      Icon(Icons.event_available, size: 15, color: cs.primary),
                      const SizedBox(width: 5),
                      Text(
                        '오늘 직거래 약속 · $timeStr',
                        style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${row.partnerNickname}님 · ${row.placeName}',
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if ((row.postTitle ?? '').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(row.postTitle!, style: theme.textTheme.bodySmall?.copyWith(color: cs.outline)),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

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
