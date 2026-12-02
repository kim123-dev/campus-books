import 'package:flutter/material.dart';

import '../api/api_error.dart';

/// 공용 신고 대화상자 (사용자·판매글·후기·쪽지 신고에서 함께 사용).
class ReportDialog extends StatefulWidget {
  const ReportDialog({super.key, required this.title, required this.onSubmit});

  final String title;
  final Future<void> Function(String reason, String? description) onSubmit;

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  static const _reasons = [
    ('FRAUD', '사기 의심'),
    ('ABUSE', '욕설·비방'),
    ('SPAM', '스팸·광고'),
    ('INAPPROPRIATE', '부적절한 내용'),
    ('OTHER', '기타'),
  ];

  String _reason = 'FRAUD';
  final _description = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reason == 'OTHER' && _description.text.trim().isEmpty) {
      setState(() => _error = '기타 사유는 설명을 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_reason, _description.text);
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
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              key: const Key('report-reason-dropdown'),
              initialValue: _reason,
              decoration: const InputDecoration(labelText: '신고 사유'),
              items: [
                for (final (value, label) in _reasons)
                  DropdownMenuItem(value: value, child: Text(label)),
              ],
              onChanged: _busy ? null : (v) => setState(() => _reason = v ?? 'FRAUD'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('report-desc-input'),
              controller: _description,
              enabled: !_busy,
              maxLength: 500,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _reason == 'OTHER' ? '상세 설명 (필수)' : '상세 설명 (선택)',
              ),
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
          key: const Key('report-submit-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '접수 중…' : '신고 접수'),
        ),
      ],
    );
  }
}
