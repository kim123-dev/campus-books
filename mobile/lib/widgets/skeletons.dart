import 'package:flutter/material.dart';

/// 라이트·다크 모드에 자동 대응하는 Shimmer 스켈레톤 박스.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    super.key,
    required this.width,
    required this.height,
    this.radius = 8,
  });

  final double width;
  final double height;
  final double radius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = cs.surfaceContainerHighest;
    final highlight = cs.outlineVariant.withValues(alpha: 0.65);

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Color.lerp(base, highlight, _ctrl.value),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// 홈·쪽지함·알림 목록 로딩용 카드 스켈레톤.
class PostListSkeleton extends StatelessWidget {
  const PostListSkeleton({super.key, this.count = 5});

  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 10, bottom: 16),
      itemCount: count,
      itemBuilder: (context, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Material(
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              children: [
                ShimmerBox(width: 88, height: 88),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShimmerBox(width: double.infinity, height: 18),
                      SizedBox(height: 8),
                      ShimmerBox(width: 110, height: 16),
                      SizedBox(height: 10),
                      ShimmerBox(width: 150, height: 14),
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

/// 게시글 상세·프로필 로딩용 스켈레톤.
class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: const [
        ShimmerBox(width: double.infinity, height: 220, radius: 12),
        SizedBox(height: 18),
        ShimmerBox(width: 120, height: 16),
        SizedBox(height: 12),
        ShimmerBox(width: double.infinity, height: 24),
        SizedBox(height: 10),
        ShimmerBox(width: 140, height: 22),
        SizedBox(height: 20),
        ShimmerBox(width: double.infinity, height: 14),
        SizedBox(height: 8),
        ShimmerBox(width: 240, height: 14),
        SizedBox(height: 8),
        ShimmerBox(width: 190, height: 14),
      ],
    );
  }
}
