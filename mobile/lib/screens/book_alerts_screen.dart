import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_error.dart';
import '../posts/post_format.dart';
import '../providers.dart';
import '../widgets/state_views.dart';

/// 찾는 교재 키워드 알림 조건 등록·삭제 화면 (/users/me/alerts).
class BookAlertsScreen extends ConsumerStatefulWidget {
  const BookAlertsScreen({super.key});

  @override
  ConsumerState<BookAlertsScreen> createState() => _BookAlertsScreenState();
}

class _BookAlertsScreenState extends ConsumerState<BookAlertsScreen> {
  final _keyword = TextEditingController();
  final _maxPrice = TextEditingController();
  List<Map<String, dynamic>> _items = const [];
  int _maxCount = 10;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyword.dispose();
    _maxPrice.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(dioProvider).get<dynamic>('/users/me/alerts');
      final data = res.data as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _items = (data['items'] as List).cast<Map<String, dynamic>>();
        _maxCount = (data['max_count'] as int?) ?? 10;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    final kw = _keyword.text.trim();
    if (kw.length < 2) {
      setState(() => _formError = '키워드는 2글자 이상 입력해 주세요.');
      return;
    }
    final priceRaw = _maxPrice.text.trim();
    int? maxPrice;
    if (priceRaw.isNotEmpty) {
      maxPrice = int.tryParse(priceRaw);
      if (maxPrice == null || maxPrice < 0) {
        setState(() => _formError = '최대 가격은 0 이상의 숫자로 입력해 주세요.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      await ref.read(dioProvider).post<dynamic>(
        '/users/me/alerts',
        data: {
          'keyword': kw,
          'max_price': ?maxPrice,
        },
      );
      if (!mounted) return;
      _keyword.clear();
      _maxPrice.clear();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _formError = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(int id) async {
    try {
      await ref.read(dioProvider).delete<dynamic>('/users/me/alerts/$id');
      if (!mounted) return;
      setState(() => _items = _items.where((e) => e['id'] != id).toList());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('찾는 교재 알림 (${_items.length}/$_maxCount)')),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text('원하는 교재명·과목명을 등록하면 새 글이 올라올 때 알림을 받아요.', style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('alert-keyword-input'),
                        controller: _keyword,
                        enabled: !_busy,
                        decoration: const InputDecoration(labelText: '교재명 또는 과목명 (2자 이상)'),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('alert-max-price-input'),
                              controller: _maxPrice,
                              enabled: !_busy,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '최대 가격 (선택, 원)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            key: const Key('alert-add-btn'),
                            onPressed: _busy ? null : _create,
                            child: Text(_busy ? '등록 중…' : '조건 등록'),
                          ),
                        ],
                      ),
                      if (_formError != null) ...[
                        const SizedBox(height: 8),
                        Text(_formError!, style: TextStyle(color: theme.colorScheme.error)),
                      ],
                      const SizedBox(height: 20),
                      const Divider(height: 1),
                      if (_items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: Text(
                              '등록한 알림 조건이 없습니다.',
                              style: TextStyle(color: theme.colorScheme.outline),
                            ),
                          ),
                        )
                      else
                        for (final item in _items)
                          ListTile(
                            key: Key('book-alert-${item['id']}'),
                            contentPadding: EdgeInsets.zero,
                            title: Text(item['keyword'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              item['max_price'] == null
                                  ? '가격 제한 없음'
                                  : '${formatPrice(item['max_price'] as int)} 이하',
                            ),
                            trailing: IconButton(
                              key: Key('delete-alert-${item['id']}'),
                              tooltip: '삭제',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(item['id'] as int),
                            ),
                          ),
                    ],
                  ),
                ),
    );
  }
}
