import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_error.dart';
import '../auth/auth_service.dart';
import '../l10n.dart';
import '../posts/post_actions.dart';
import '../posts/post_card.dart';
import '../posts/post_events.dart';
import '../posts/post_models.dart';
import '../providers.dart';

/// 내 정보: 닉네임·이메일, 로그아웃, 내 글 목록(판매 상태별로 나눠서, 글마다 수정·상태 변경·삭제).
class MeScreen extends ConsumerStatefulWidget {
  const MeScreen({super.key});

  @override
  ConsumerState<MeScreen> createState() => _MeScreenState();
}

/// 내 글을 나눠 보여줄 순서(웹과 같은 상태 값)
const _statusOrder = ['ON_SALE', 'RESERVED', 'SOLD'];

class _MeScreenState extends ConsumerState<MeScreen> {
  Map<String, dynamic>? _me;
  Map<String, dynamic>? _publicProfile;
  ApiError? _meError;
  List<PostSummary>? _posts;
  ApiError? _postsError;
  List<PostSummary>? _wishlist;
  ApiError? _wishlistError;
  int _tab = 0; // 0: 내 글, 1: 찜한 글
  late final PostEvents _events;
  late final Session _session;

  @override
  void initState() {
    super.initState();
    _session = ref.read(sessionProvider)..addListener(_onSessionChanged);
    if (_session.signedIn) _refresh();
    // 상세·수정 화면이나 글쓰기 탭에서 바꾼 내용을 다시 열지 않아도 반영한다.
    _events = ref.read(postEventsProvider)..addListener(_onPostEvent);
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.signedIn) {
      _refresh();
    } else {
      setState(() {
        _me = null;
        _publicProfile = null;
        _posts = null;
        _wishlist = null;
        _meError = null;
        _postsError = null;
        _wishlistError = null;
      });
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _events.removeListener(_onPostEvent);
    super.dispose();
  }

  void _onPostEvent() {
    final event = _events.value;
    final posts = _posts;
    if (event == null || posts == null) return;
    // 내 글 목록은 판매 완료도 보여주므로 숨길 글이 없다.
    final next = applyPostEvent(posts, event, visible: (_) => true);
    if (next == null) {
      _loadPosts();
    } else {
      setState(() => _posts = next);
    }
  }

  Future<void> _refresh() => Future.wait([
        _loadMe(),
        _loadPosts(),
        if (_tab == 1 || _wishlist != null) _loadWishlist(),
      ]);

  Future<void> _loadWishlist() async {
    try {
      final items = await ref.read(postApiProvider).myWishlist();
      if (!mounted) return;
      setState(() {
        _wishlist = items;
        _wishlistError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _wishlistError = ApiError.from(e));
    }
  }

  Future<void> _loadMe() async {
    try {
      final response = await ref.read(dioProvider).get<dynamic>('/users/me');
      if (!mounted) return;
      final me = response.data as Map<String, dynamic>;
      setState(() {
        _me = me;
        _meError = null;
      });
      final id = me['id'];
      if (id is int) _loadPublicProfile(id);
    } catch (e) {
      if (mounted) setState(() => _meError = ApiError.from(e));
    }
  }

  /// 매너 학점과 좋아요/아쉬워요 통계를 프로필 카드에 표시한다.
  Future<void> _loadPublicProfile(int userId) async {
    try {
      final res = await ref.read(dioProvider).get<dynamic>('/users/$userId');
      if (mounted && res.data is Map) {
        setState(() => _publicProfile = (res.data as Map).cast<String, dynamic>());
      }
    } catch (_) {
      // 보조 정보라 실패해도 내 정보 화면은 그대로 표시
    }
  }

  Future<void> _loadPosts() async {
    try {
      final posts = await ref.read(postApiProvider).myPosts();
      if (!mounted) return;
      setState(() {
        _posts = posts;
        _postsError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _postsError = ApiError.from(e));
    }
  }

  /// 실수로 로그아웃 버튼을 눌러 세션이 끊기는 일을 막기 위해 확인 창을 먼저 띄운다.
  Future<void> _confirmLogout(AppLang lang) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(lang, 'me.logout')),
        content: Text(tr(lang, 'me.logout_confirm_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr(lang, 'me.cancel')),
          ),
          FilledButton(
            key: const Key('confirm-logout-btn'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr(lang, 'me.logout')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(authServiceProvider).logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final localeCtrl = ref.watch(localeProvider);
    return ValueListenableBuilder<AppLang>(
      valueListenable: localeCtrl,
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
              Text(tr(lang, 'me.title')),
            ],
          ),
          actions: [
            TextButton(
              key: const Key('me-logout-btn'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => _confirmLogout(lang),
              child: Text(tr(lang, 'me.logout')),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 28),
            children: [
              _profile(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Row(
                  children: [
                    _TabPillButton(
                      label: tr(lang, 'me.my_posts'),
                      selected: _tab == 0,
                      onTap: () => setState(() => _tab = 0),
                    ),
                    const SizedBox(width: 8),
                    _TabPillButton(
                      label: tr(lang, 'me.wishlist'),
                      selected: _tab == 1,
                      onTap: () {
                        setState(() => _tab = 1);
                        if (_wishlist == null) _loadWishlist();
                      },
                    ),
                  ],
                ),
              ),
              if (_tab == 0) ..._myPosts() else ..._myWishlist(),
              const SizedBox(height: 16),
              if (_me != null) _accountSectionCards(_me!, lang),
              _themeSelector(lang),
              _langSelector(localeCtrl, lang),
              _legalLinks(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profile() {
    if (!_session.signedIn) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final me = _me;
    final profile = _publicProfile;
    String? joined;
    final rawCreated = me?['created_at'];
    if (rawCreated is String && rawCreated.length >= 10) {
      joined = '${rawCreated.substring(0, 10).replaceAll('-', '.')} 가입';
    }
    String? mannerLine;
    if (profile != null) {
      final manner = profile['manner'] as Map<String, dynamic>?;
      final score = ((manner?['gpa'] ?? profile['manner_score']) as num?)?.toDouble();
      final grade = (manner?['grade'] ?? profile['manner_grade']) as String?;
      final good = ((manner?['good'] ?? profile['good_reviews']) as int?) ?? 0;
      final bad = ((manner?['bad'] ?? profile['bad_reviews']) as int?) ?? 0;
      if (score != null) {
        mannerLine = '매너 학점: ${score.toStringAsFixed(1)} / 4.5${grade != null ? ' ($grade)' : ''} · 좋아요 $good · 아쉬워요 $bad';
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: me != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${me['nickname']}',
                            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (me['campus_verified'] == true) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              me['campus_domain'] != null ? '재학생 인증 (${me['campus_domain']})' : '재학생 인증',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      joined != null ? '${me['email']} · $joined' : '${me['email']}',
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                    ),
                    if (mannerLine != null) ...[
                      const SizedBox(height: 6),
                      Text(mannerLine, style: theme.textTheme.bodyMedium),
                    ],
                    if (me['id'] is int) ...[
                      const SizedBox(height: 10),
                      GestureDetector(
                        key: const Key('my-public-profile-link'),
                        onTap: () => context.push('/users/${me['id']}'),
                        child: Text(
                          '내 공개 프로필 보기',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.underline,
                            decorationColor: cs.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                )
              : _meError != null
                  ? Text(_meError!.message)
                  : const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  }

  /// 웹 내 정보 하단과 동일한 12px 둥근 보더 메뉴 카드 + 계정 설정 카드
  Widget _accountSectionCards(Map<String, dynamic> me, AppLang lang) {
    final verified = me['campus_verified'] == true;
    final verifyEnabled = me['campus_verification_enabled'] != false;
    final oauthProviders = (me['oauth_providers'] as List?) ?? const [];
    final isOAuthUser = oauthProviders.isNotEmpty;
    final cs = Theme.of(context).colorScheme;

    Widget navCard({required Key key, required String title, required VoidCallback onTap, bool highlight = false}) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Material(
          color: highlight ? cs.primaryContainer : cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: highlight ? cs.primary : cs.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: highlight ? cs.onPrimaryContainer : cs.onSurface,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: highlight ? cs.onPrimaryContainer : cs.outline),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        navCard(
          key: const Key('book-alerts-btn'),
          title: tr(lang, 'me.book_alerts'),
          onTap: () => context.push('/book-alerts'),
        ),
        navCard(
          key: const Key('blocks-list-btn'),
          title: tr(lang, 'me.blocks'),
          onTap: () => context.push('/blocks'),
        ),
        if (!verified && verifyEnabled)
          navCard(
            key: const Key('campus-verify-btn'),
            title: tr(lang, 'me.campus_verify'),
            onTap: _openCampusVerify,
          ),
        if (me['role'] == 'ADMIN')
          navCard(
            key: const Key('open-admin-btn'),
            title: tr(lang, 'me.admin'),
            onTap: () => context.push('/admin'),
            highlight: true,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
                  Text('계정 설정', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('edit-nickname-btn'),
                        onPressed: () => _openNicknameDialog(me['nickname'] as String? ?? ''),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: Text(tr(lang, 'me.edit_nickname')),
                      ),
                      OutlinedButton.icon(
                        key: const Key('edit-school-btn'),
                        onPressed: _openSchoolDialog,
                        icon: const Icon(Icons.school_outlined, size: 16),
                        label: Text(tr(lang, 'me.edit_school')),
                      ),
                      if (!isOAuthUser)
                        OutlinedButton.icon(
                          key: const Key('edit-password-btn'),
                          onPressed: _openPasswordDialog,
                          icon: const Icon(Icons.lock_outline, size: 16),
                          label: Text(tr(lang, 'me.edit_password')),
                        ),
                      if (!isOAuthUser)
                        OutlinedButton.icon(
                          key: const Key('edit-question-btn'),
                          onPressed: _openSecurityQuestionDialog,
                          icon: const Icon(Icons.help_outline, size: 16),
                          label: Text(tr(lang, 'me.edit_question')),
                        ),
                      TextButton(
                        key: const Key('withdraw-btn'),
                        onPressed: _openWithdrawDialog,
                        style: TextButton.styleFrom(foregroundColor: cs.error),
                        child: Text(tr(lang, 'me.withdraw')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openCampusVerify() async {
    final verified = await showDialog<bool>(
      context: context,
      builder: (_) => _CampusVerifyDialog(dio: ref.read(dioProvider)),
    );
    if (verified == true && mounted) {
      await _loadMe();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('재학생 인증이 완료되었습니다.')),
      );
    }
  }

  Future<void> _openNicknameDialog(String current) async {
    final updated = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _NicknameDialog(dio: ref.read(dioProvider), currentNickname: current),
    );
    if (updated != null && mounted) {
      setState(() => _me = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('닉네임을 변경했습니다.')),
      );
    }
  }

  Future<void> _openWithdrawDialog() async {
    final withdrawn = await showDialog<bool>(
      context: context,
      builder: (_) => _WithdrawDialog(dio: ref.read(dioProvider)),
    );
    if (withdrawn == true && mounted) {
      await ref.read(authServiceProvider).logout();
    }
  }

  Future<void> _openSchoolDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _SchoolChangeDialog(
        dio: ref.read(dioProvider),
        auth: ref.read(authServiceProvider),
        currentSchoolFuture: ref.read(postApiProvider).mySchool(),
      ),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('내 학교를 변경했습니다.')),
      );
    }
  }

  Future<void> _openPasswordDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordChangeDialog(dio: ref.read(dioProvider)),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('비밀번호를 변경했습니다. 새 비밀번호로 다시 로그인해 주세요.')),
      );
      await ref.read(authServiceProvider).logout();
    }
  }

  Future<void> _openSecurityQuestionDialog() async {
    final updated = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _SecurityQuestionDialog(
        dio: ref.read(dioProvider),
        auth: ref.read(authServiceProvider),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _me = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('본인 확인 질문을 변경했습니다.')),
      );
    }
  }

  Widget _themeSelector(AppLang lang) {
    final controller = ref.watch(themeModeProvider);
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: controller,
      builder: (context, mode, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr(lang, 'me.theme'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                key: const Key('theme-selector'),
                segments: [
                  ButtonSegment(value: ThemeMode.system, label: Text(tr(lang, 'me.theme_system'))),
                  ButtonSegment(value: ThemeMode.light, label: Text(tr(lang, 'me.theme_light'))),
                  ButtonSegment(value: ThemeMode.dark, label: Text(tr(lang, 'me.theme_dark'))),
                ],
                selected: {mode},
                onSelectionChanged: (next) => controller.setMode(next.first),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legalLinks() {
    final base = ref.watch(dioProvider).options.baseUrl;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            key: const Key('open-privacy-link'),
            onPressed: () => launchUrl(Uri.parse('$base/static/privacy.html'), mode: LaunchMode.externalApplication),
            child: Text('개인정보처리방침', style: TextStyle(fontSize: 12, color: cs.outline)),
          ),
          Text('·', style: TextStyle(color: cs.outline)),
          TextButton(
            key: const Key('open-terms-link'),
            onPressed: () => launchUrl(Uri.parse('$base/static/terms.html'), mode: LaunchMode.externalApplication),
            child: Text('이용약관', style: TextStyle(fontSize: 12, color: cs.outline)),
          ),
        ],
      ),
    );
  }

  Widget _langSelector(LocaleController controller, AppLang lang) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr(lang, 'me.lang'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<AppLang>(
              key: const Key('lang-selector'),
              segments: [
                for (final option in AppLang.values)
                  ButtonSegment(value: option, label: Text(option.label)),
              ],
              selected: {lang},
              onSelectionChanged: (next) => controller.setLang(next.first),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _myPosts() {
    if (!_session.signedIn) return const [];
    final theme = Theme.of(context);
    final posts = _posts;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(posts == null ? '내 글' : '내 글 ${posts.length}개', style: theme.textTheme.titleMedium),
    );
    if (posts == null) {
      return [
        header,
        Padding(
          padding: const EdgeInsets.all(24),
          child: _postsError == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Text(_postsError!.message, textAlign: TextAlign.center),
                    TextButton(onPressed: _loadPosts, child: const Text('다시 시도')),
                  ],
                ),
        ),
      ];
    }
    if (posts.isEmpty) {
      return [
        header,
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text('아직 작성한 글이 없습니다.', style: TextStyle(color: theme.colorScheme.outline)),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => context.go('/sell'), child: const Text('글쓰기')),
            ],
          ),
        ),
      ];
    }
    final imageBase = ref.watch(dioProvider).options.baseUrl;
    final ordered = [
      for (final status in _statusOrder) ...posts.where((post) => post.status == status),
    ];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text('총 ${posts.length}개', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
      ),
      for (final post in ordered)
        PostCard(
          key: Key('my-post-${post.id}'),
          post: post,
          imageBase: imageBase,
          onTap: () => context.push('/posts/${post.id}'),
          trailing: _menu(post),
        ),
    ];
  }

  List<Widget> _myWishlist() {
    if (!_session.signedIn) return const [];
    final theme = Theme.of(context);
    final items = _wishlist;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(items == null ? '찜한 글' : '찜한 글 ${items.length}개', style: theme.textTheme.titleMedium),
    );
    if (items == null) {
      return [
        header,
        Padding(
          padding: const EdgeInsets.all(24),
          child: _wishlistError == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Text(_wishlistError!.message, textAlign: TextAlign.center),
                    TextButton(onPressed: _loadWishlist, child: const Text('다시 시도')),
                  ],
                ),
        ),
      ];
    }
    if (items.isEmpty) {
      return [
        header,
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text('아직 찜한 교재가 없습니다.', style: TextStyle(color: theme.colorScheme.outline)),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => context.go('/home'), child: const Text('교재 둘러보기')),
            ],
          ),
        ),
      ];
    }
    final imageBase = ref.watch(dioProvider).options.baseUrl;
    return [
      header,
      for (final post in items)
        PostCard(
          key: Key('wishlist-post-${post.id}'),
          post: post,
          imageBase: imageBase,
          onTap: () async {
            await context.push('/posts/${post.id}');
            if (mounted) _loadWishlist();
          },
        ),
    ];
  }

  /// 글마다: 수정(판매 완료는 서버가 막아 빼 둔다), 판매 상태 바꾸기, 삭제
  Widget _menu(PostSummary post) {
    return PopupMenuButton<String>(
      tooltip: '글 관리',
      icon: const Icon(Icons.more_vert),
      onSelected: (action) {
        switch (action) {
          case 'edit':
            context.push('/posts/${post.id}/edit');
          case 'delete':
            deletePost(context, ref, post.id);
          default:
            changePostStatus(context, ref, post, action);
        }
      },
      itemBuilder: (context) => [
        if (post.status != 'SOLD') const PopupMenuItem(value: 'edit', child: Text('수정')),
        for (final next in allowedTransitions[post.status] ?? const <String>[])
          PopupMenuItem(value: next, child: Text(statusChangeLabel(post.status, next))),
        PopupMenuItem(
          value: 'delete',
          child: Text('삭제', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      ],
    );
  }
}

/// 웹 내 정보의 "내 글 / 찜 목록" 탭 알약 버튼
class _TabPillButton extends StatelessWidget {
  const _TabPillButton({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.primary : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? cs.primary : cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: selected ? cs.onPrimary : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 대학 이메일(.ac.kr / .edu) 6자리 인증 코드 발송·확인 대화상자
class _CampusVerifyDialog extends StatefulWidget {
  const _CampusVerifyDialog({required this.dio});
  final Dio dio;

  @override
  State<_CampusVerifyDialog> createState() => _CampusVerifyDialogState();
}

class _CampusVerifyDialogState extends State<_CampusVerifyDialog> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _notice;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = '대학 이메일(.ac.kr 또는 .edu)을 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final res = await widget.dio.post<dynamic>(
        '/users/me/campus-verification/send',
        data: {'campus_email': email},
      );
      final msg = (res.data as Map<String, dynamic>)['message'] as String? ??
          '6자리 인증 코드를 보냈어요.';
      if (!mounted) return;
      setState(() {
        _codeSent = true;
        _notice = msg;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6) {
      setState(() => _error = '인증 코드는 숫자 6자리로 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.dio.post<dynamic>(
        '/users/me/campus-verification/verify',
        data: {'code': code},
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('재학생 이메일 인증'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('학교 이메일(.ac.kr 또는 .edu)로 6자리 인증 코드를 받아 재학생 배지를 표시합니다.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('campus-email-input'),
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: '대학 이메일 (예: id@snu.ac.kr)'),
            ),
            if (_codeSent) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('campus-code-input'),
                controller: _code,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(labelText: '6자리 인증 코드'),
              ),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        if (!_codeSent)
          FilledButton(
            key: const Key('campus-send-btn'),
            onPressed: _busy ? null : _send,
            child: Text(_busy ? '전송 중…' : '코드 받기'),
          )
        else ...[
          TextButton(onPressed: _busy ? null : _send, child: const Text('재전송')),
          FilledButton(
            key: const Key('campus-verify-submit-btn'),
            onPressed: _busy ? null : _verify,
            child: Text(_busy ? '확인 중…' : '인증 완료'),
          ),
        ],
      ],
    );
  }
}

/// 닉네임 변경 대화상자 (30일 쿨다운·중복 검증은 서버 응답을 그대로 안내)
class _NicknameDialog extends StatefulWidget {
  const _NicknameDialog({required this.dio, required this.currentNickname});
  final Dio dio;
  final String currentNickname;

  @override
  State<_NicknameDialog> createState() => _NicknameDialogState();
}

class _NicknameDialogState extends State<_NicknameDialog> {
  late final TextEditingController _controller;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentNickname);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final nickname = _controller.text.trim();
    if (nickname.length < 2 || nickname.length > 30) {
      setState(() => _error = '닉네임은 2~30자로 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.dio.patch<dynamic>(
        '/users/me',
        data: {'nickname': nickname},
      );
      if (mounted) Navigator.of(context).pop(res.data as Map<String, dynamic>);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('닉네임 변경'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('nickname-input'),
            controller: _controller,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: '새 닉네임 (2~30자)'),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('nickname-save-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '저장 중…' : '저장'),
        ),
      ],
    );
  }
}

/// 회원 탈퇴 확인 대화상자 (비밀번호 재확인 필수)
class _WithdrawDialog extends StatefulWidget {
  const _WithdrawDialog({required this.dio});
  final Dio dio;

  @override
  State<_WithdrawDialog> createState() => _WithdrawDialogState();
}

class _WithdrawDialogState extends State<_WithdrawDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty) {
      setState(() => _error = '현재 비밀번호를 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.dio.post<dynamic>(
        '/users/me/withdraw',
        data: {'password': _password.text},
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('회원 탈퇴'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('탈퇴하면 계정이 비활성화되며 복구할 수 없습니다. 계속하려면 비밀번호를 입력해 주세요.'),
          const SizedBox(height: 12),
          TextField(
            key: const Key('withdraw-password-input'),
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            decoration: const InputDecoration(labelText: '현재 비밀번호'),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('withdraw-confirm-btn'),
          style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '처리 중…' : '탈퇴하기'),
        ),
      ],
    );
  }
}

/// 내 학교 변경 대화상자 (PUT /users/me/school)
class _SchoolChangeDialog extends StatefulWidget {
  const _SchoolChangeDialog({required this.dio, required this.auth, required this.currentSchoolFuture});
  final Dio dio;
  final AuthService auth;
  final Future<int?> currentSchoolFuture;

  @override
  State<_SchoolChangeDialog> createState() => _SchoolChangeDialogState();
}

class _SchoolChangeDialogState extends State<_SchoolChangeDialog> {
  List<School> _schools = const [];
  int? _selectedId;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final schools = await widget.auth.schools();
      final current = await widget.currentSchoolFuture;
      if (mounted) {
        setState(() {
          _schools = schools;
          _selectedId = current;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiError.from(e).message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.dio.put<dynamic>('/users/me/school', data: {'school_id': _selectedId});
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('내 학교 변경'),
      content: _loading
          ? const SizedBox(height: 60, child: Center(child: CircularProgressIndicator()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<int?>(
                  key: const Key('school-select-dropdown'),
                  initialValue: _schools.any((s) => s.id == _selectedId) ? _selectedId : null,
                  decoration: const InputDecoration(labelText: '학교 선택'),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('선택 안 함')),
                    for (final s in _schools) DropdownMenuItem<int?>(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: _busy ? null : (v) => setState(() => _selectedId = v),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('취소')),
        FilledButton(
          key: const Key('school-save-btn'),
          onPressed: (_busy || _loading) ? null : _submit,
          child: Text(_busy ? '저장 중…' : '저장'),
        ),
      ],
    );
  }
}

/// 비밀번호 변경 대화상자 (PUT /users/me/password)
class _PasswordChangeDialog extends StatefulWidget {
  const _PasswordChangeDialog({required this.dio});
  final Dio dio;

  @override
  State<_PasswordChangeDialog> createState() => _PasswordChangeDialogState();
}

class _PasswordChangeDialogState extends State<_PasswordChangeDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_current.text.isEmpty) {
      setState(() => _error = '현재 비밀번호를 입력해 주세요.');
      return;
    }
    if (_next.text.length < 8) {
      setState(() => _error = '새 비밀번호는 8자 이상이어야 합니다.');
      return;
    }
    if (_next.text != _confirm.text) {
      setState(() => _error = '새 비밀번호가 서로 일치하지 않습니다.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.dio.put<dynamic>(
        '/users/me/password',
        data: {'current_password': _current.text, 'new_password': _next.text},
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('비밀번호 변경'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('pw-current-input'),
              controller: _current,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: '현재 비밀번호'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('pw-new-input'),
              controller: _next,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: '새 비밀번호 (8자 이상)'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('pw-confirm-input'),
              controller: _confirm,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: '새 비밀번호 확인'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('취소')),
        FilledButton(
          key: const Key('pw-save-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '변경 중…' : '변경'),
        ),
      ],
    );
  }
}

/// 본인 확인 질문 변경 대화상자 (PUT /users/me/security-question)
class _SecurityQuestionDialog extends StatefulWidget {
  const _SecurityQuestionDialog({required this.dio, required this.auth});
  final Dio dio;
  final AuthService auth;

  @override
  State<_SecurityQuestionDialog> createState() => _SecurityQuestionDialogState();
}

class _SecurityQuestionDialogState extends State<_SecurityQuestionDialog> {
  List<SecurityQuestion> _questions = const [];
  String? _selectedKey;
  final _answer = TextEditingController();
  final _password = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _answer.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await widget.auth.securityQuestions();
      if (mounted) {
        setState(() {
          _questions = list;
          _selectedKey = list.isNotEmpty ? list.first.key : null;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiError.from(e).message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_selectedKey == null || _answer.text.trim().length < 2 || _password.text.isEmpty) {
      setState(() => _error = '질문, 답(2자 이상), 현재 비밀번호를 모두 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.dio.put<dynamic>(
        '/users/me/security-question',
        data: {
          'password': _password.text,
          'security_question': {'question_key': _selectedKey, 'answer': _answer.text.trim()},
        },
      );
      if (mounted) Navigator.of(context).pop(res.data as Map<String, dynamic>);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('본인 확인 질문 변경'),
      content: _loading
          ? const SizedBox(height: 60, child: Center(child: CircularProgressIndicator()))
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _selectedKey,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '질문 선택'),
                    items: [
                      for (final q in _questions)
                        DropdownMenuItem(value: q.key, child: Text(q.text, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: _busy ? null : (v) => setState(() => _selectedKey = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('sq-answer-input'),
                    controller: _answer,
                    enabled: !_busy,
                    decoration: const InputDecoration(labelText: '답 (2~20자)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('sq-password-input'),
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: '현재 비밀번호'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('취소')),
        FilledButton(
          key: const Key('sq-save-btn'),
          onPressed: (_busy || _loading) ? null : _submit,
          child: Text(_busy ? '저장 중…' : '저장'),
        ),
      ],
    );
  }
}
