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
  Future<ConversationPage> listConversations({int page = 1, int size = conversationPageSize}) async {
    final response = await dio.get<dynamic>('/conversations', queryParameters: {
      'page': page,
      'size': size,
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

  /// POST /conversations/{id}/messages. 텍스트 메시지 전송.
  Future<ChatMessage> sendMessage(int conversationId, String content) async {
    final response = await dio.post<dynamic>(
      '/conversations/$conversationId/messages',
      data: {'content': content},
    );
    return ChatMessage.fromJson(response.data as Map<String, dynamic>);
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
}
