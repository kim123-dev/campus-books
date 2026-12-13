import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../l10n.dart';
import '../theme.dart';
import 'post_format.dart';
import 'post_models.dart';

/// 목록 카드: 웹(.card.post-card)과 동일한 12px 둥근 카드 + 1px 테두리 스타일.
class PostCard extends StatelessWidget {
  const PostCard({
    super.key,
    required this.post,
    required this.imageBase,
    required this.onTap,
    this.now,
    this.trailing,
    this.lang = AppLang.ko,
    this.enableHero = false,
  });

  final PostSummary post;

  /// 사진 주소 앞에 붙일 서버 주소
  final String imageBase;
  final VoidCallback onTap;

  /// 테스트에서 "올린 시간"을 고정하려고
  final DateTime? now;

  /// 카드 오른쪽 끝(내 글 목록의 관리 메뉴)
  final Widget? trailing;
  final AppLang lang;
  final bool enableHero;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sold = post.status == 'SOLD';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Opacity(
                  opacity: sold ? 0.5 : 1,
                  child: enableHero && post.thumbnailUrl != null
                      ? Hero(
                          tag: 'post-thumb-${post.id}',
                          child: PostThumbnail(
                            url: '$imageBase${post.thumbnailUrl}',
                            size: 88,
                          ),
                        )
                      : PostThumbnail(
                          url: post.thumbnailUrl == null ? null : '$imageBase${post.thumbnailUrl}',
                          size: 88,
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        post.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        post.price == 0 ? tr(lang, 'price.free') : formatPrice(post.price),
                        key: const Key('price'),
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusBadge(status: post.status, lang: lang),
                          Text(
                            formatPostedAt(post.createdAt, now: now),
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
                          ),
                        ],
                      ),
                      if (post.location != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          post.distanceKm != null
                              ? '📍 ${post.location!.regionName} · ${formatDistanceKm(post.distanceKm!)}'
                              : '📍 ${post.location!.regionName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 웹과 동일한 상태 배지(판매 중: 초록, 예약 중: 주황, 판매 완료: 회색, 둥근 알약 형태).
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status, this.lang = AppLang.ko});

  final String status;
  final AppLang lang;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (background, foreground) = switch (status) {
      'RESERVED' => isDark
          ? (AppColors.reservedBgDark, AppColors.reservedDark)
          : (AppColors.reservedBgLight, AppColors.reservedLight),
      'SOLD' => isDark
          ? (AppColors.soldBgDark, AppColors.soldDark)
          : (AppColors.soldBgLight, AppColors.soldLight),
      _ => isDark
          ? (AppColors.onSaleBgDark, AppColors.onSaleDark)
          : (AppColors.onSaleBgLight, AppColors.onSaleLight),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Text(
          tr(lang, 'status.$status') != 'status.$status'
              ? tr(lang, 'status.$status')
              : (statusLabels[status] ?? status),
          style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 네모난 사진. 받는 동안·사진이 없을 때·실패했을 때 자리 표시를 보여준다.
class PostThumbnail extends StatelessWidget {
  const PostThumbnail({super.key, required this.url, required this.size});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(Icons.menu_book_outlined, color: Theme.of(context).colorScheme.outline),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: size,
        child: url == null
            ? placeholder
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                // 화면 크기에 맞게 줄여서 메모리에 둔다(목록이 길어져도 메모리가 덜 든다).
                memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}
