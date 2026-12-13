import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../auth/auth_service.dart';
import '../l10n.dart';
import '../posts/post_card.dart';
import '../posts/post_events.dart';
import '../posts/post_models.dart';
import '../providers.dart';
import '../widgets/skeletons.dart';
import '../widgets/state_views.dart';

/// 하단 찜 탭 전용 화면. 내가 찜한 교재를 모아 보고 당겨서 새로고침할 수 있다.
class WishlistScreen extends ConsumerStatefulWidget {
  const WishlistScreen({super.key});

  @override
  ConsumerState<WishlistScreen> createState() => _WishlistScreenState();
}

class _WishlistScreenState extends ConsumerState<WishlistScreen> {
  late final Session _session;
  late final PostEvents _events;
  List<PostSummary> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _session = ref.read(sessionProvider)..addListener(_onSessionChanged);
    _events = ref.read(postEventsProvider)..addListener(_onPostEvent);
    if (_session.signedIn) {
      _load();
    } else {
      _loading = false;
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.signedIn) {
      _load();
    } else {
      setState(() {
        _items = [];
        _loading = false;
        _error = null;
      });
    }
  }

  void _onPostEvent() {
    if (!mounted || !_session.signedIn) return;
    // 상세 화면에서 찜 해제·삭제·상태 변경이 일어나면 목록을 최신화한다.
    _load(silent: true);
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _events.removeListener(_onPostEvent);
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
      });
    }
    try {
      final items = await ref.read(postApiProvider).myWishlist();
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = ApiError.from(e).message;
      if (_items.isEmpty) {
        setState(() => _error = msg);
      } else if (!silent) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final imageBase = ref.watch(imageBaseUrlProvider);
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
                child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 15),
              ),
              const SizedBox(width: 8),
              Text(tr(lang, 'wishlist.title')),
            ],
          ),
        ),
        body: RefreshIndicator(
          onRefresh: () => _load(),
          child: _buildBody(lang, imageBase),
        ),
      ),
    );
  }

  Widget _buildBody(AppLang lang, String imageBase) {
    if (_loading) return const PostListSkeleton(count: 4);
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: () => _load());
    }
    if (_items.isEmpty) {
      return MessageView(
        icon: Icons.favorite_border_rounded,
        title: tr(lang, 'wishlist.empty_title'),
        body: tr(lang, 'wishlist.empty_body'),
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${tr(lang, 'wishlist.title')} ${_items.length}',
              key: const Key('wishlist-count-label'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          );
        }
        final post = _items[index - 1];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: PostCard(
            post: post,
            imageBaseUrl: imageBase,
            lang: lang,
            onTap: () async {
              await context.push('/posts/${post.id}', extra: post);
              if (mounted) _load(silent: true);
            },
          ),
        );
      },
    );
  }
}
