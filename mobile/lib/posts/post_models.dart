/// 판매글·사용자의 거래 희망 동네·좌표 정보.
class PostLocation {
  const PostLocation({
    required this.regionName,
    required this.lat,
    required this.lng,
    this.verified = false,
  });

  final String regionName;
  final double lat;
  final double lng;
  final bool verified;

  factory PostLocation.fromJson(Map<String, dynamic> json) => PostLocation(
        regionName: json['region_name'] as String,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        verified: (json['verified'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'region_name': regionName,
        'lat': lat,
        'lng': lng,
      };
}

/// 판매글 목록·상세 응답 (app/schemas/post.py의 PostResponse, PostDetailResponse)
class PostSummary {
  const PostSummary({
    required this.id,
    required this.title,
    required this.bookTitle,
    required this.courseName,
    required this.condition,
    required this.price,
    required this.status,
    required this.sellerId,
    required this.sellerNickname,
    this.sellerCampusVerified = false,
    required this.thumbnailUrl,
    this.schoolId,
    required this.schoolName,
    this.location,
    this.distanceKm,
    required this.createdAt,
    this.bumpedAt,
    this.isWishlisted = false,
  });

  final int id;
  final String title;
  final String bookTitle;
  final String? courseName;
  final String condition;
  final int price;
  final String status;
  final int sellerId;
  final String sellerNickname;
  final bool sellerCampusVerified;

  /// "/images/…" 같은 서버 기준 경로. 사진이 없으면 null.
  final String? thumbnailUrl;
  final int? schoolId;
  final String? schoolName;
  final PostLocation? location;
  final double? distanceKm;
  final DateTime createdAt;
  final DateTime? bumpedAt;
  final bool isWishlisted;

  factory PostSummary.fromJson(Map<String, dynamic> json) {
    final seller = json['seller'] as Map<String, dynamic>;
    final school = json['school'] as Map<String, dynamic>?;
    final loc = json['location'] as Map<String, dynamic>?;
    return PostSummary(
      id: json['id'] as int,
      title: json['title'] as String,
      bookTitle: json['book_title'] as String,
      courseName: json['course_name'] as String?,
      condition: json['condition'] as String,
      price: json['price'] as int,
      status: json['status'] as String,
      sellerId: seller['id'] as int,
      sellerNickname: seller['nickname'] as String,
      sellerCampusVerified: (seller['campus_verified'] as bool?) ?? false,
      thumbnailUrl: json['thumbnail_url'] as String?,
      schoolId: school?['id'] as int?,
      schoolName: school?['name'] as String?,
      location: loc == null ? null : PostLocation.fromJson(loc),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      createdAt: parseServerTime(json['created_at'] as String),
      bumpedAt: json['bumped_at'] == null ? null : parseServerTime(json['bumped_at'] as String),
      isWishlisted: (json['is_wishlisted'] as bool?) ?? false,
    );
  }
}

class PostImage {
  const PostImage({required this.id, required this.url, required this.thumbnailUrl});

  /// 수정할 때 지울 사진을 이 번호로 보낸다(remove_image_ids).
  final int id;
  final String url;
  final String thumbnailUrl;
}

class PostDetail extends PostSummary {
  const PostDetail({
    required super.id,
    required super.title,
    required super.bookTitle,
    required super.courseName,
    required super.condition,
    required super.price,
    required super.status,
    required super.sellerId,
    required super.sellerNickname,
    super.sellerCampusVerified,
    required super.thumbnailUrl,
    super.schoolId,
    required super.schoolName,
    super.location,
    super.distanceKm,
    required super.createdAt,
    super.bumpedAt,
    super.isWishlisted,
    required this.description,
    required this.images,
  });

  final String? description;
  final List<PostImage> images;

  /// 목록에서 상세로 진입할 때 서버 응답 전 즉시 보여줄 미리보기용 객체.
  factory PostDetail.fromSummary(PostSummary s) => PostDetail(
        id: s.id,
        title: s.title,
        bookTitle: s.bookTitle,
        courseName: s.courseName,
        condition: s.condition,
        price: s.price,
        status: s.status,
        sellerId: s.sellerId,
        sellerNickname: s.sellerNickname,
        sellerCampusVerified: s.sellerCampusVerified,
        thumbnailUrl: s.thumbnailUrl,
        schoolId: s.schoolId,
        schoolName: s.schoolName,
        location: s.location,
        distanceKm: s.distanceKm,
        createdAt: s.createdAt,
        bumpedAt: s.bumpedAt,
        isWishlisted: s.isWishlisted,
        description: null,
        images: s.thumbnailUrl == null
            ? const []
            : [PostImage(id: -1, url: s.thumbnailUrl!, thumbnailUrl: s.thumbnailUrl!)],
      );

  PostDetail withWishlisted(bool wishlisted) => PostDetail(
        id: id,
        title: title,
        bookTitle: bookTitle,
        courseName: courseName,
        condition: condition,
        price: price,
        status: status,
        sellerId: sellerId,
        sellerNickname: sellerNickname,
        sellerCampusVerified: sellerCampusVerified,
        thumbnailUrl: thumbnailUrl,
        schoolId: schoolId,
        schoolName: schoolName,
        location: location,
        distanceKm: distanceKm,
        createdAt: createdAt,
        bumpedAt: bumpedAt,
        isWishlisted: wishlisted,
        description: description,
        images: images,
      );

  factory PostDetail.fromJson(Map<String, dynamic> json) {
    final s = PostSummary.fromJson(json);
    return PostDetail(
      id: s.id,
      title: s.title,
      bookTitle: s.bookTitle,
      courseName: s.courseName,
      condition: s.condition,
      price: s.price,
      status: s.status,
      sellerId: s.sellerId,
      sellerNickname: s.sellerNickname,
      sellerCampusVerified: s.sellerCampusVerified,
      thumbnailUrl: s.thumbnailUrl,
      schoolId: s.schoolId,
      schoolName: s.schoolName,
      location: s.location,
      distanceKm: s.distanceKm,
      createdAt: s.createdAt,
      bumpedAt: s.bumpedAt,
      isWishlisted: s.isWishlisted,
      description: json['description'] as String?,
      images: [
        for (final image in (json['images'] as List? ?? const []).cast<Map<String, dynamic>>())
          PostImage(
            id: image['id'] as int,
            url: image['url'] as String,
            thumbnailUrl: image['thumbnail_url'] as String,
          ),
      ],
    );
  }
}

class PostPage {
  const PostPage({required this.items, required this.total, required this.page});

  final List<PostSummary> items;
  final int total;
  final int page;

  factory PostPage.fromJson(Map<String, dynamic> json) => PostPage(
        items: [for (final item in (json['items'] as List).cast<Map<String, dynamic>>()) PostSummary.fromJson(item)],
        total: json['total'] as int,
        page: json['page'] as int,
      );
}

class BuyerCandidate {
  const BuyerCandidate({required this.id, required this.nickname});

  final int id;
  final String nickname;
}

/// 비슷한 교재의 시세 통계 (GET /posts/price-stats).
class PriceStats {
  const PriceStats({
    required this.count,
    this.avgPrice,
    this.minPrice,
    this.maxPrice,
    this.soldCount = 0,
    this.soldAvgPrice,
  });

  final int count;
  final int? avgPrice;
  final int? minPrice;
  final int? maxPrice;
  final int soldCount;
  final int? soldAvgPrice;

  factory PriceStats.fromJson(Map<String, dynamic> json) => PriceStats(
        count: (json['count'] as int?) ?? 0,
        avgPrice: json['avg_price'] as int?,
        minPrice: json['min_price'] as int?,
        maxPrice: json['max_price'] as int?,
        soldCount: (json['sold_count'] as int?) ?? 0,
        soldAvgPrice: json['sold_avg_price'] as int?,
      );
}

/// 서버 시간은 UTC다. SQLite(개발)는 시간대 표시 없이 오므로 그때도 UTC로 본다. (웹 parseServerDate와 같음)
DateTime parseServerTime(String text) {
  final hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(text);
  return DateTime.parse(hasZone ? text : '${text}Z');
}
