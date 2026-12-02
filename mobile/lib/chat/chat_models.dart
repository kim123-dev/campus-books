// 쪽지함·1:1 채팅에서 쓰는 서버 응답 모델.

class ChatPartner {
  const ChatPartner({required this.id, required this.nickname, this.withdrawn = false});

  final int id;
  final String nickname;
  final bool withdrawn;

  factory ChatPartner.fromJson(Map<String, dynamic> json) => ChatPartner(
        id: json['id'] as int,
        nickname: json['nickname'] as String,
        withdrawn: (json['withdrawn'] as bool?) ?? false,
      );
}

class ChatPost {
  const ChatPost({required this.id, required this.title, required this.status});

  final int id;
  final String title;
  final String status;

  factory ChatPost.fromJson(Map<String, dynamic> json) => ChatPost(
        id: json['id'] as int,
        title: json['title'] as String,
        status: json['status'] as String,
      );
}

class LastMessage {
  const LastMessage({
    required this.content,
    required this.isMine,
    required this.createdAt,
    this.hasImage = false,
  });

  final String content;
  final bool isMine;
  final DateTime createdAt;
  final bool hasImage;

  factory LastMessage.fromJson(Map<String, dynamic> json) => LastMessage(
        content: (json['content'] as String?) ?? '',
        isMine: json['is_mine'] as bool,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        hasImage: (json['has_image'] as bool?) ?? false,
      );
}

class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.post,
    required this.partner,
    required this.myRole,
    required this.lastMessage,
    required this.unreadCount,
    required this.createdAt,
    required this.lastMessageAt,
  });

  final int id;
  final ChatPost? post;
  final ChatPartner partner;
  final String myRole; // 'BUYER' | 'SELLER'
  final LastMessage? lastMessage;
  final int unreadCount;
  final DateTime createdAt;
  final DateTime lastMessageAt;

  factory ConversationSummary.fromJson(Map<String, dynamic> json) => ConversationSummary(
        id: json['id'] as int,
        post: json['post'] == null ? null : ChatPost.fromJson(json['post'] as Map<String, dynamic>),
        partner: ChatPartner.fromJson(json['partner'] as Map<String, dynamic>),
        myRole: json['my_role'] as String,
        lastMessage: json['last_message'] == null
            ? null
            : LastMessage.fromJson(json['last_message'] as Map<String, dynamic>),
        unreadCount: (json['unread_count'] as int?) ?? 0,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        lastMessageAt: DateTime.parse(json['last_message_at'] as String).toLocal(),
      );
}

class TradeReviewState {
  const TradeReviewState({
    required this.tradeId,
    required this.written,
    required this.canWrite,
    required this.deadline,
  });

  final int tradeId;
  final bool written;
  final bool canWrite;
  final DateTime deadline;

  factory TradeReviewState.fromJson(Map<String, dynamic> json) => TradeReviewState(
        tradeId: json['trade_id'] as int,
        written: (json['written'] as bool?) ?? false,
        canWrite: (json['can_write'] as bool?) ?? false,
        deadline: DateTime.parse(json['deadline'] as String).toLocal(),
      );
}

class BlockedUserItem {
  const BlockedUserItem({
    required this.userId,
    required this.nickname,
    required this.createdAt,
  });

  final int userId;
  final String nickname;
  final DateTime createdAt;

  factory BlockedUserItem.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>;
    return BlockedUserItem(
      userId: user['id'] as int,
      nickname: user['nickname'] as String,
      createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
    );
  }
}

class ConversationDetail extends ConversationSummary {
  const ConversationDetail({
    required super.id,
    required super.post,
    required super.partner,
    required super.myRole,
    required super.lastMessage,
    required super.unreadCount,
    required super.createdAt,
    required super.lastMessageAt,
    required this.canSend,
    required this.blockedByMe,
    this.trade,
  });

  final bool canSend;
  final bool blockedByMe;
  final TradeReviewState? trade;

  factory ConversationDetail.fromJson(Map<String, dynamic> json) {
    final base = ConversationSummary.fromJson(json);
    return ConversationDetail(
      id: base.id,
      post: base.post,
      partner: base.partner,
      myRole: base.myRole,
      lastMessage: base.lastMessage,
      unreadCount: base.unreadCount,
      createdAt: base.createdAt,
      lastMessageAt: base.lastMessageAt,
      canSend: (json['can_send'] as bool?) ?? true,
      blockedByMe: (json['blocked_by_me'] as bool?) ?? false,
      trade: json['trade'] == null ? null : TradeReviewState.fromJson(json['trade'] as Map<String, dynamic>),
    );
  }
}

class ConversationPage {
  const ConversationPage({
    required this.items,
    required this.total,
    required this.page,
    required this.size,
  });

  final List<ConversationSummary> items;
  final int total;
  final int page;
  final int size;

  factory ConversationPage.fromJson(Map<String, dynamic> json) => ConversationPage(
        items: [
          for (final item in (json['items'] as List).cast<Map<String, dynamic>>())
            ConversationSummary.fromJson(item),
        ],
        total: json['total'] as int,
        page: json['page'] as int,
        size: json['size'] as int,
      );
}

class MeetingPlace {
  const MeetingPlace({required this.id, required this.name});

  final int id;
  final String name;

  factory MeetingPlace.fromJson(Map<String, dynamic> json) => MeetingPlace(
        id: json['id'] as int,
        name: json['name'] as String,
      );
}

class MessageAppointment {
  const MessageAppointment({
    required this.event,
    required this.id,
    required this.status,
    required this.startsAt,
    required this.placeName,
    required this.isMine,
    required this.isPast,
  });

  final String event;
  final int id;
  final String status; // PROPOSED | ACCEPTED | DECLINED | CANCELLED | REPLACED
  final DateTime startsAt;
  final String placeName;
  final bool isMine;
  final bool isPast;

  factory MessageAppointment.fromJson(Map<String, dynamic> json) => MessageAppointment(
        event: json['event'] as String,
        id: json['id'] as int,
        status: json['status'] as String,
        startsAt: DateTime.parse(json['starts_at'] as String).toLocal(),
        placeName: json['place_name'] as String,
        isMine: (json['is_mine'] as bool?) ?? false,
        isPast: (json['is_past'] as bool?) ?? false,
      );
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.isMine,
    required this.content,
    required this.createdAt,
    this.readAt,
    this.hasImage = false,
    this.appointment,
  });

  final int id;
  final int senderId;
  final bool isMine;
  final String content;
  final DateTime createdAt;
  final DateTime? readAt;
  final bool hasImage;
  final MessageAppointment? appointment;

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as int,
        senderId: json['sender_id'] as int,
        isMine: json['is_mine'] as bool,
        content: (json['content'] as String?) ?? '',
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        readAt: json['read_at'] == null ? null : DateTime.parse(json['read_at'] as String).toLocal(),
        hasImage: (json['has_image'] as bool?) ?? false,
        appointment: json['appointment'] == null
            ? null
            : MessageAppointment.fromJson(json['appointment'] as Map<String, dynamic>),
      );
}

class MessagePage {
  const MessagePage({required this.items, required this.hasMore});

  final List<ChatMessage> items;
  final bool hasMore;

  factory MessagePage.fromJson(Map<String, dynamic> json) => MessagePage(
        items: [
          for (final item in (json['items'] as List).cast<Map<String, dynamic>>())
            ChatMessage.fromJson(item),
        ],
        hasMore: (json['has_more'] as bool?) ?? false,
      );
}

class PriceOffer {
  const PriceOffer({
    required this.id,
    required this.offeredPrice,
    required this.status,
    required this.proposerId,
  });

  final int id;
  final int offeredPrice;
  final String status; // 'PENDING' | 'ACCEPTED' | 'DECLINED' | 'CANCELLED'
  final int proposerId;

  factory PriceOffer.fromJson(Map<String, dynamic> json) => PriceOffer(
        id: json['id'] as int,
        offeredPrice: json['offered_price'] as int,
        status: json['status'] as String,
        proposerId: json['proposer_id'] as int,
      );
}

class ConversationOfferState {
  const ConversationOfferState({
    required this.offer,
    required this.canPropose,
    required this.originalPrice,
  });

  final PriceOffer? offer;
  final bool canPropose;
  final int? originalPrice;

  String get stateKey => '${offer?.id ?? 'none'}:${offer?.status ?? 'none'}';

  factory ConversationOfferState.fromJson(Map<String, dynamic> json) => ConversationOfferState(
        offer: json['offer'] == null ? null : PriceOffer.fromJson(json['offer'] as Map<String, dynamic>),
        canPropose: (json['can_propose'] as bool?) ?? false,
        originalPrice: json['original_price'] as int?,
      );
}
