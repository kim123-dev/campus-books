import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../posts/post_card.dart';
import '../posts/post_format.dart';
import '../posts/post_models.dart';
import '../providers.dart';
import '../widgets/report_dialog.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';

/// 판매자 프로필: 닉네임·재학생 인증 배지·매너 학점(4.5 만점)·판매 중인 글·받은 거래 후기.
class UserProfileScreen extends ConsumerStatefulWidget {
  const UserProfileScreen({super.key, required this.userId});

  final int userId;

  @override
  ConsumerState<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends ConsumerState<UserProfileScreen> {
  static const _maxGpa = 4.5;

  Map<String, dynamic>? _profile;
  List<PostSummary> _posts = const [];
  List<Map<String, dynamic>> _reviews = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _profile == null;
      _error = null;
    });
    try {
      final dio = ref.read(dioProvider);
      final results = await Future.wait<dynamic>([
        dio.get<dynamic>('/users/${widget.userId}'),
        dio.get<dynamic>('/users/${widget.userId}/posts', queryParameters: {'page': 1, 'size': 20}),
        dio.get<dynamic>('/users/${widget.userId}/reviews', queryParameters: {'page': 1, 'size': 20}),
      ]);
      if (!mounted) return;
      final profile = results[0].data as Map<String, dynamic>;
      final postPage = PostPage.fromJson(results[1].data as Map<String, dynamic>);
      final reviews = ((results[2].data as Map)['items'] as List).cast<Map<String, dynamic>>();
      setState(() {
        _profile = profile;
        _posts = postPage.items;
        _reviews = reviews;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(title: Text(profile != null ? '${profile['nickname']}님 프로필' : '프로필')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const DetailSkeleton()
            : _error != null
                ? ErrorView(message: _error!, onRetry: _load)
                : _content(profile!),
      ),
    );
  }

  Widget _content(Map<String, dynamic> profile) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final manner = profile['manner'] as Map<String, dynamic>;
    final gpa = (manner['gpa'] as num).toDouble();
    final grade = manner['grade'] as String;
    final good = manner['good'] as int;
    final bad = manner['bad'] as int;
    final total = manner['total'] as int;
    final imageBase = ref.watch(dioProvider).options.baseUrl;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 12, bottom: 28),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            color: cs.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: cs.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${profile['nickname']}',
                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (profile['campus_verified'] == true) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '재학생 인증',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text('매너 학점', style: theme.textTheme.bodyMedium?.copyWith(color: cs.outline)),
                      const SizedBox(width: 8),
                      Text(
                        gpa.toStringAsFixed(1),
                        style: theme.textTheme.titleLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                      ),
                      Text(' / ${_maxGpa.toStringAsFixed(1)}  ($grade)', style: theme.textTheme.bodyMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: (gpa / _maxGpa).clamp(0.0, 1.0),
                      minHeight: 8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    total == 0 ? '아직 받은 거래 후기가 없어 기본 학점이 표시됩니다.' : '좋아요 $good · 아쉬워요 $bad',
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
          child: Text('판매 중인 글 ${_posts.length}개', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (_posts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text('판매 중인 글이 없습니다.', style: TextStyle(color: cs.outline)),
          )
        else
          for (final post in _posts)
            PostCard(
              post: post,
              imageBase: imageBase,
              onTap: () => context.push('/posts/${post.id}'),
            ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
          child: Text('받은 거래 후기 ${_reviews.length}개', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (_reviews.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text('아직 받은 후기가 없습니다.', style: TextStyle(color: cs.outline)),
          )
        else
          for (final r in _reviews)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Material(
                color: cs.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: cs.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            r['rating'] == 'GOOD' ? '좋아요' : '아쉬워요',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: r['rating'] == 'GOOD' ? cs.primary : cs.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('${r['reviewer_nickname']}', style: theme.textTheme.bodySmall?.copyWith(color: cs.outline)),
                          const Spacer(),
                          Text(
                            formatPostedAt(parseServerTime(r['created_at'] as String)),
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                          ),
                          if (ref.watch(sessionProvider).signedIn && r['is_mine'] != true)
                            IconButton(
                              key: Key('report-review-${r['id']}'),
                              tooltip: '후기 신고',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              icon: Icon(Icons.flag_outlined, size: 16, color: cs.outline),
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (_) => ReportDialog(
                                    title: '거래 후기 신고',
                                    onSubmit: (reason, desc) => ref.read(dioProvider).post<dynamic>(
                                      '/reviews/${r['id']}/reports',
                                      data: {
                                        'reason': reason,
                                        if (desc != null && desc.trim().isNotEmpty) 'description': desc.trim(),
                                      },
                                    ),
                                  ),
                                );
                                if (ok == true && mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('후기 신고가 접수되었습니다.')),
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                      if ((((r['content'] ?? r['comment']) as String?) ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text((r['content'] ?? r['comment']) as String, style: theme.textTheme.bodyMedium),
                      ],
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
