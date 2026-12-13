import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../api/api_error.dart';
import '../chat/chat_api.dart';
import '../chat/chat_models.dart';
import '../l10n.dart';
import '../posts/post_format.dart';
import '../providers.dart';
import '../widgets/report_dialog.dart';
import '../widgets/state_views.dart';

/// 1:1 채팅방. 열려 있는 동안 4초 간격으로 새 메시지를 확인하고, 위로 스크롤해 이전 대화를 더 볼 수 있다.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId});

  final int conversationId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  static const _pollInterval = Duration(seconds: 4);

  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _offerInput = TextEditingController();

  ConversationDetail? _detail;
  ConversationOfferState? _offerState;
  String? _dismissedOfferKey;
  bool _offerFormOpen = false;
  bool _offerBusy = false;
  List<ChatMessage> _messages = [];
  final Map<int, String> _translations = {};
  bool _showTranslations = false;
  bool _translating = false;
  bool _loading = true;
  bool _hasOlder = false;
  bool _loadingOlder = false;
  bool _sending = false;
  bool _polling = false;
  String? _error;
  Timer? _pollTimer;
  Timer? _typingHideTimer;
  DateTime? _lastTypingSentAt;
  String? _typingNickname;
  StreamSubscription<Map<String, dynamic>>? _sseSub;

  @override
  void initState() {
    super.initState();
    _loadInitial();
    final realtime = ref.read(realtimeClientProvider)..start();
    _sseSub = realtime.events.listen((event) {
      if (!mounted) return;
      final type = event['type'] as String?;
      final cid = event['conversation_id'];
      if (type == 'typing') {
        if (cid == widget.conversationId) {
          _showPartnerTyping(event['nickname'] as String?);
        }
        return;
      }
      if (cid == null || cid == widget.conversationId) {
        _clearPartnerTyping();
        _pollNew();
        _loadOffer();
      }
    });
  }

  /// 상대방 입력 중 SSE를 받으면 3.5초간 표시하고, 새 이벤트가 없으면 자동으로 숨긴다.
  void _showPartnerTyping(String? nickname) {
    _typingHideTimer?.cancel();
    final name = (nickname != null && nickname.trim().isNotEmpty)
        ? nickname.trim()
        : (_detail?.partner.nickname ?? '상대방');
    setState(() => _typingNickname = name);
    _typingHideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) setState(() => _typingNickname = null);
    });
  }

  void _clearPartnerTyping() {
    _typingHideTimer?.cancel();
    if (_typingNickname != null) {
      setState(() => _typingNickname = null);
    }
  }

  /// 입력 중 신호를 2초 간격으로 쓰로틀링해 서버 부하를 줄인다.
  void _onInputChanged(String value) {
    if (value.trim().isEmpty || _detail?.canSend != true) return;
    final now = DateTime.now();
    if (_lastTypingSentAt != null && now.difference(_lastTypingSentAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastTypingSentAt = now;
    ref.read(chatApiProvider).notifyTyping(widget.conversationId);
  }

  @override
  void dispose() {
    _sseSub?.cancel();
    _pollTimer?.cancel();
    _typingHideTimer?.cancel();
    _scroll.dispose();
    _input.dispose();
    _offerInput.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(chatApiProvider);
      final results = await Future.wait<Object?>([
        api.detail(widget.conversationId),
        api.listMessages(widget.conversationId, limit: messagePageLimit),
      ]);
      if (!mounted) return;
      final detail = results[0] as ConversationDetail;
      final page = results[1] as MessagePage;
      setState(() {
        _detail = detail;
        _messages = page.items;
        _hasOlder = page.hasMore;
      });
      // 메시지 조회 시 서버가 상대 메시지를 읽음 처리하므로 배지를 즉시 줄인다.
      ref.read(unreadCountProvider).refresh();
      _loadOffer();
      _scrollToBottom(animate: false);
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadOffer() async {
    try {
      final state = await ref.read(chatApiProvider).getOffer(widget.conversationId);
      if (mounted) setState(() => _offerState = state);
    } catch (_) {
      // 보조 기능이라 실패해도 대화는 그대로 이어간다.
    }
  }

  Future<void> _submitOffer() async {
    final price = int.tryParse(_offerInput.text.trim());
    if (price == null || price < 0 || _offerBusy) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('0원 이상의 정수로 입력해 주세요.')));
      return;
    }
    setState(() => _offerBusy = true);
    try {
      await ref.read(chatApiProvider).createOffer(widget.conversationId, price);
      if (!mounted) return;
      _offerInput.clear();
      setState(() => _offerFormOpen = false);
      await _loadOffer();
      await _pollNew();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    } finally {
      if (mounted) setState(() => _offerBusy = false);
    }
  }

  Future<void> _respondOffer(int offerId, String action) async {
    if (_offerBusy) return;
    setState(() => _offerBusy = true);
    try {
      await ref.read(chatApiProvider).respondOffer(widget.conversationId, offerId, action);
      if (!mounted) return;
      await _loadOffer();
      await _pollNew();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    } finally {
      if (mounted) setState(() => _offerBusy = false);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      // SSE 스트림이 살아 있으면 불필요한 4초 폴링을 건너뛴다(끊겼을 때만 폴백).
      if (!ref.read(realtimeClientProvider).isConnected) {
        _pollNew();
      }
    });
  }

  Future<void> _pollNew() async {
    if (!mounted || _polling || _detail == null) return;
    _polling = true;
    try {
      final serverMessages = _messages.where((m) => m.id > 0).toList();
      final afterId = serverMessages.isNotEmpty ? serverMessages.last.id : null;
      final page = await ref.read(chatApiProvider).listMessages(
            widget.conversationId,
            afterId: afterId,
            limit: messagePageLimit,
          );
      if (!mounted || page.items.isEmpty) return;
      final nearBottom = _isNearBottom();
      final seen = _messages.map((m) => m.id).toSet();
      final fresh = page.items.where((m) => seen.add(m.id)).toList();
      if (fresh.isEmpty) return;
      setState(() => _messages = [..._messages, ...fresh]);
      ref.read(unreadCountProvider).refresh();
      if (nearBottom) _scrollToBottom(animate: true);
    } catch (_) {
      // 일시적인 네트워크 끊김은 다음 주기에 다시 시도한다.
    } finally {
      _polling = false;
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasOlder || _messages.isEmpty) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await ref.read(chatApiProvider).listMessages(
            widget.conversationId,
            beforeId: _messages.first.id,
            limit: messagePageLimit,
          );
      if (!mounted) return;
      final seen = _messages.map((m) => m.id).toSet();
      final older = page.items.where((m) => seen.add(m.id)).toList();
      setState(() {
        _messages = [...older, ..._messages];
        _hasOlder = page.hasMore;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending || !(_detail?.canSend ?? false)) return;
    // 낙관적 전송: 서버 응답 전에 말풍선을 즉시 띄우고, 성공 시 확정·실패 시 되돌린다.
    final tempId = -DateTime.now().microsecondsSinceEpoch;
    final optimistic = ChatMessage(
      id: tempId,
      senderId: -1,
      isMine: true,
      content: text,
      createdAt: DateTime.now().toUtc(),
    );
    _input.clear();
    setState(() {
      _sending = true;
      _messages = [..._messages, optimistic];
    });
    _scrollToBottom(animate: true);
    try {
      final created = await ref.read(chatApiProvider).sendMessage(widget.conversationId, text);
      if (!mounted) return;
      setState(() {
        final withoutTemp = _messages.where((m) => m.id != tempId).toList();
        if (!withoutTemp.any((m) => m.id == created.id)) {
          withoutTemp.add(created);
        }
        _messages = withoutTemp;
      });
      _scrollToBottom(animate: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages = _messages.where((m) => m.id != tempId).toList();
      });
      if (_input.text.isEmpty) _input.text = text;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleChatTranslations() async {
    if (_showTranslations) {
      setState(() => _showTranslations = false);
      return;
    }
    final lang = ref.read(localeProvider).value;
    final target = switch (lang) {
      AppLang.en => 'en',
      AppLang.zh => 'zh-CN',
      AppLang.ko => 'ko',
    };
    final toTranslate = _messages
        .where((m) => m.id > 0 && !m.isMine && m.content.trim().isNotEmpty && !_translations.containsKey(m.id))
        .take(30)
        .toList();
    if (toTranslate.isEmpty) {
      setState(() => _showTranslations = true);
      return;
    }
    if (_translating) return;
    setState(() => _translating = true);
    final results = await ref.read(postApiProvider).translate(
      [for (final m in toTranslate) m.content],
      target,
    );
    if (!mounted) return;
    setState(() {
      _translating = false;
      if (results != null) {
        for (var i = 0; i < toTranslate.length && i < results.length; i++) {
          _translations[toTranslate[i].id] = results[i];
        }
        _showTranslations = true;
      }
    });
    if (results == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('번역에 실패했습니다. 잠시 후 다시 시도해 주세요.')));
    }
  }

  /// 갤러리에서 사진을 골라 쪽지로 바로 전송한다.
  Future<void> _pickAndSendImage() async {
    if (_sending || !(_detail?.canSend ?? false)) return;
    final picked = await ref.read(imagePickerProvider).pickImage(
          source: ImageSource.gallery,
          maxWidth: 1600,
          imageQuality: 85,
        );
    if (picked == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final bytes = await picked.readAsBytes();
      final caption = _input.text.trim();
      final created = await ref.read(chatApiProvider).sendImage(
            widget.conversationId,
            bytes,
            picked.name,
            content: caption,
          );
      if (!mounted) return;
      if (caption.isNotEmpty) _input.clear();
      setState(() {
        if (!_messages.any((m) => m.id == created.id)) {
          _messages = [..._messages, created];
        }
      });
      _scrollToBottom(animate: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  bool _isNearBottom() {
    if (!_scroll.hasClients) return true;
    return _scroll.position.maxScrollExtent - _scroll.position.pixels <= 120;
  }

  void _scrollToBottom({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  Future<void> _reloadDetail() async {
    try {
      final updated = await ref.read(chatApiProvider).detail(widget.conversationId);
      if (mounted) setState(() => _detail = updated);
    } catch (_) {
      // 일시적 오류는 무시
    }
  }

  Future<void> _openReviewDialog(TradeReviewState trade) async {
    final submitted = await showDialog<bool>(
      context: context,
      builder: (_) => _ReviewDialog(
        api: ref.read(chatApiProvider),
        tradeId: trade.tradeId,
        partnerNickname: _detail?.partner.nickname ?? '상대방',
      ),
    );
    if (submitted == true && mounted) {
      await _reloadDetail();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('거래 후기를 남겼습니다.')));
    }
  }

  Future<void> _openReportDialog(ChatPartner partner) async {
    final reported = await showDialog<bool>(
      context: context,
      builder: (_) => ReportDialog(
        title: '${partner.nickname}님 신고',
        onSubmit: (reason, desc) => ref.read(chatApiProvider).reportUser(
              partner.id,
              reason: reason,
              description: desc,
            ),
      ),
    );
    if (reported == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('신고가 접수되었습니다.')));
    }
  }

  Future<void> _toggleBlock(ConversationDetail detail) async {
    final api = ref.read(chatApiProvider);
    final blocking = !detail.blockedByMe;
    if (blocking) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('사용자 차단'),
          content: Text('${detail.partner.nickname}님을 차단할까요? 차단하면 서로 쪽지를 보낼 수 없습니다.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('취소')),
            FilledButton(
              key: const Key('confirm-block-btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('차단'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      if (blocking) {
        await api.blockUser(detail.partner.id);
      } else {
        await api.unblockUser(detail.partner.id);
      }
      if (!mounted) return;
      await _reloadDetail();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(blocking ? '상대를 차단했습니다.' : '차단을 해제했습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  Future<void> _confirmLeave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('대화방 나가기'),
        content: const Text('대화방을 나가면 내 쪽지함에서 사라집니다. 계속할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('취소')),
          FilledButton(
            key: const Key('confirm-leave-btn'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('나가기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(chatApiProvider).leaveConversation(widget.conversationId);
      if (!mounted) return;
      ref.read(unreadCountProvider).refresh();
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go('/messages');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(detail?.partner.nickname ?? '쪽지'),
        actions: [
          if (detail != null)
            IconButton(
              key: const Key('chat-translate-btn'),
              tooltip: _showTranslations ? '번역 숨기기' : '상대 메시지 번역',
              onPressed: _translating ? null : _toggleChatTranslations,
              icon: _translating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.translate,
                      color: _showTranslations ? Theme.of(context).colorScheme.primary : null,
                    ),
            ),
          if (detail != null)
            PopupMenuButton<String>(
              key: const Key('chat-more-menu'),
              tooltip: '대화 관리',
              onSelected: (action) {
                switch (action) {
                  case 'report':
                    _openReportDialog(detail.partner);
                  case 'block':
                    _toggleBlock(detail);
                  case 'leave':
                    _confirmLeave();
                }
              },
              itemBuilder: (context) => [
                if (!detail.partner.withdrawn) ...[
                  const PopupMenuItem(value: 'report', child: Text('상대 신고')),
                  PopupMenuItem(
                    value: 'block',
                    child: Text(detail.blockedByMe ? '차단 해제' : '상대 차단'),
                  ),
                ],
                PopupMenuItem(
                  value: 'leave',
                  child: Text('대화방 나가기', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              ],
            ),
        ],
      ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: _error!, onRetry: _loadInitial)
              : Column(
                  children: [
                    if (detail != null) _PostBanner(detail: detail),
                    if (detail != null) _offerBanner(detail),
                    if (detail != null) _reviewBanner(detail),
                    Expanded(child: _messageList()),
                    if (_typingNickname != null)
                      Container(
                        key: const Key('chat-typing-indicator'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        color: Theme.of(context).colorScheme.surface,
                        child: Text(
                          '$_typingNickname님이 입력 중...',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ),
                    if (detail != null) _inputBar(detail),
                  ],
                ),
    );
  }

  /// 거래 완료 후 후기 작성 가능 배너 (이미 작성했으면 완료 안내 표시)
  Widget _reviewBanner(ConversationDetail detail) {
    final trade = detail.trade;
    if (trade == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (trade.written) {
      return Container(
        key: const Key('review-done-banner'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          border: Border(bottom: BorderSide(color: cs.outlineVariant)),
        ),
        child: Text('거래 후기를 남겼습니다.', style: theme.textTheme.bodySmall),
      );
    }
    if (!trade.canWrite) return const SizedBox.shrink();
    return Container(
      key: const Key('review-banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '거래가 완료되었어요! 후기를 남겨 주세요.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          FilledButton(
            key: const Key('write-review-btn'),
            onPressed: () => _openReviewDialog(trade),
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: const Text('후기 작성'),
          ),
        ],
      ),
    );
  }

  Widget _offerBanner(ConversationDetail detail) {
    final state = _offerState;
    if (state == null) return const SizedBox.shrink();
    final offer = state.offer;
    final canPropose = state.canPropose && detail.canSend;
    final hasVisible = offer != null && (offer.status == 'PENDING' || offer.status == 'ACCEPTED');
    if ((!hasVisible && !canPropose) || _dismissedOfferKey == state.stateKey) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isAccepted = offer != null && offer.status == 'ACCEPTED';

    return Container(
      key: const Key('offer-banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      decoration: BoxDecoration(
        color: isAccepted ? cs.secondaryContainer : cs.surfaceContainerHighest,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (offer != null && offer.status == 'PENDING') ...[
                      Text(
                        '가격 제안 · ${formatPrice(offer.offeredPrice)} (응답 대기 중)',
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (detail.myRole == 'SELLER') ...[
                        FilledButton(
                          key: const Key('offer-accept'),
                          onPressed: _offerBusy ? null : () => _respondOffer(offer.id, 'ACCEPT'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(56, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('수락'),
                        ),
                        OutlinedButton(
                          key: const Key('offer-decline'),
                          onPressed: _offerBusy ? null : () => _respondOffer(offer.id, 'DECLINE'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(56, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('거절'),
                        ),
                      ] else
                        OutlinedButton(
                          key: const Key('offer-cancel'),
                          onPressed: _offerBusy ? null : () => _respondOffer(offer.id, 'CANCEL'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(56, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('제안 취소'),
                        ),
                    ] else if (isAccepted) ...[
                      Text(
                        '가격 제안 수락됨 · ${formatPrice(offer.offeredPrice)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.onSecondaryContainer,
                        ),
                      ),
                    ] else if (canPropose) ...[
                      OutlinedButton(
                        key: const Key('offer-open-form'),
                        onPressed: () => setState(() => _offerFormOpen = !_offerFormOpen),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(72, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('가격 제안'),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: const Key('offer-close'),
                tooltip: '닫기',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _dismissedOfferKey = state.stateKey;
                  _offerFormOpen = false;
                }),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          if (canPropose && !isAccepted && _offerFormOpen) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('offer-input'),
                    controller: _offerInput,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: state.originalPrice != null
                          ? '희망 가격 (${formatPrice(state.originalPrice!)} 미만)'
                          : '희망 가격 (원)',
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('offer-submit'),
                  onPressed: _offerBusy ? null : _submitOffer,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(72, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('제안 보내기'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _messageList() {
    if (_messages.isEmpty) {
      return const MessageView(
        icon: Icons.chat_bubble_outline,
        title: '아직 메시지가 없습니다',
        body: '첫 메시지를 보내 거래를 시작해 보세요.',
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      itemCount: _messages.length + (_hasOlder ? 1 : 0),
      itemBuilder: (context, index) {
        if (_hasOlder && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Center(
              child: TextButton(
                onPressed: _loadingOlder ? null : _loadOlder,
                child: Text(_loadingOlder ? '불러오는 중…' : '이전 메시지 보기'),
              ),
            ),
          );
        }
        final msg = _messages[_hasOlder ? index - 1 : index];
        return _MessageBubble(
          message: msg,
          translatedText: _showTranslations && !msg.isMine ? _translations[msg.id] : null,
          onAppointmentAction: _handleAppointmentAction,
          onReportMessage: msg.isMine ? null : () => _openMessageReportDialog(msg.id),
        );
      },
    );
  }

  Future<void> _openAppointmentDialog() async {
    final created = await showDialog<ChatMessage>(
      context: context,
      builder: (_) => _AppointmentDialog(
        api: ref.read(chatApiProvider),
        conversationId: widget.conversationId,
      ),
    );
    if (created != null && mounted) {
      setState(() {
        if (!_messages.any((m) => m.id == created.id)) {
          _messages = [..._messages, created];
        }
      });
      _scrollToBottom(animate: true);
    }
  }

  Future<void> _handleAppointmentAction(int appointmentId, String action) async {
    try {
      final created = await ref.read(chatApiProvider).respondAppointment(appointmentId, action);
      if (!mounted) return;
      setState(() {
        if (!_messages.any((m) => m.id == created.id)) {
          _messages = [..._messages, created];
        }
      });
      // 앞의 제안 카드 상태도 최신화되도록 전체 메시지를 다시 동기화한다.
      await _loadInitial();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  Future<void> _openMessageReportDialog(int messageId) async {
    final reported = await showDialog<bool>(
      context: context,
      builder: (_) => ReportDialog(
        title: '쪽지 신고',
        onSubmit: (reason, desc) => ref.read(chatApiProvider).reportMessage(
              messageId,
              reason: reason,
              description: desc,
            ),
      ),
    );
    if (reported == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('쪽지 신고가 접수되었습니다.')));
    }
  }

  Widget _inputBar(ConversationDetail detail) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (!detail.canSend) {
      return SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            border: Border(top: BorderSide(color: cs.outlineVariant)),
          ),
          child: Text(
            '이 사용자에게는 쪽지를 보낼 수 없습니다.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(top: BorderSide(color: cs.outlineVariant)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              key: const Key('chat-add-photo'),
              tooltip: '사진 추가',
              onPressed: _sending ? null : _pickAndSendImage,
              icon: const Icon(Icons.add_photo_alternate_outlined),
            ),
            if (detail.post != null && detail.post!.status != 'SOLD')
              IconButton(
                key: const Key('chat-propose-appointment'),
                tooltip: '직거래 약속 잡기',
                onPressed: _sending ? null : _openAppointmentDialog,
                icon: const Icon(Icons.event_available_outlined),
              ),
            Expanded(
              child: TextField(
                key: const Key('chat-input'),
                controller: _input,
                maxLength: 1000,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onChanged: _onInputChanged,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: '메시지를 입력하세요',
                  counterText: '',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              key: const Key('chat-send'),
              tooltip: '보내기',
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _PostBanner extends StatelessWidget {
  const _PostBanner({required this.detail});

  final ConversationDetail detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final post = detail.post;
    return Material(
      color: cs.surfaceContainerLow,
      child: InkWell(
        onTap: post == null ? null : () => context.push('/posts/${post.id}'),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  post != null ? '[${statusLabels[post.status] ?? post.status}] ${post.title}' : '삭제된 게시글',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: post != null ? cs.onSurface : cs.outline,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (post != null) Icon(Icons.chevron_right, size: 20, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    this.translatedText,
    this.onAppointmentAction,
    this.onReportMessage,
  });

  final ChatMessage message;
  final String? translatedText;
  final void Function(int appointmentId, String action)? onAppointmentAction;
  final VoidCallback? onReportMessage;

  static const _apptStatusLabels = {
    'PROPOSED': '제안됨',
    'ACCEPTED': '수락됨',
    'DECLINED': '거절됨',
    'CANCELLED': '취소됨',
    'REPLACED': '변경됨',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mine = message.isMine;
    final appt = message.appointment;

    final h = message.createdAt.hour.toString().padLeft(2, '0');
    final m = message.createdAt.minute.toString().padLeft(2, '0');
    final timeWidget = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text('$h:$m', style: theme.textTheme.labelSmall?.copyWith(color: cs.outline)),
    );

    final bubble = Flexible(
      child: GestureDetector(
        onLongPress: onReportMessage,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: mine ? cs.primary : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.hasImage) ...[
                _ChatPhotoThumb(messageId: message.id),
                if (message.content.isNotEmpty) const SizedBox(height: 6),
              ],
              if (appt != null) ...[
                _buildAppointmentCard(context, appt, mine),
              ] else if (message.content.isNotEmpty) ...[
                Text(
                  message.content,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: mine
                        ? cs.onPrimary.withValues(alpha: message.id < 0 ? 0.7 : 1.0)
                        : cs.onSurface,
                  ),
                ),
                if (translatedText != null && translatedText!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    translatedText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.primary,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: mine ? [timeWidget, bubble] : [bubble, timeWidget],
      ),
    );
  }

  Widget _buildAppointmentCard(BuildContext context, MessageAppointment appt, bool mine) {
    final cs = Theme.of(context).colorScheme;
    final fg = mine ? cs.onPrimary : cs.onSurface;
    final statusText = appt.isPast ? '지남' : (_apptStatusLabels[appt.status] ?? appt.status);
    final dt = appt.startsAt;
    final timeStr =
        '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    final canRespond = !appt.isMine && appt.status == 'PROPOSED' && !appt.isPast;
    final canCancel = appt.isMine && (appt.status == 'PROPOSED' || appt.status == 'ACCEPTED') && !appt.isPast;

    return Column(
      key: Key('appointment-card-${appt.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_available, size: 16, color: fg),
            const SizedBox(width: 6),
            Text('직거래 약속 ($statusText)', style: TextStyle(fontWeight: FontWeight.w700, color: fg)),
          ],
        ),
        const SizedBox(height: 4),
        Text('일시: $timeStr', style: TextStyle(fontSize: 13, color: fg)),
        Text('장소: ${appt.placeName}', style: TextStyle(fontSize: 13, color: fg)),
        if (canRespond || canCancel) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              if (canRespond) ...[
                FilledButton.tonal(
                  key: Key('appt-accept-${appt.id}'),
                  onPressed: () => onAppointmentAction?.call(appt.id, 'accept'),
                  style: FilledButton.styleFrom(minimumSize: const Size(52, 32), padding: const EdgeInsets.symmetric(horizontal: 10)),
                  child: const Text('수락'),
                ),
                OutlinedButton(
                  key: Key('appt-decline-${appt.id}'),
                  onPressed: () => onAppointmentAction?.call(appt.id, 'decline'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(52, 32), padding: const EdgeInsets.symmetric(horizontal: 10)),
                  child: const Text('거절'),
                ),
              ],
              if (canCancel)
                OutlinedButton(
                  key: Key('appt-cancel-${appt.id}'),
                  onPressed: () => onAppointmentAction?.call(appt.id, 'cancel'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: fg,
                    side: BorderSide(color: fg.withValues(alpha: 0.5)),
                    minimumSize: const Size(52, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text('취소'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 쪽지 사진 썸네일. 탭하면 전체 화면으로 원본 크기를 확대해 볼 수 있다.
class _ChatPhotoThumb extends ConsumerStatefulWidget {
  const _ChatPhotoThumb({required this.messageId});

  final int messageId;

  @override
  ConsumerState<_ChatPhotoThumb> createState() => _ChatPhotoThumbState();
}

class _ChatPhotoThumbState extends ConsumerState<_ChatPhotoThumb> {
  static const _maxCacheEntries = 50;
  static final Map<int, Uint8List> _thumbCache = {};
  Uint8List? _bytes;
  bool _failed = false;

  static void _putCache(int id, Uint8List bytes) {
    if (_thumbCache.length >= _maxCacheEntries && !_thumbCache.containsKey(id)) {
      _thumbCache.remove(_thumbCache.keys.first);
    }
    _thumbCache[id] = bytes;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = _thumbCache[widget.messageId];
    if (cached != null) {
      setState(() => _bytes = cached);
      return;
    }
    try {
      final bytes = await ref.read(chatApiProvider).fetchMessageImage(widget.messageId, size: 'thumb');
      if (bytes.isEmpty) throw StateError('empty');
      _putCache(widget.messageId, bytes);
      if (mounted) setState(() => _bytes = bytes);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _openFull() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: FutureBuilder<Uint8List>(
                future: ref.read(chatApiProvider).fetchMessageImage(widget.messageId, size: 'full'),
                builder: (context, snap) {
                  final data = snap.data ?? _bytes;
                  if (data == null) return const CircularProgressIndicator(color: Colors.white);
                  return InteractiveViewer(minScale: 1, maxScale: 4, child: Image.memory(data));
                },
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: SafeArea(
                child: IconButton(
                  tooltip: '닫기',
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_failed) {
      return Container(
        width: 160,
        height: 110,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10)),
        child: const Text('[사진 불러오기 실패]', style: TextStyle(fontSize: 12)),
      );
    }
    if (_bytes == null) {
      return Container(
        width: 160,
        height: 120,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10)),
        child: const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return GestureDetector(
      key: Key('chat-photo-${widget.messageId}'),
      onTap: _openFull,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200, maxHeight: 200),
          child: Image.memory(_bytes!, fit: BoxFit.cover),
        ),
      ),
    );
  }
}

/// 거래 후기 작성 대화상자 (좋아요/아쉬워요 + 선택 한줄평)
class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.api, required this.tradeId, required this.partnerNickname});
  final ChatApi api;
  final int tradeId;
  final String partnerNickname;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  String _rating = 'GOOD';
  final _content = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.createReview(widget.tradeId, rating: _rating, content: _content.text);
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
      title: Text('${widget.partnerNickname}님과의 거래 후기'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              key: const Key('review-rating-selector'),
              segments: const [
                ButtonSegment(value: 'GOOD', label: Text('좋아요'), icon: Icon(Icons.thumb_up_outlined)),
                ButtonSegment(value: 'BAD', label: Text('아쉬워요'), icon: Icon(Icons.thumb_down_outlined)),
              ],
              selected: {_rating},
              onSelectionChanged: _busy ? null : (next) => setState(() => _rating = next.first),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('review-content-input'),
              controller: _content,
              enabled: !_busy,
              maxLength: 200,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '후기 내용 (선택, 최대 200자)'),
            ),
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
        FilledButton(
          key: const Key('review-submit-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '등록 중…' : '후기 등록'),
        ),
      ],
    );
  }
}

/// 직거래 약속 제안 대화상자 (날짜·시각·추천 장소 또는 직접 입력)
class _AppointmentDialog extends StatefulWidget {
  const _AppointmentDialog({required this.api, required this.conversationId});
  final ChatApi api;
  final int conversationId;

  @override
  State<_AppointmentDialog> createState() => _AppointmentDialogState();
}

class _AppointmentDialogState extends State<_AppointmentDialog> {
  DateTime _date = DateTime.now().add(const Duration(days: 1));
  TimeOfDay _time = const TimeOfDay(hour: 14, minute: 0);
  List<MeetingPlace> _places = const [];
  int? _selectedPlaceId;
  final _customPlace = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPlaces();
  }

  @override
  void dispose() {
    _customPlace.dispose();
    super.dispose();
  }

  Future<void> _loadPlaces() async {
    try {
      final places = await widget.api.listMeetingPlaces(widget.conversationId);
      if (mounted) setState(() => _places = places);
    } catch (_) {}
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _submit() async {
    final custom = _customPlace.text.trim();
    if (_selectedPlaceId == null && custom.isEmpty) {
      setState(() => _error = '만남 장소를 선택하거나 직접 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final dateStr =
        '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
    final timeStr =
        '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';
    try {
      final created = await widget.api.proposeAppointment(
        widget.conversationId,
        date: dateStr,
        time: timeStr,
        meetingPlaceId: _selectedPlaceId,
        placeName: _selectedPlaceId == null ? custom : null,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel = '${_date.year}.${_date.month.toString().padLeft(2, '0')}.${_date.day.toString().padLeft(2, '0')}';
    final timeLabel = '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';
    return AlertDialog(
      title: const Text('직거래 약속 잡기'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _pickDate,
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: Text(dateLabel),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _pickTime,
                    icon: const Icon(Icons.access_time, size: 16),
                    label: Text(timeLabel),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_places.isNotEmpty) ...[
              DropdownButtonFormField<int?>(
                initialValue: _selectedPlaceId,
                decoration: const InputDecoration(labelText: '추천 만남 장소'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('직접 입력')),
                  for (final p in _places) DropdownMenuItem<int?>(value: p.id, child: Text(p.name)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _selectedPlaceId = v),
              ),
              const SizedBox(height: 10),
            ],
            if (_selectedPlaceId == null)
              TextField(
                key: const Key('appt-place-input'),
                controller: _customPlace,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: '만남 장소 (예: 중앙도서관 1층)'),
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
          key: const Key('appt-submit-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '제안 중…' : '약속 제안'),
        ),
      ],
    );
  }
}
