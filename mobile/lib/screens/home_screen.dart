import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../posts/post_api.dart';
import '../posts/post_card.dart';
import '../posts/post_events.dart';
import '../posts/post_feed.dart';
import '../providers.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';

/// 홈: 검색, 판매 완료 보기, 글 목록(무한 스크롤, 당겨서 새로고침). 로그인하지 않아도 볼 수 있다(웹과 같음).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final PostFeed _feed;
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    final api = ref.read(postApiProvider);
    _feed = PostFeed(api.list)..refresh();
    _scroll.addListener(_maybeLoadMore);
    // 다른 화면에서 글을 쓰거나 바꾸거나 지우면 목록에 바로 반영한다.
    _events = ref.read(postEventsProvider)..addListener(_onPostEvent);
  }

  late final PostEvents _events;

  void _onPostEvent() {
    final event = _events.value;
    if (event != null) _feed.apply(event);
  }

  @override
  void dispose() {
    _events.removeListener(_onPostEvent);
    _feed.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 끝에서 화면 하나 높이쯤 남으면 다음 페이지를 미리 받는다.
  void _maybeLoadMore() {
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - position.viewportDimension) _feed.loadMore();
  }

  Future<void> _openFilterSheet() async {
    final result = await showModalBottomSheet<PostQuery>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(initial: _feed.query),
    );
    if (result != null && mounted) {
      _feed.setQuery(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final imageBase = ref.watch(dioProvider).options.baseUrl;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Icon(Icons.menu_book_rounded, color: Colors.white, size: 17),
            ),
            const SizedBox(width: 8),
            Text(
              'Campus Books',
              style: TextStyle(
                color: cs.primary,
                fontWeight: FontWeight.w700,
                fontSize: 19,
                letterSpacing: -0.3,
              ),
            ),
          ],
        ),
        actions: [
          if (ref.watch(sessionProvider).signedIn)
            IconButton(
              key: const Key('open-alerts'),
              tooltip: '알림',
              onPressed: () => context.push('/alerts'),
              icon: const Icon(Icons.notifications_none_outlined),
            ),
          Builder(
            builder: (context) {
              final isDark = Theme.of(context).brightness == Brightness.dark;
              return IconButton(
                key: const Key('toggle-theme'),
                tooltip: isDark ? '라이트 모드로 전환' : '다크 모드로 전환',
                onPressed: () => ref.read(themeModeProvider).toggle(Theme.of(context).brightness),
                icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              );
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(106),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('search'),
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: '교재명, 과목명',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          suffixIcon: ListenableBuilder(
                            listenable: _search,
                            builder: (context, _) => _search.text.isEmpty
                                ? const SizedBox.shrink()
                                : IconButton(
                                    tooltip: '지우기',
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _search.clear();
                                      _feed.searchNow('');
                                    },
                                  ),
                          ),
                        ),
                        onChanged: _feed.setSearchText,
                        onSubmitted: _feed.searchNow,
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => _feed.searchNow(_search.text),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(46, 46),
                        padding: EdgeInsets.zero,
                      ),
                      child: const Icon(Icons.search, size: 20),
                    ),
                    const SizedBox(width: 6),
                    ListenableBuilder(
                      listenable: _feed,
                      builder: (context, _) => OutlinedButton.icon(
                        key: const Key('open-filter'),
                        onPressed: _openFilterSheet,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(68, 46),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          foregroundColor: _feed.query.hasAdvancedFilters ? cs.primary : cs.onSurface,
                          side: BorderSide(
                            color: _feed.query.hasAdvancedFilters ? cs.primary : cs.outlineVariant,
                          ),
                        ),
                        icon: const Icon(Icons.tune, size: 18),
                        label: const Text('필터'),
                      ),
                    ),
                  ],
                ),
                ListenableBuilder(
                  listenable: _feed,
                  builder: (context, _) => SwitchListTile(
                    key: const Key('include-sold'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text('판매 완료 글도 보기', style: TextStyle(fontSize: 13, color: cs.outline)),
                    value: _feed.query.includeSold,
                    onChanged: _feed.setIncludeSold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: ListenableBuilder(
        listenable: _feed,
        builder: (context, _) => RefreshIndicator(
          onRefresh: _feed.refresh,
          child: _body(imageBase),
        ),
      ),
    );
  }

  Widget _body(String imageBase) {
    final feed = _feed;
    // 첫 페이지를 받는 중(검색을 바꾼 직후 포함)
    if (!feed.loaded && feed.loading) return const PostListSkeleton();
    if (!feed.loaded && feed.error != null) {
      return ErrorView(message: feed.error!.message, onRetry: feed.refresh);
    }
    if (feed.loaded && feed.items.isEmpty) {
      final searching = feed.query.q.trim().isNotEmpty;
      return MessageView(
        icon: Icons.menu_book_outlined,
        title: searching ? '검색 결과가 없습니다' : '아직 올라온 글이 없습니다',
        body: searching
            ? '다른 검색어로 찾아보세요.${feed.query.includeSold ? '' : ' 판매 완료 글은 숨겨져 있어요.'}'
            : null,
      );
    }
    return ListView.builder(
      key: const Key('post-list'),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 10, bottom: 16),
      itemCount: feed.items.length + 1,
      itemBuilder: (context, index) {
        if (index == feed.items.length) return _footer();
        final post = feed.items[index];
        return PostCard(post: post, imageBase: imageBase, onTap: () => context.push('/posts/${post.id}'));
      },
    );
  }

  /// 목록 끝: 더 받는 중 / 다시 시도 / 끝
  Widget _footer() {
    final feed = _feed;
    if (feed.loadingMore) {
      return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
    }
    if (feed.moreError != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(feed.moreError!.message, textAlign: TextAlign.center),
            TextButton(onPressed: feed.loadMore, child: const Text('다시 시도')),
          ],
        ),
      );
    }
    if (feed.hasMore) {
      // 목록이 화면보다 짧아 스크롤할 수 없을 때도 이어 받도록 그려질 때 한 번 부른다.
      WidgetsBinding.instance.addPostFrameCallback((_) => feed.loadMore());
      return const SizedBox(height: 48);
    }
    return const SizedBox(height: 24);
  }
}

/// 홈 필터 바텀 시트. 시트 닫힘 애니메이션이 끝난 뒤 컨트롤러를 안전하게 정리하려고 별도 위젯으로 분리한다.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial});

  final PostQuery initial;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String _status;
  late String _sort;
  late final TextEditingController _courseCtrl;
  late final TextEditingController _minCtrl;
  late final TextEditingController _maxCtrl;

  @override
  void initState() {
    super.initState();
    _status = widget.initial.status ?? '';
    _sort = widget.initial.sort ?? 'latest';
    _courseCtrl = TextEditingController(text: widget.initial.courseName ?? '');
    _minCtrl = TextEditingController(text: widget.initial.minPrice?.toString() ?? '');
    _maxCtrl = TextEditingController(text: widget.initial.maxPrice?.toString() ?? '');
  }

  @override
  void dispose() {
    _courseCtrl.dispose();
    _minCtrl.dispose();
    _maxCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('필터', style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                IconButton(
                  tooltip: '닫기',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('filter-sort'),
              initialValue: _sort,
              decoration: const InputDecoration(labelText: '정렬', isDense: true),
              items: const [
                DropdownMenuItem(value: 'latest', child: Text('최신순')),
                DropdownMenuItem(value: 'price_asc', child: Text('낮은 가격순')),
                DropdownMenuItem(value: 'price_desc', child: Text('높은 가격순')),
              ],
              onChanged: (v) => setState(() => _sort = v ?? 'latest'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('filter-status'),
                    initialValue: _status,
                    decoration: const InputDecoration(labelText: '판매 상태', isDense: true),
                    items: const [
                      DropdownMenuItem(value: '', child: Text('전체')),
                      DropdownMenuItem(value: 'ON_SALE', child: Text('판매 중')),
                      DropdownMenuItem(value: 'RESERVED', child: Text('예약 중')),
                      DropdownMenuItem(value: 'SOLD', child: Text('판매 완료')),
                    ],
                    onChanged: (v) => setState(() => _status = v ?? ''),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: const Key('filter-course'),
                    controller: _courseCtrl,
                    decoration: const InputDecoration(
                      labelText: '과목명',
                      hintText: '예: 자료구조',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('filter-min-price'),
                    controller: _minCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '최소 가격 (원)', isDense: true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: const Key('filter-max-price'),
                    controller: _maxCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '최대 가격 (원)', isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('filter-reset'),
                    onPressed: () => Navigator.of(context).pop(PostQuery(q: widget.initial.q)),
                    child: const Text('초기화'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    key: const Key('filter-apply'),
                    onPressed: () {
                      final minP = int.tryParse(_minCtrl.text.trim());
                      final maxP = int.tryParse(_maxCtrl.text.trim());
                      final course = _courseCtrl.text.trim();
                      Navigator.of(context).pop(
                        widget.initial.copyWith(
                          status: _status.isEmpty ? null : _status,
                          clearStatus: _status.isEmpty,
                          courseName: course.isEmpty ? null : course,
                          clearCourseName: course.isEmpty,
                          minPrice: minP,
                          clearMinPrice: minP == null,
                          maxPrice: maxP,
                          clearMaxPrice: maxP == null,
                          sort: _sort == 'latest' ? null : _sort,
                          clearSort: _sort == 'latest',
                        ),
                      );
                    },
                    child: const Text('적용'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
