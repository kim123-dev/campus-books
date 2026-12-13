import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'chat_models.dart';

/// 쪽지함 목록 한 번에 받는 대화방 수.
const conversationPageSize = 20;

/// 메시지 한 번에 받는 개수.
const messagePageLimit = 50;

class ChatApi {
  ChatApi(this.dio);

  final Dio dio;

  /// POST /posts/{postId}/conversations. 이미 방이 있으면 기존 대화방을 돌려준다(200/201).
  Future<ConversationDetail> startConversation(int postId) async {
    final response = await dio.post<dynamic>('/posts/$postId/conversations');
    return ConversationDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /conversations. 내가 참여한 대화방 목록(최신 메시지순).
  /// unreadOnly가 true면 안 읽은 메시지가 있는 대화만, query가 있으면 상대 닉네임·교재명으로 필터링한다.
  Future<ConversationPage> listConversations({
    int page = 1,
    int size = conversationPageSize,
    bool unreadOnly = false,
    String? query,
  }) async {
    final trimmed = query?.trim();
    final response = await dio.get<dynamic>('/conversations', queryParameters: {
      'page': page,
      'size': size,
      if (unreadOnly) 'unread_only': true,
      if (trimmed != null && trimmed.isNotEmpty) 'q': trimmed,
    });
    return ConversationPage.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /conversations/unread-count. 하단 쪽지 탭 배지용.
  Future<int> unreadCount() async {
    final response = await dio.get<dynamic>('/conversations/unread-count');
    return ((response.data as Map)['unread_count'] as int?) ?? 0;
  }

  /// GET /conversations/{id}. 대화방 상단 정보와 전송 가능 여부.
  Future<ConversationDetail> detail(int conversationId) async {
    final response = await dio.get<dynamic>('/conversations/$conversationId');
    return ConversationDetail.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /conversations/{id}/messages. beforeId(이전 대화)나 afterId(새 메시지) 중 하나만 보낸다.
  Future<MessagePage> listMessages(
    int conversationId, {
    int? beforeId,
    int? afterId,
    int limit = messagePageLimit,
  }) async {
    final response = await dio.get<dynamic>('/conversations/$conversationId/messages', queryParameters: {
      'before_id': ?beforeId,
      'after_id': ?afterId,
      'limit': limit,
    });
    return MessagePage.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /conversations/{id}/typing. 상대방에게 입력 중 신호를 보낸다(실패해도 무시).
  Future<void> notifyTyping(int conversationId) async {
    try {
      await dio.post<dynamic>('/conversations/$conversationId/typing');
    } catch (_) {
      // 입력 중 표시는 부가 기능이므로 일시 오류는 조용히 무시한다.
    }
  }

  /// POST /conversations/{id}/messages. 텍스트 메시지 전송.
  Future<ChatMessage> sendMessage(int conversationId, String content) async {
    final response = await dio.post<dynamic>(
      '/conversations/$conversationId/messages',
      data: {'content': content},
    );
    return ChatMessage.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /conversations/{id}/images. 사진 쪽지 1장 전송.
  Future<ChatMessage> sendImage(
    int conversationId,
    Uint8List bytes,
    String filename, {
    String content = '',
  }) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
      if (content.trim().isNotEmpty) 'content': content.trim(),
    });
    final response = await dio.post<dynamic>('/conversations/$conversationId/images', data: form);
    return ChatMessage.fromJson(response.data as Map<String, dynamic>);
  }

  /// GET /messages/{id}/image. 대화 참여자 인증 토큰을 붙여 사진 바이트를 받는다.
  Future<Uint8List> fetchMessageImage(int messageId, {String size = 'thumb'}) async {
    final response = await dio.get<List<int>>(
      '/messages/$messageId/image',
      queryParameters: {'size': size},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const <int>[]);
  }

  /// GET /conversations/{id}/offer. 최신 가격 제안 상태 조회.
  Future<ConversationOfferState> getOffer(int conversationId) async {
    final response = await dio.get<dynamic>('/conversations/$conversationId/offer');
    return ConversationOfferState.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /conversations/{id}/offers. 구매자 가격 제안 생성.
  Future<PriceOffer> createOffer(int conversationId, int offeredPrice) async {
    final response = await dio.post<dynamic>(
      '/conversations/$conversationId/offers',
      data: {'offered_price': offeredPrice},
    );
    return PriceOffer.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /conversations/{id}/offers/{offerId}/respond. 수락(ACCEPT)/거절(DECLINE)/취소(CANCEL).
  Future<PriceOffer> respondOffer(int conversationId, int offerId, String action) async {
    final response = await dio.post<dynamic>(
      '/conversations/$conversationId/offers/$offerId/respond',
      data: {'action': action},
    );
    return PriceOffer.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /conversations/{id}/leave. 대화방을 내 목록에서만 숨긴다.
  Future<void> leaveConversation(int conversationId) async {
    await dio.post<dynamic>('/conversations/$conversationId/leave');
  }

  /// POST /trades/{tradeId}/reviews. 거래 후기 작성 (rating: GOOD | BAD).
  Future<void> createReview(int tradeId, {required String rating, String? content}) async {
    await dio.post<dynamic>(
      '/trades/$tradeId/reviews',
      data: {
        'rating': rating,
        if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      },
    );
  }

  /// POST /users/{userId}/reports. 사용자 신고.
  Future<void> reportUser(int userId, {required String reason, String? description}) async {
    await dio.post<dynamic>(
      '/users/$userId/reports',
      data: {
        'reason': reason,
        if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
      },
    );
  }

  /// POST /users/{userId}/block. 사용자 차단.
  Future<void> blockUser(int userId) async {
    await dio.post<dynamic>('/users/$userId/block');
  }

  /// DELETE /users/{userId}/block. 사용자 차단 해제.
  Future<void> unblockUser(int userId) async {
    await dio.delete<dynamic>('/users/$userId/block');
  }

  /// GET /users/me/blocks. 내가 차단한 사용자 목록.
  Future<List<BlockedUserItem>> listBlocks() async {
    final response = await dio.get<dynamic>('/users/me/blocks');
    final items = (response.data as Map<String, dynamic>)['items'] as List;
    return [
      for (final item in items.cast<Map<String, dynamic>>()) BlockedUserItem.fromJson(item),
    ];
  }

  /// POST /messages/{messageId}/reports. 개별 쪽지 신고.
  Future<void> reportMessage(int messageId, {required String reason, String? description}) async {
    await dio.post<dynamic>(
      '/messages/$messageId/reports',
      data: {
        'reason': reason,
        if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
      },
    );
  }

  /// GET /conversations/{id}/meeting-places. 학교 추천 만남 장소 목록.
  Future<List<MeetingPlace>> listMeetingPlaces(int conversationId) async {
    final response = await dio.get<dynamic>('/conversations/$conversationId/meeting-places');
    final items = (response.data as Map<String, dynamic>)['items'] as List;
    return [for (final item in items.cast<Map<String, dynamic>>()) MeetingPlace.fromJson(item)];
  }

  /// POST /conversations/{id}/appointments. 직거래 약속 제안.
  Future<ChatMessage> proposeAppointment(
    int conversationId, {
    required String date,
    required String time,
    int? meetingPlaceId,
    String? placeName,
  }) async {
    final response = await dio.post<dynamic>(
      '/conversations/$conversationId/appointments',
      data: {
        'date': date,
        'time': time,
        'meeting_place_id': ?meetingPlaceId,
        if (placeName != null && placeName.trim().isNotEmpty) 'place_name': placeName.trim(),
      },
    );
    return ChatMessage.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /appointments/{id}/{accept|decline|cancel}. 약속 상태 변경.
  Future<ChatMessage> respondAppointment(int appointmentId, String action) async {
    final response = await dio.post<dynamic>('/appointments/$appointmentId/$action');
    return ChatMessage.fromJson(response.data as Map<String, dynamic>);
  }
}
