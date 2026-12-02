import 'package:dio/dio.dart';

/// 관리자 전용 API(/admin/*) 클라이언트.
class AdminApi {
  AdminApi(this.dio);

  final Dio dio;

  Future<Map<String, dynamic>> dashboard() async {
    final res = await dio.get<dynamic>('/admin/dashboard');
    return (res.data as Map).cast<String, dynamic>();
  }

  Future<List<Map<String, dynamic>>> listReports({String? status}) async {
    final res = await dio.get<dynamic>('/admin/reports', queryParameters: {
      'status': ?status,
      'page': 1,
      'size': 50,
    });
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> resolveReport(
    int reportId, {
    required String action,
    int? suspendDays,
    String? note,
  }) async {
    await dio.post<dynamic>(
      '/admin/reports/$reportId/resolve',
      data: {
        'action': action,
        'suspend_days': ?suspendDays,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
  }

  Future<List<Map<String, dynamic>>> listUsers({String? q, String? status}) async {
    final res = await dio.get<dynamic>('/admin/users', queryParameters: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'status': ?status,
      'page': 1,
      'size': 50,
    });
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> suspendUser(int userId, {required int days, required String reason}) async {
    await dio.post<dynamic>(
      '/admin/users/$userId/suspend',
      data: {'days': days, 'reason': reason.trim()},
    );
  }

  Future<void> unsuspendUser(int userId, {required String reason}) async {
    await dio.post<dynamic>(
      '/admin/users/$userId/unsuspend',
      data: {'reason': reason.trim()},
    );
  }

  Future<void> withdrawUser(int userId, {required String reason, bool banEmail = true}) async {
    await dio.post<dynamic>(
      '/admin/users/$userId/withdraw',
      data: {'reason': reason.trim(), 'ban_email': banEmail},
    );
  }

  Future<List<Map<String, dynamic>>> listPosts({String? q}) async {
    final res = await dio.get<dynamic>('/admin/posts', queryParameters: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'page': 1,
      'size': 50,
    });
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> deletePost(int postId, {required String reason}) async {
    await dio.post<dynamic>(
      '/admin/posts/$postId/delete',
      data: {'reason': reason.trim()},
    );
  }

  Future<List<Map<String, dynamic>>> listReviews({bool? hidden}) async {
    final res = await dio.get<dynamic>('/admin/reviews', queryParameters: {
      'hidden': ?hidden,
      'page': 1,
      'size': 50,
    });
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> unhideReview(int reviewId, {required String reason}) async {
    await dio.post<dynamic>(
      '/admin/reviews/$reviewId/unhide',
      data: {'reason': reason.trim()},
    );
  }

  Future<List<Map<String, dynamic>>> listSchools() async {
    final res = await dio.get<dynamic>('/admin/schools');
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> createSchool({required String name, int sortOrder = 0}) async {
    await dio.post<dynamic>(
      '/admin/schools',
      data: {'name': name.trim(), 'sort_order': sortOrder},
    );
  }

  Future<void> updateSchool(int schoolId, {String? name, bool? isActive}) async {
    await dio.patch<dynamic>(
      '/admin/schools/$schoolId',
      data: {
        'name': ?name,
        'is_active': ?isActive,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listActions() async {
    final res = await dio.get<dynamic>('/admin/actions', queryParameters: {'page': 1, 'size': 50});
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> listEmailBans() async {
    final res = await dio.get<dynamic>('/admin/email-bans', queryParameters: {'page': 1, 'size': 50});
    return ((res.data as Map)['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> unbanEmail({required String email, required String reason}) async {
    await dio.post<dynamic>(
      '/admin/email-bans/unban',
      data: {'email': email.trim(), 'reason': reason.trim()},
    );
  }
}
