import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_service.dart';
import '../l10n.dart';
import '../local_prefs.dart';
import '../posts/post_api.dart';
import '../posts/post_card.dart';
import '../posts/post_events.dart';
import '../posts/post_feed.dart';
import '../posts/post_format.dart';
import '../posts/post_models.dart';
import '../providers.dart';
import '../widgets/location_sheet.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';
import 'barcode_scanner_screen.dart';

/// 홈: 검색, 판매 완료 보기, 글 목록(무한 스크롤, 당겨서 새로고침). 로그인하지 않아도 볼 수 있다(웹과 같음).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final PostFeed _feed;
  late final LocalPrefs _prefs;
  late final Session _session;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  int? _mySchoolId;
  String? _myDepartmentName;
  PostLocation? _myLocation;
  double? _radiusKm;

  @override
  void initState() {
    super.initState();
    final api = ref.read(postApiProvider);
    _feed = PostFeed(api.list)..refresh();
    _prefs = ref.read(localPrefsProvider)..ensureLoaded();
    _session = ref.read(sessionProvider)..addListener(_onSessionChanged);
    _scroll.addListener(_maybeLoadMore);
    // 다른 화면에서 글을 쓰거나 바꾸거나 지우면 목록에 바로 반영한다.
    _events = ref.read(postEventsProvider)..addListener(_onPostEvent);
    _loadMySchool();
    _loadMyLocation();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.signedIn) {
      _loadMySchool();
      _loadMyLocation();
      ref.read(alertUnreadCountProvider).refresh();
    } else {
      setState(() {
        _mySchoolId = null;
        _myDepartmentName = null;
      });
      if (_feed.query.schoolId != null || _feed.query.departmentName != null) {
        _feed.setQuery(_feed.query.copyWith(clearSchoolId: true, clearDepartmentName: true));
      }
    }
  }

  Future<void> _loadMySchool() async {
    if (!ref.read(sessionProvider).signedIn) return;
    try {
      final info = await ref.read(postApiProvider).mySchoolInfo();
      if (!mounted) return;
      if (info.schoolId != null || info.departmentName != null) {
        setState(() {
          _mySchoolId = info.schoolId;
          _myDepartmentName = info.departmentName;
        });
      }
    } catch (_) {
      // 학교·학과 조회 실패는 퀵 칩만 숨기고 무시
    }
  }

  /// 저장된 내 동네(로컬·서버)와 반경 설정을 불러와 목록 쿼리에 반영한다.
  Future<void> _loadMyLocation() async {
    final storedLoc = await _prefs.loadLocation();
    final storedRadius = await _prefs.loadRadiusKm();
    PostLocation? loc = storedLoc != null ? PostLocation.fromJson(storedLoc) : null;
    if (_session.signedIn) {
      final serverLoc = await ref.read(postApiProvider).myLocation();
      if (serverLoc != null) {
        loc = serverLoc;
        await _prefs.saveLocation({...serverLoc.toJson(), 'verified': serverLoc.verified});
      }
    }
    if (!mounted || loc == null) return;
    setState(() {
      _myLocation = loc;
      _radiusKm = storedRadius;
    });
    _feed.setQuery(_feed.query.copyWith(
      lat: loc.lat,
      lng: loc.lng,
      radiusKm: storedRadius,
      clearRadius: storedRadius == null,
    ));
  }

  Future<void> _openLocationSheet() async {
    final api = ref.read(postApiProvider);
    final picked = await showLocationPickerSheet(context, api: api, current: _myLocation);
    if (picked == null || !mounted) return;
    if (picked.cleared) {
      if (_session.signedIn) await api.clearMyLocation();
      await _prefs.saveLocation(null);
      await _prefs.saveRadiusKm(null);
      if (!mounted) return;
      setState(() {
        _myLocation = null;
        _radiusKm = null;
      });
      _feed.setQuery(_feed.query.copyWith(
        clearCoords: true,
        clearRadius: true,
        clearSort: _feed.query.sort == 'distance',
      ));
      return;
    }
    final loc = picked.location;
    if (loc == null) return;
    PostLocation saved = loc;
    if (_session.signedIn) {
      try {
        saved = await api.saveMyLocation(loc, verified: false);
      } catch (_) {
        // 서버 저장 실패 시에도 로컬로 즉시 반영
      }
    }
    await _prefs.saveLocation({...saved.toJson(), 'verified': saved.verified});
    if (!mounted) return;
    setState(() => _myLocation = saved);
    _feed.setQuery(_feed.query.copyWith(
      lat: saved.lat,
      lng: saved.lng,
      radiusKm: _radiusKm,
      clearRadius: _radiusKm == null,
    ));
  }

  void _selectRadius(double? km) {
    if (_myLocation == null) return;
    setState(() => _radiusKm = km);
    _prefs.saveRadiusKm(km);
    _feed.setQuery(_feed.query.copyWith(
      lat: _myLocation!.lat,
      lng: _myLocation!.lng,
      radiusKm: km,
      clearRadius: km == null,
    ));
  }

  Future<void> _scanBarcodeToSearch() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    var keyword = code.trim();
    if (_session.signedIn) {
      try {
        final info = await ref.read(postApiProvider).lookupIsbn(keyword);
        final title = (info['book_title'] as String?)?.trim();
        if (title != null && title.isNotEmpty) keyword = title;
      } catch (_) {
        // ISBN 조회 실패 시 스캔한 번호 그대로 검색
      }
    }
    if (!mounted) return;
    _search.text = keyword;
    _runSearch(keyword);
  }

  void _toggleMyDepartment() {
    final name = _myDepartmentName;
    if (name == null || name.isEmpty) return;
    final active = _feed.query.departmentName == name;
    _feed.setQuery(_feed.query.copyWith(departmentName: active ? null : name, clearDepartmentName: active));
  }

  void _runSearch(String text) {
    final trimmed = text.trim();
    if (trimmed.isNotEmpty) _prefs.addSearch(trimmed);
    _feed.searchNow(text);
  }

  void _toggleMySchool() {
    final id = _mySchoolId;
    if (id == null) return;
    final active = _feed.query.schoolId == id;
    _feed.setQuery(_feed.query.copyWith(schoolId: active ? null : id, clearSchoolId: active));
  }

  void _toggleFreeOnly() {
    final active = _feed.query.maxPrice == 0 && _feed.query.minPrice == null;
    _feed.setQuery(_feed.query.copyWith(maxPrice: active ? null : 0, clearMaxPrice: active));
  }

  late final PostEvents _events;

  void _onPostEvent() {
    final event = _events.value;
    if (event != null) _feed.apply(event);
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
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
    final localeCtrl = ref.watch(localeProvider);
    return ValueListenableBuilder<AppLang>(
      valueListenable: localeCtrl,
      builder: (context, lang, _) => Scaffold(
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
            Flexible(
              child: Text(
                'Campus Books',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (ref.watch(sessionProvider).signedIn)
            ValueListenableBuilder<int>(
              valueListenable: ref.watch(alertUnreadCountProvider),
              builder: (context, alertUnread, _) => IconButton(
                key: const Key('open-alerts'),
                tooltip: '알림',
                onPressed: () async {
                  await context.push('/alerts');
                  if (mounted) ref.read(alertUnreadCountProvider).refresh();
                },
                icon: Badge.count(
                  count: alertUnread,
                  isLabelVisible: alertUnread > 0,
                  maxCount: 99,
                  child: const Icon(Icons.notifications_none_outlined),
                ),
              ),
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
          PopupMenuButton<AppLang>(
            key: const Key('lang-menu'),
            tooltip: tr(lang, 'me.lang'),
            icon: const Icon(Icons.language),
            onSelected: localeCtrl.setLang,
            itemBuilder: (_) => [
              for (final option in AppLang.values)
                PopupMenuItem(
                  value: option,
                  child: Row(
                    children: [
                      Expanded(child: Text(option.label)),
                      if (option == lang) Icon(Icons.check, size: 16, color: cs.primary),
                    ],
                  ),
                ),
            ],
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
                          hintText: tr(lang, 'home.search_hint'),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          suffixIcon: ListenableBuilder(
                            listenable: _search,
                            builder: (context, _) => _search.text.isEmpty
                                ? IconButton(
                                    key: const Key('home-barcode-scan-btn'),
                                    tooltip: 'ISBN 바코드 스캔 검색',
                                    icon: const Icon(Icons.qr_code_scanner, size: 19),
                                    onPressed: _scanBarcodeToSearch,
                                  )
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
                        onSubmitted: _runSearch,
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => _runSearch(_search.text),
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
                        label: Text(tr(lang, 'home.filter')),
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
                    title: Text(tr(lang, 'home.include_sold'), style: TextStyle(fontSize: 13, color: cs.outline)),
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
          child: _body(imageBase, lang),
        ),
      ),
      ),
    );
  }

  Widget _body(String imageBase, AppLang lang) {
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
        title: searching ? tr(lang, 'home.search_empty_title') : tr(lang, 'home.empty_title'),
        body: searching
            ? '다른 검색어로 찾아보세요.${feed.query.includeSold ? '' : ' 판매 완료 글은 숨겨져 있어요.'}'
            : null,
      );
    }
    return Stack(
      children: [
        ListView.builder(
          key: const Key('post-list'),
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(top: 6, bottom: 16),
          itemCount: feed.items.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) return _listHeader(lang);
            if (index == feed.items.length + 1) return _footer();
            final post = feed.items[index - 1];
            return PostCard(
              post: post,
              imageBase: imageBase,
              lang: lang,
              enableHero: true,
              onTap: () {
                _prefs.recordViewedPost(RecentPost(
                  id: post.id,
                  title: post.title,
                  price: post.price,
                  thumbnailUrl: post.thumbnailUrl,
                ));
                context.push('/posts/${post.id}', extra: post);
              },
            );
          },
        ),
        if (feed.loading && feed.items.isNotEmpty)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  /// 퀵 필터 칩(우리 학교만·무료 나눔만), 최근 검색어, 최근 본 교재 레일
  Widget _listHeader(AppLang lang) {
    final cs = Theme.of(context).colorScheme;
    final mySchoolActive = _mySchoolId != null && _feed.query.schoolId == _mySchoolId;
    final myDeptActive = _myDepartmentName != null && _feed.query.departmentName == _myDepartmentName;
    final freeOnlyActive = _feed.query.maxPrice == 0 && _feed.query.minPrice == null;

    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final searches = _prefs.recentSearches;
        final recents = _prefs.recentPosts;
        final searching = _feed.query.q.trim().isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: Row(
                children: [
                  ActionChip(
                    key: const Key('home-location-btn'),
                    avatar: Icon(
                      Icons.location_on_outlined,
                      size: 16,
                      color: _myLocation != null ? cs.primary : cs.onSurfaceVariant,
                    ),
                    label: Text(
                      _myLocation != null
                          ? (_myLocation!.verified ? '${_myLocation!.regionName} ✓' : _myLocation!.regionName)
                          : '내 동네 설정',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _myLocation != null ? cs.primary : null,
                      ),
                    ),
                    side: _myLocation != null ? BorderSide(color: cs.primary) : null,
                    backgroundColor: _myLocation != null ? cs.primaryContainer.withValues(alpha: 0.45) : null,
                    onPressed: _openLocationSheet,
                  ),
                  if (_myLocation != null) ...[
                    const SizedBox(width: 6),
                    for (final km in <double?>[null, 2, 5, 10]) ...[
                      ChoiceChip(
                        key: Key('radius-chip-${km?.toInt() ?? 'all'}'),
                        label: Text(km == null ? '전체' : '${km.toInt()}km'),
                        selected: _radiusKm == km,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => _selectRadius(km),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Row(
                children: [
                  if (_mySchoolId != null) ...[
                    FilterChip(
                      key: const Key('chip-my-school'),
                      label: Text(tr(lang, 'home.my_school')),
                      selected: mySchoolActive,
                      onSelected: (_) => _toggleMySchool(),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (_myDepartmentName != null) ...[
                    FilterChip(
                      key: const Key('chip-my-department'),
                      label: const Text('우리 학과만'),
                      selected: myDeptActive,
                      onSelected: (_) => _toggleMyDepartment(),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilterChip(
                    key: const Key('chip-free-only'),
                    label: Text(tr(lang, 'home.free_only')),
                    selected: freeOnlyActive,
                    onSelected: (_) => _toggleFreeOnly(),
                  ),
                ],
              ),
            ),
            if (searches.isNotEmpty)
              SizedBox(
                key: const Key('recent-searches'),
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: searches.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, i) {
                    final kw = searches[i];
                    return InputChip(
                      label: Text(kw, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _search.text = kw;
                        _runSearch(kw);
                      },
                      onDeleted: () => _prefs.removeSearch(kw),
                    );
                  },
                ),
              ),
            if (recents.isNotEmpty && !searching) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                child: Text(
                  tr(lang, 'home.recent_posts'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.outline),
                ),
              ),
              SizedBox(
                key: const Key('recent-posts'),
                height: 62,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: recents.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final item = recents[i];
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => context.push('/posts/${item.id}'),
                      child: Container(
                        width: 156,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: cs.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: cs.outlineVariant),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              formatPrice(item.price),
                              style: TextStyle(fontSize: 12, color: cs.primary, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
        );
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
                DropdownMenuItem(value: 'distance', child: Text('가까운 순')),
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
