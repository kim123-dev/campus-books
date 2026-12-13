import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../api/api_error.dart';
import '../l10n.dart';
import '../posts/post_actions.dart';
import '../posts/post_card.dart';
import '../posts/post_events.dart';
import '../posts/post_format.dart';
import '../posts/post_models.dart';
import '../providers.dart';
import '../widgets/report_dialog.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';
import 'photo_viewer_screen.dart';

/// 판매글 상세. 로그인하지 않아도 볼 수 있다(웹과 같음). 쪽지·찜은 2차 범위라 "준비 중".
/// 내 글이면 수정·판매 상태 변경·삭제를 바로 할 수 있다.
class PostDetailScreen extends ConsumerStatefulWidget {
  const PostDetailScreen({super.key, required this.postId, this.initialPost});

  final int postId;
  final PostSummary? initialPost;

  @override
  ConsumerState<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends ConsumerState<PostDetailScreen> {
  PostDetail? _post;
  PriceStats? _priceStats;
  List<PostSummary> _similarPosts = const [];
  String? _translatedTitle;
  String? _translatedDescription;
  bool _showTranslated = false;
  bool _translating = false;
  int? _myId;
  ApiError? _error;
  bool _loading = true;
  int _photoIndex = 0;
  // 상태 변경·삭제 중(버튼을 두 번 누르지 않게)
  bool _busy = false;
  late final PostEvents _events;

  @override
  void initState() {
    super.initState();
    // 목록에서 전달받은 요약 정보가 있으면 서버 응답 전에 즉시 렌더링한다.
    if (widget.initialPost != null) {
      _post = PostDetail.fromSummary(widget.initialPost!);
    }
    _load();
    // 수정 화면이나 내 글 목록에서 바꾼 내용을 다시 열지 않아도 보여준다.
    _events = ref.read(postEventsProvider)..addListener(_onPostEvent);
  }

  @override
  void dispose() {
    _events.removeListener(_onPostEvent);
    super.dispose();
  }

  void _onPostEvent() {
    final event = _events.value;
    if (event == null || event.id != widget.postId || event.kind != PostEventKind.updated) return;
    setState(() {
      _post = event.post;
      // 사진이 바뀌었을 수 있어 첫 장부터 다시 보여준다(사진 줄은 사진 번호를 key로 새로 만든다).
      _photoIndex = 0;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<Object?>([
        ref.read(postApiProvider).detail(widget.postId),
        // 내 글인지 알려고. 로그인하지 않았으면 null.
        ref.read(authServiceProvider).myId(),
      ]);
      if (!mounted) return;
      final loadedPost = results[0] as PostDetail;
      setState(() {
        _post = loadedPost;
        _myId = results[1] as int?;
      });
      _loadPriceStats(loadedPost);
      _loadSimilarPosts(loadedPost.id);
    } catch (e) {
      if (!mounted) return;
      final error = ApiError.from(e);
      setState(() {
        _error = error;
        if (error.status == 404) _post = null;
      });
      // 이미 지워진 글이면 목록에 남아 있지 않게 알린다.
      if (error.status == 404) ref.read(postEventsProvider).emit(PostEvent.deleted(widget.postId));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadPriceStats(PostDetail post) async {
    final stats = await ref.read(postApiProvider).priceStats(post.bookTitle, excludePostId: post.id);
    if (mounted) setState(() => _priceStats = stats);
  }

  Future<void> _loadSimilarPosts(int postId) async {
    final items = await ref.read(postApiProvider).similarPosts(postId);
    if (mounted) setState(() => _similarPosts = items);
  }

  Future<void> _toggleTranslate(PostDetail post, AppLang lang) async {
    if (_showTranslated) {
      setState(() => _showTranslated = false);
      return;
    }
    if (_translatedTitle != null) {
      setState(() => _showTranslated = true);
      return;
    }
    if (_translating) return;
    setState(() => _translating = true);
    final target = switch (lang) {
      AppLang.en => 'en',
      AppLang.zh => 'zh-CN',
      AppLang.ko => 'ko',
    };
    final desc = (post.description ?? '').trim();
    final texts = [post.title, if (desc.isNotEmpty) desc];
    final translated = await ref.read(postApiProvider).translate(texts, target);
    if (!mounted) return;
    setState(() {
      _translating = false;
      if (translated != null && translated.isNotEmpty) {
        _translatedTitle = translated[0];
        _translatedDescription = translated.length > 1 ? translated[1] : null;
        _showTranslated = true;
      }
    });
    if (translated == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('번역에 실패했습니다. 잠시 후 다시 시도해 주세요.')));
    }
  }

  /// 찜 추가·해제 토글(낙관적 UI: 즉시 반영하고 실패 시 롤백).
  Future<void> _toggleWishlist(PostDetail post) async {
    final next = !post.isWishlisted;
    setState(() => _post = post.withWishlisted(next));
    try {
      final api = ref.read(postApiProvider);
      if (next) {
        await api.addWishlist(post.id);
      } else {
        await api.removeWishlist(post.id);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _post = post);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  /// 판매글 끌올(72시간 쿨다운).
  Future<void> _bumpPost(PostDetail post) async {
    try {
      final updated = await ref.read(postApiProvider).bump(post.id);
      if (!mounted) return;
      setState(() => _post = updated);
      ref.read(postEventsProvider).emit(PostEvent.updated(updated));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('판매글을 맨 위로 올렸습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  /// 판매자에게 쪽지 보내기. 기존 대화방이 있으면 서버가 그 방을 돌려준다.
  Future<void> _startChat(PostDetail post) async {
    try {
      final conv = await ref.read(chatApiProvider).startConversation(post.id);
      if (!mounted) return;
      await context.push('/chat/${conv.id}');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  Future<void> _reportPost(PostDetail post) async {
    final reported = await showDialog<bool>(
      context: context,
      builder: (_) => ReportDialog(
        title: '판매글 신고',
        onSubmit: (reason, desc) => ref.read(dioProvider).post<dynamic>(
          '/posts/${post.id}/reports',
          data: {
            'reason': reason,
            if (desc != null && desc.trim().isNotEmpty) 'description': desc.trim(),
          },
        ),
      ),
    );
    if (reported == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('판매글 신고가 접수되었습니다.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;
    final canReport = post != null && ref.watch(sessionProvider).signedIn && _myId != null && post.sellerId != _myId;
    return ValueListenableBuilder<AppLang>(
      valueListenable: ref.watch(localeProvider),
      builder: (context, lang, _) => Scaffold(
        appBar: AppBar(
          title: Text(tr(lang, 'post.title')),
          actions: [
            if (post != null)
              IconButton(
                key: const Key('translate-post-btn'),
                tooltip: _showTranslated ? '원문 보기' : '번역하기',
                onPressed: _translating ? null : () => _toggleTranslate(post, lang),
                icon: _translating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        Icons.translate,
                        color: _showTranslated ? Theme.of(context).colorScheme.primary : null,
                      ),
              ),
            if (post != null)
              IconButton(
                key: const Key('share-post-btn'),
                tooltip: '공유',
                onPressed: () {
                  final base = ref.read(dioProvider).options.baseUrl;
                  SharePlus.instance.share(
                    ShareParams(
                      text: '${post.title} (${formatPrice(post.price)})\n$base/static/post.html?id=${post.id}',
                    ),
                  );
                },
                icon: const Icon(Icons.share_outlined),
              ),
            if (canReport)
              IconButton(
                key: const Key('report-post-btn'),
                tooltip: '판매글 신고',
                onPressed: () => _reportPost(post),
                icon: const Icon(Icons.flag_outlined),
              ),
          ],
        ),
        body: post != null
            ? RefreshIndicator(onRefresh: _load, child: _content(post))
            : _loading
                ? const DetailSkeleton()
                : _error?.status == 404
                    ? MessageView(
                        icon: Icons.search_off,
                        title: '글을 찾을 수 없습니다',
                        body: _error!.message,
                        action: FilledButton(
                          onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
                          child: const Text('목록으로'),
                        ),
                      )
                    : ErrorView(message: _error?.message ?? '', onRetry: _load),
        bottomNavigationBar: post == null ? null : _actions(post, lang),
      ),
    );
  }

  Widget _content(PostDetail post) {
    final theme = Theme.of(context);
    final imageBase = ref.watch(dioProvider).options.baseUrl;
    final lang = ref.watch(localeProvider).value;
    final info = <(String, String)>[
      ('교재명', post.bookTitle),
      if (post.courseName != null) ('과목', post.courseName!),
      ('책 상태', conditionLabels[post.condition] ?? post.condition),
      if (post.schoolName != null) ('학교', post.schoolName!),
      if (post.location != null) ('거래 동네', '📍 ${post.location!.regionName}'),
      ('올린 시간', formatPostedAt(post.createdAt)),
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        _photos(post, imageBase),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                key: const Key('seller-profile-link'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => context.push('/users/${post.sellerId}'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.person_outline, size: 20),
                      const SizedBox(width: 6),
                      Flexible(child: Text(post.sellerNickname, style: theme.textTheme.titleSmall)),
                      if (post.sellerCampusVerified) ...[
                        const SizedBox(width: 6),
                        Container(
                          key: const Key('campus-verified-badge'),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '재학생 인증',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Icon(Icons.chevron_right, size: 18, color: theme.colorScheme.outline),
                    ],
                  ),
                ),
              ),
              const Divider(height: 24),
              StatusBadge(status: post.status),
              const SizedBox(height: 8),
              Text(
                _showTranslated && _translatedTitle != null ? _translatedTitle! : post.title,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(formatPrice(post.price), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              if (_priceStats != null && _priceStats!.avgPrice != null) ...[
                const SizedBox(height: 10),
                Container(
                  key: const Key('detail-price-stats'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(Icons.insights_outlined, size: 16, color: theme.colorScheme.primary),
                      Text(
                        '비슷한 교재 평균 ${formatPrice(_priceStats!.avgPrice!)} '
                        '(${formatPrice(_priceStats!.minPrice ?? _priceStats!.avgPrice!)}~'
                        '${formatPrice(_priceStats!.maxPrice ?? _priceStats!.avgPrice!)} · ${_priceStats!.count}건)',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (post.price > 0 && post.price < _priceStats!.avgPrice!)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '평균보다 저렴해요',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.green.shade700,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              for (final (label, value) in info)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 72,
                        child: Text(label, style: TextStyle(color: theme.colorScheme.outline)),
                      ),
                      Expanded(child: Text(value)),
                    ],
                  ),
                ),
              if (_loading && post.description == null) ...[
                const Divider(height: 24),
                Container(
                  height: 14,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 14,
                  width: 200,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ] else if ((post.description ?? '').trim().isNotEmpty) ...[
                const Divider(height: 24),
                Text(
                  _showTranslated && _translatedDescription != null ? _translatedDescription! : post.description!,
                  style: theme.textTheme.bodyLarge,
                ),
              ],
              if (_similarPosts.isNotEmpty) ...[
                const Divider(height: 32),
                _similarSection(theme, imageBase, lang),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 같은 과목·교재명·학과의 판매 중 비슷한 교재 추천 카드 목록.
  Widget _similarSection(ThemeData theme, String imageBase, AppLang lang) {
    final cs = theme.colorScheme;
    return Column(
      key: const Key('similar-posts-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(lang, 'detail.similar_title'),
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        for (final item in _similarPosts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: cs.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: cs.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('similar-post-${item.id}'),
                onTap: () => context.push('/posts/${item.id}', extra: item),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: item.thumbnailUrl != null
                              ? CachedNetworkImage(
                                  imageUrl: '$imageBase${item.thumbnailUrl}',
                                  fit: BoxFit.cover,
                                  placeholder: (_, _) => ColoredBox(color: cs.surfaceContainerHighest),
                                  errorWidget: (_, _, _) => ColoredBox(
                                    color: cs.surfaceContainerHighest,
                                    child: Icon(Icons.menu_book_outlined, color: cs.outline, size: 20),
                                  ),
                                )
                              : ColoredBox(
                                  color: cs.surfaceContainerHighest,
                                  child: Icon(Icons.menu_book_outlined, color: cs.outline, size: 20),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.bookTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              formatPrice(item.price),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: cs.outline, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 사진: 좌우로 넘기고, 누르면 전체 화면에서 확대
  Widget _photos(PostDetail post, String imageBase) {
    if (post.images.isEmpty) {
      return AspectRatio(
        aspectRatio: 4 / 3,
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(child: Text('사진이 없습니다')),
        ),
      );
    }
    final urls = [for (final image in post.images) '$imageBase${image.url}'];
    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        children: [
          PageView.builder(
            key: ValueKey(post.images.map((image) => image.id).join(',')),
            itemCount: urls.length,
            onPageChanged: (index) => setState(() => _photoIndex = index),
            itemBuilder: (context, index) => GestureDetector(
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => PhotoViewerScreen(urls: urls, initialIndex: index),
              )),
              child: Semantics(
                label: '사진 ${index + 1}/${urls.length}, 눌러서 크게 보기',
                child: index == 0
                    ? Hero(
                        tag: 'post-thumb-${post.id}',
                        child: CachedNetworkImage(
                          imageUrl: urls[index],
                          fit: BoxFit.cover,
                          placeholder: (_, _) => const ColoredBox(color: Colors.black12),
                          errorWidget: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined)),
                        ),
                      )
                    : CachedNetworkImage(
                        imageUrl: urls[index],
                        fit: BoxFit.cover,
                        placeholder: (_, _) => const ColoredBox(color: Colors.black12),
                        errorWidget: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined)),
                      ),
              ),
            ),
          ),
          if (urls.length > 1)
            Positioned(
              right: 12,
              bottom: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Text('${_photoIndex + 1} / ${urls.length}', style: const TextStyle(color: Colors.white)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 내 글: 수정(판매 완료면 숨기고 안내), 끌올, 판매 상태 변경, 삭제
  Widget _ownerActions(PostDetail post, AppLang lang) {
    final sold = post.status == 'SOLD';
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sold)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(soldNotice, style: theme.textTheme.bodySmall),
          ),
        Row(
          children: [
            if (!sold) ...[
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('edit-post'),
                  onPressed: _busy ? null : () => context.push('/posts/${post.id}/edit'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(tr(lang, 'post.edit')),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                key: const Key('bump-post'),
                onPressed: _busy ? null : () => _run(() => _bumpPost(post)),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                icon: const Icon(Icons.vertical_align_top, size: 18),
                label: Text(tr(lang, 'post.bump')),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('change-status'),
                // 판매 완료는 되돌리기 하나뿐이라 고르는 창 없이 바로 확인 창으로 간다.
                onPressed: _busy
                    ? null
                    : () => _run(() => sold ? changePostStatus(context, ref, post, 'ON_SALE') : chooseStatus(context, ref, post)),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                icon: const Icon(Icons.swap_horiz, size: 18),
                label: Text(sold ? tr(lang, 'post.revert_sale') : tr(lang, 'post.change_status')),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              key: const Key('delete-post'),
              tooltip: '삭제',
              color: theme.colorScheme.error,
              onPressed: _busy ? null : () => _run(() => deletePost(context, ref, post.id)),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ],
    );
  }

  /// 아래 버튼: 내 글이면 관리 버튼, 로그인 안 했으면 로그인 안내(웹과 같음), 아니면 찜·쪽지
  Widget _actions(PostDetail post, AppLang lang) {
    final signedIn = ref.read(sessionProvider).signedIn;
    final Widget row;
    if (_myId != null && _myId == post.sellerId) {
      row = _ownerActions(post, lang);
    } else if (!signedIn) {
      row = FilledButton(onPressed: () => context.push('/login'), child: const Text('로그인하고 문의하기'));
    } else {
      row = Row(
        children: [
          OutlinedButton.icon(
            key: const Key('toggle-wishlist'),
            onPressed: _busy ? null : () => _run(() => _toggleWishlist(post)),
            icon: Icon(
              post.isWishlisted ? Icons.favorite : Icons.favorite_border,
              color: post.isWishlisted ? Theme.of(context).colorScheme.error : null,
            ),
            label: Text(post.isWishlisted ? '찜됨' : '찜'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              key: const Key('start-chat'),
              onPressed: _busy ? null : () => _run(() => _startChat(post)),
              icon: const Icon(Icons.mail_outline),
              label: const Text('쪽지 보내기'),
            ),
          ),
        ],
      );
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: SizedBox(width: double.infinity, child: row),
      ),
    );
  }
}
