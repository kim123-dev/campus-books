import 'package:dio/dio.dart';

import 'post_models.dart';

/// 목록 한 번에 받는 글 수. 서버 한도(MAX_PAGE_SIZE=100) 안에서 한 화면 반쯤 더 여유 있게.
const postPageSize = 20;

class PostQuery {
  const PostQuery({
    this.q = '',
    this.includeSold = false,
    this.status,
    this.courseName,
    this.minPrice,
    this.maxPrice,
    this.sort,
    this.schoolId,
    this.departmentName,
    this.lat,
    this.lng,
    this.radiusKm,
  });

  final String q;

  /// 판매 완료 글도 볼지. 기본은 숨김(웹 홈과 같음).
  final bool includeSold;
  final String? status;
  final String? courseName;
  final int? minPrice;
  final int? maxPrice;
  final String? sort;
  final int? schoolId;
  final String? departmentName;
  final double? lat;
  final double? lng;
  final double? radiusKm;

  bool get hasAdvancedFilters =>
      (status != null && status!.isNotEmpty) ||
      (courseName != null && courseName!.trim().isNotEmpty) ||
      minPrice != null ||
      maxPrice != null ||
      schoolId != null ||
      (departmentName != null && departmentName!.trim().isNotEmpty) ||
      (sort != null && sort!.isNotEmpty && sort != 'latest');

  PostQuery copyWith({
    String? q,
    bool? includeSold,
    String? status,
    bool clearStatus = false,
    String? courseName,
    bool clearCourseName = false,
    int? minPrice,
    bool clearMinPrice = false,
    int? maxPrice,
    bool clearMaxPrice = false,
    String? sort,
    bool clearSort = false,
    int? schoolId,
    bool clearSchoolId = false,
    String? departmentName,
    bool clearDepartmentName = false,
    double? lat,
    double? lng,
    bool clearCoords = false,
    double? radiusKm,
    bool clearRadius = false,
  }) =>
      PostQuery(
        q: q ?? this.q,
        includeSold: includeSold ?? this.includeSold,
        status: clearStatus ? null : (status ?? this.status),
        courseName: clearCourseName ? null : (courseName ?? this.courseName),
        minPrice: clearMinPrice ? null : (minPrice ?? this.minPrice),
        maxPrice: clearMaxPrice ? null : (maxPrice ?? this.maxPrice),
        sort: clearSort ? null : (sort ?? this.sort),
        schoolId: clearSchoolId ? null : (schoolId ?? this.schoolId),
        departmentName: clearDepartmentName ? null : (departmentName ?? this.departmentName),
        lat: clearCoords ? null : (lat ?? this.lat),
        lng: clearCoords ? null : (lng ?? this.lng),
        radiusKm: clearRadius ? null : (radiusKm ?? this.radiusKm),
      );
}

class PostApi {
  PostApi(this.dio);

  final Dio dio;

  /// GET /posts. 로그인하지 않아도 볼 수 있다(토큰이 있으면 인터셉터가 붙인다).
  Future<PostPage> list(PostQuery query, int page) async {
    final response = await dio.get<dynamic>('/posts', queryParameters: {
      if (query.q.trim().isNotEmpty) 'q': query.q.trim(),
      'include_sold': query.includeSold,
      if (query.status != null && query.status!.isNotEmpty) 'status': query.status,
      if (query.courseName != null && query.courseName!.trim().isNotEmpty) 'course_name': query.courseName!.trim(),
      if (query.minPrice != null) 'min_price': query.minPrice,
      if (query.maxPrice != null) 'max_price': query.maxPrice,
      if (query.schoolId != null) 'school_id': query.schoolId,
      if (query.departmentName != null && query.departmentName!.trim().isNotEmpty)
        'department_name': query.departmentName!.trim(),
      if (query.sort != null && query.sort!.isNotEmpty) 'sort': query.sort,
      if (query.lat != null && query.lng != null) ...{
        'lat': query.lat,
        'lng': query.lng,
        if (query.radiusKm != null) 'radius_km': query.radiusKm,
      },
      'page': page,
      'size': postPageSize,
    });
    return PostPage.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /posts. 만든 글 번호를 돌려준다.
  Future<int> create(Map<String, dynamic> body) async {
    final response = await dio.post<dynamic>('/posts', data: body);
    return (response.data as Map)['id'] as int;
  }

  /// 내 학교 번호(없으면 null). 글쓰기에서 학교를 미리 고르는 데 쓴다.
  Future<int?> mySchool() async => (await mySchoolInfo()).schoolId;

  /// 내 학교 번호와 학과명(유사 학과 필터용).
  Future<({int? schoolId, String? departmentName})> mySchoolInfo() async {
    final response = await dio.get<dynamic>('/users/me/school');
    final data = response.data as Map;
    final school = data['school'] as Map?;
    final dept = data['department'] as Map?;
    return (
      schoolId: school?['id'] as int?,
      departmentName: dept?['name'] as String?,
    );
  }

  /// GET /posts/{id}. 로그인하지 않아도 볼 수 있다.
  Future<PostDetail> detail(int id) async {
    final response = await dio.get<dynamic>('/posts/$id');
    return PostDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /users/me/posts 전부(최신순). 상태별로 나눠 보여주려면 다 받아야 해서 한도(100)씩 끝까지 받는다.
  Future<List<PostSummary>> myPosts() async {
    final items = <PostSummary>[];
    final seen = <int>{};
    // 내 글은 많아야 수십 개라 보통 한 번에 끝난다. 혹시 모를 무한 반복만 막는다.
    for (var page = 1; page <= 20; page++) {
      final response = await dio.get<dynamic>('/users/me/posts', queryParameters: {'page': page, 'size': 100});
      final result = PostPage.fromJson(response.data as Map<String, dynamic>);
      items.addAll(result.items.where((post) => seen.add(post.id)));
      if (result.items.isEmpty || items.length >= result.total) break;
    }
    return items;
  }

  /// PATCH /posts/{id}. 보낸 칸만 바뀐다(사진은 remove_image_ids·add_image_ids).
  Future<PostDetail> update(int id, Map<String, dynamic> body) async {
    final response = await dio.patch<dynamic>('/posts/$id', data: body);
    return PostDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// PATCH /posts/{id}/status. 판매 완료일 때만 거래한 사람(buyerId)을 함께 보낼 수 있다.
  Future<PostDetail> changeStatus(int id, String status, {int? buyerId}) async {
    final response = await dio.patch<dynamic>('/posts/$id/status', data: {
      'status': status,
      'buyer_id': ?buyerId,
    });
    return PostDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /posts/{id}/buyer의 후보(이 글로 쪽지를 주고받은 사람). 판매 완료 창에서 고른다.
  Future<List<BuyerCandidate>> buyerCandidates(int id) async {
    final response = await dio.get<dynamic>('/posts/$id/buyer');
    return [
      for (final c in ((response.data as Map)['candidates'] as List).cast<Map<String, dynamic>>())
        BuyerCandidate(id: c['id'] as int, nickname: c['nickname'] as String),
    ];
  }

  /// DELETE /posts/{id}
  Future<void> delete(int id) => dio.delete<dynamic>('/posts/$id');

  /// POST /posts/{id}/wishlist. 찜 추가.
  Future<void> addWishlist(int id) => dio.post<dynamic>('/posts/$id/wishlist');

  /// DELETE /posts/{id}/wishlist. 찜 해제.
  Future<void> removeWishlist(int id) => dio.delete<dynamic>('/posts/$id/wishlist');

  /// GET /users/me/wishlist. 내가 찜한 글 목록.
  Future<List<PostSummary>> myWishlist() async {
    final items = <PostSummary>[];
    final seen = <int>{};
    for (var page = 1; page <= 20; page++) {
      final response = await dio.get<dynamic>('/users/me/wishlist', queryParameters: {'page': page, 'size': 100});
      final result = PostPage.fromJson(response.data as Map<String, dynamic>);
      items.addAll(result.items.where((post) => seen.add(post.id)));
      if (result.items.isEmpty || items.length >= result.total) break;
    }
    return items;
  }

  /// POST /posts/{id}/bump. 판매글 끌올(72시간 쿨다운).
  Future<PostDetail> bump(int id) async {
    final response = await dio.post<dynamic>('/posts/$id/bump');
    return PostDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /posts/isbn/{isbn}. 카카오 책 API 기반 교재 정보 자동 조회.
  Future<Map<String, dynamic>> lookupIsbn(String isbn) async {
    final cleaned = isbn.replaceAll(RegExp(r'[\s-]+'), '').trim();
    final response = await dio.get<dynamic>('/posts/isbn/$cleaned');
    return (response.data as Map).cast<String, dynamic>();
  }

  /// GET /posts/price-stats. 비슷한 교재의 평균·최저·최고가 시세 통계.
  Future<PriceStats?> priceStats(String bookTitle, {int? excludePostId}) async {
    final trimmed = bookTitle.trim();
    if (trimmed.length < 2) return null;
    try {
      final response = await dio.get<dynamic>(
        '/posts/price-stats',
        queryParameters: {
          'book_title': trimmed,
          'exclude_post_id': ?excludePostId,
        },
      );
      final stats = PriceStats.fromJson((response.data as Map).cast<String, dynamic>());
      return stats.count > 0 && stats.avgPrice != null ? stats : null;
    } catch (_) {
      return null;
    }
  }

  /// GET /posts/{id}/similar. 같은 과목·교재명·학과의 판매 중 비슷한 교재 최대 3건.
  Future<List<PostSummary>> similarPosts(int postId) async {
    try {
      final response = await dio.get<dynamic>('/posts/$postId/similar');
      final list = (response.data as List?) ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) PostSummary.fromJson(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// GET /locations/search?q=. 동네 이름으로 위치 후보 목록(최대 8건)을 검색한다.
  Future<List<PostLocation>> searchLocations(String q) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) return const [];
    final response = await dio.get<dynamic>('/locations/search', queryParameters: {'q': trimmed});
    final list = ((response.data as Map)['items'] as List?) ?? const [];
    return [for (final item in list.cast<Map<String, dynamic>>()) PostLocation.fromJson(item)];
  }

  /// GET /users/me/location. 로그인 사용자의 저장된 내 동네(없으면 null).
  Future<PostLocation?> myLocation() async {
    try {
      final response = await dio.get<dynamic>('/users/me/location');
      if (response.data == null) return null;
      return PostLocation.fromJson((response.data as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  /// PUT /users/me/location. 내 동네 저장 또는 GPS 인증.
  Future<PostLocation> saveMyLocation(PostLocation loc, {bool verified = false}) async {
    final response = await dio.put<dynamic>(
      '/users/me/location',
      data: {
        'region_name': loc.regionName,
        'lat': loc.lat,
        'lng': loc.lng,
        'verified': verified,
      },
    );
    return PostLocation.fromJson((response.data as Map).cast<String, dynamic>());
  }

  /// DELETE /users/me/location. 내 동네 해제.
  Future<void> clearMyLocation() async {
    try {
      await dio.delete<dynamic>('/users/me/location');
    } catch (_) {
      // 비로그인 또는 일시 오류는 무시
    }
  }

  /// POST /translate. 게시글·채팅 텍스트 실시간 번역(ko / en / zh-CN).
  Future<List<String>?> translate(List<String> texts, String targetLang) async {
    if (texts.isEmpty) return const [];
    try {
      final response = await dio.post<dynamic>(
        '/translate',
        data: {'texts': texts, 'target_lang': targetLang},
      );
      final list = ((response.data as Map)['translations'] as List?) ?? const [];
      return [for (final item in list.cast<Map<String, dynamic>>()) (item['text'] as String?) ?? ''];
    } catch (_) {
      return null;
    }
  }
}
