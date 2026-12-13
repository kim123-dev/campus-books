import 'package:flutter/material.dart';

import '../api/api_error.dart';
import '../posts/post_api.dart';
import '../posts/post_models.dart';

/// 동네 검색 바텀 시트 결과. cleared=true면 기존 동네 해제, location!=null이면 새 동네 선택.
class LocationPickResult {
  const LocationPickResult({this.location, this.cleared = false});

  final PostLocation? location;
  final bool cleared;
}

/// 당근 스타일 동네 검색·선택 바텀 시트를 연다.
Future<LocationPickResult?> showLocationPickerSheet(
  BuildContext context, {
  required PostApi api,
  PostLocation? current,
  String title = '내 동네 설정',
}) {
  return showModalBottomSheet<LocationPickResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _LocationPickerSheet(api: api, current: current, title: title),
  );
}

class _LocationPickerSheet extends StatefulWidget {
  const _LocationPickerSheet({required this.api, required this.current, required this.title});

  final PostApi api;
  final PostLocation? current;
  final String title;

  @override
  State<_LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<_LocationPickerSheet> {
  final _ctrl = TextEditingController();
  List<PostLocation> _results = const [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.api.searchLocations(q);
      if (!mounted) return;
      setState(() {
        _results = items;
        if (items.isEmpty) _error = '일치하는 동네를 찾지 못했습니다. 구·동 이름으로 검색해 보세요.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (widget.current != null)
                  TextButton(
                    key: const Key('location-clear-btn'),
                    style: TextButton.styleFrom(foregroundColor: cs.error),
                    onPressed: () => Navigator.of(context).pop(const LocationPickResult(cleared: true)),
                    child: const Text('동네 해제'),
                  ),
              ],
            ),
            if (widget.current != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  widget.current!.verified
                      ? '현재 동네: ${widget.current!.regionName} (GPS 인증됨 ✓)'
                      : '현재 동네: ${widget.current!.regionName}',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('location-search-input'),
                    controller: _ctrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: const InputDecoration(
                      hintText: '동네 이름 검색 (예: 신림동, 강남구)',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('location-search-submit'),
                  onPressed: _loading ? null : _search,
                  child: _loading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('검색'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
            ],
            if (_results.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final item = _results[index];
                    return OutlinedButton.icon(
                      key: Key('location-result-$index'),
                      onPressed: () => Navigator.of(context).pop(LocationPickResult(location: item)),
                      icon: const Icon(Icons.location_on_outlined, size: 18),
                      label: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(item.regionName),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
