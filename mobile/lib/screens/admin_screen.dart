import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../admin/admin_api.dart';
import '../api/api_error.dart';
import '../posts/post_format.dart';
import '../providers.dart';
import '../widgets/state_views.dart';

/// 모바일 관리자 화면: 대시보드 · 신고 · 사용자 · 글/후기 · 학교/기록 5개 탭.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('관리자 페이지'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: '대시보드'),
              Tab(text: '신고'),
              Tab(text: '사용자'),
              Tab(text: '글·후기'),
              Tab(text: '학교·기록'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _DashboardTab(),
            _ReportsTab(),
            _UsersTab(),
            _ContentTab(),
            _SchoolsAndLogsTab(),
          ],
        ),
      ),
    );
  }
}

class _DashboardTab extends ConsumerStatefulWidget {
  const _DashboardTab();

  @override
  ConsumerState<_DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends ConsumerState<_DashboardTab> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref.read(adminApiProvider).dashboard();
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    final d = _data!;
    final users = d['users'] as Map<String, dynamic>;
    final posts = d['posts'] as Map<String, dynamic>;
    final signups = d['signups'] as Map<String, dynamic>;
    final newPosts = d['new_posts'] as Map<String, dynamic>;
    final pendingReports = d['pending_reports'] as int;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('기준일: ${d['today']}', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _StatCard(
                key: const Key('admin-stat-pending-reports'),
                label: '미처리 신고',
                value: '$pendingReports건',
                highlight: pendingReports > 0,
              ),
              _StatCard(
                label: '전체 가입자',
                value: '${users['total']}명',
                sub: '정지 ${users['suspended']} · 탈퇴 ${users['withdrawn']}',
              ),
              _StatCard(
                label: '전체 판매글',
                value: '${posts['total']}개',
                sub: '판매중 ${posts['on_sale']} · 예약 ${posts['reserved']} · 완료 ${posts['sold']}',
              ),
              _StatCard(
                label: '신규 가입',
                value: '오늘 ${signups['today']}명',
                sub: '최근 7일 ${signups['last_7_days']}명',
              ),
              _StatCard(
                label: '신규 판매글',
                value: '오늘 ${newPosts['today']}개',
                sub: '최근 7일 ${newPosts['last_7_days']}개',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({super.key, required this.label, required this.value, this.sub, this.highlight = false});

  final String label;
  final String value;
  final String? sub;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 162,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlight ? cs.errorContainer : cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: highlight ? cs.error : cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: highlight ? cs.onErrorContainer : cs.outline)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: highlight ? cs.onErrorContainer : cs.onSurface,
            ),
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!, style: TextStyle(fontSize: 11, color: cs.outline)),
          ],
        ],
      ),
    );
  }
}

class _ReportsTab extends ConsumerStatefulWidget {
  const _ReportsTab();

  @override
  ConsumerState<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends ConsumerState<_ReportsTab> {
  String? _statusFilter = 'PENDING';
  List<Map<String, dynamic>> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await ref.read(adminApiProvider).listReports(status: _statusFilter);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openResolve(Map<String, dynamic> report) async {
    final resolved = await showDialog<bool>(
      context: context,
      builder: (_) => _ResolveReportDialog(api: ref.read(adminApiProvider), report: report),
    );
    if (resolved == true && mounted) {
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('신고를 처리했습니다.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: 'PENDING', label: Text('미처리')),
              ButtonSegment(value: 'RESOLVED', label: Text('처리됨')),
              ButtonSegment(value: null, label: Text('전체')),
            ],
            selected: {_statusFilter},
            onSelectionChanged: (next) {
              setState(() => _statusFilter = next.first);
              _load();
            },
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingView()
              : _error != null
                  ? ErrorView(message: _error!, onRetry: _load)
                  : _items.isEmpty
                      ? const Center(child: Text('해당하는 신고가 없습니다.'))
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: _items.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final r = _items[index];
                              final pending = r['status'] == 'PENDING';
                              final reportedUser = r['reported_user'] as Map<String, dynamic>?;
                              return Card(
                                key: Key('admin-report-${r['id']}'),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '#${r['id']} · ${r['target_type']} · ${r['reason']}',
                                              style: const TextStyle(fontWeight: FontWeight.w700),
                                            ),
                                          ),
                                          Text(
                                            pending ? '미처리' : '처리됨',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: pending
                                                  ? Theme.of(context).colorScheme.error
                                                  : Theme.of(context).colorScheme.outline,
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (reportedUser != null)
                                        Text('피신고자: ${reportedUser['nickname']} (#${reportedUser['id']})'),
                                      if (r['post_title_snapshot'] != null)
                                        Text('글: ${r['post_title_snapshot']}'),
                                      if (r['description'] != null) ...[
                                        const SizedBox(height: 4),
                                        Text('${r['description']}'),
                                      ],
                                      if (pending) ...[
                                        const SizedBox(height: 8),
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: FilledButton(
                                            key: Key('resolve-report-${r['id']}'),
                                            onPressed: () => _openResolve(r),
                                            child: const Text('처리하기'),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }
}

class _ResolveReportDialog extends StatefulWidget {
  const _ResolveReportDialog({required this.api, required this.report});
  final AdminApi api;
  final Map<String, dynamic> report;

  @override
  State<_ResolveReportDialog> createState() => _ResolveReportDialogState();
}

class _ResolveReportDialogState extends State<_ResolveReportDialog> {
  String _action = 'DISMISS';
  final _days = TextEditingController(text: '7');
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _days.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    int? days;
    if (_action == 'SUSPEND') {
      days = int.tryParse(_days.text.trim());
      if (days == null || days < 1 || days > 365) {
        setState(() => _error = '정지 일수는 1~365 사이의 숫자로 입력해 주세요.');
        return;
      }
    }
    if (_action != 'DISMISS' && _note.text.trim().isEmpty) {
      setState(() => _error = '기각 외 조치는 처리 사유를 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.resolveReport(
        widget.report['id'] as int,
        action: _action,
        suspendDays: days,
        note: _note.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetType = widget.report['target_type'] as String;
    final options = <(String, String)>[
      ('DISMISS', '기각'),
      if (targetType == 'POST' && widget.report['post_exists'] == true) ('DELETE_POST', '글 삭제'),
      if (targetType == 'REVIEW') ('HIDE_REVIEW', '후기 숨김'),
      ('SUSPEND', '기간 정지'),
    ];
    return AlertDialog(
      title: Text('신고 #${widget.report['id']} 처리'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _action,
              decoration: const InputDecoration(labelText: '조치 선택'),
              items: [for (final (v, label) in options) DropdownMenuItem(value: v, child: Text(label))],
              onChanged: _busy ? null : (v) => setState(() => _action = v ?? 'DISMISS'),
            ),
            if (_action == 'SUSPEND') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _days,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '정지 일수 (1~365)'),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              key: const Key('resolve-note-input'),
              controller: _note,
              enabled: !_busy,
              maxLines: 2,
              decoration: InputDecoration(labelText: _action == 'DISMISS' ? '사유 (선택)' : '사유 (필수)'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('취소')),
        FilledButton(
          key: const Key('resolve-submit-btn'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '처리 중…' : '확인'),
        ),
      ],
    );
  }
}

class _UsersTab extends ConsumerStatefulWidget {
  const _UsersTab();

  @override
  ConsumerState<_UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends ConsumerState<_UsersTab> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await ref.read(adminApiProvider).listUsers(q: _search.text);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _promptReasonAndRun({
    required String title,
    bool askDays = false,
    required Future<void> Function(String reason, int days) onConfirm,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _AdminReasonDialog(title: title, askDays: askDays, onConfirm: onConfirm),
    );
    if (ok == true && mounted) {
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('조치가 완료되었습니다.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(adminApiProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  decoration: const InputDecoration(hintText: '닉네임·이메일·번호 검색', isDense: true),
                  onSubmitted: (_) => _load(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _load, child: const Text('검색')),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingView()
              : _error != null
                  ? ErrorView(message: _error!, onRetry: _load)
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final u = _items[index];
                          final id = u['id'] as int;
                          final isAdmin = u['role'] == 'ADMIN';
                          final suspended = u['suspended_until'] != null;
                          final withdrawn = u['withdrawn'] == true;
                          return ListTile(
                            title: Text('${u['nickname']} (#$id)${isAdmin ? ' [관리자]' : ''}'),
                            subtitle: Text(
                              '${u['email'] ?? '탈퇴 계정'} · 글 ${u['post_count']}개'
                              '${suspended ? ' · 정지 중' : ''}',
                            ),
                            trailing: isAdmin || withdrawn
                                ? null
                                : PopupMenuButton<String>(
                                    onSelected: (act) {
                                      if (act == 'suspend') {
                                        _promptReasonAndRun(
                                          title: '${u['nickname']} 정지',
                                          askDays: true,
                                          onConfirm: (reason, days) =>
                                              api.suspendUser(id, days: days, reason: reason),
                                        );
                                      } else if (act == 'unsuspend') {
                                        _promptReasonAndRun(
                                          title: '${u['nickname']} 정지 해제',
                                          onConfirm: (reason, _) => api.unsuspendUser(id, reason: reason),
                                        );
                                      } else if (act == 'withdraw') {
                                        _promptReasonAndRun(
                                          title: '${u['nickname']} 강제 탈퇴',
                                          onConfirm: (reason, _) => api.withdrawUser(id, reason: reason),
                                        );
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      if (!suspended) const PopupMenuItem(value: 'suspend', child: Text('기간 정지')),
                                      if (suspended) const PopupMenuItem(value: 'unsuspend', child: Text('정지 해제')),
                                      const PopupMenuItem(value: 'withdraw', child: Text('강제 탈퇴')),
                                    ],
                                  ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

class _ContentTab extends ConsumerStatefulWidget {
  const _ContentTab();

  @override
  ConsumerState<_ContentTab> createState() => _ContentTabState();
}

class _ContentTabState extends ConsumerState<_ContentTab> {
  int _mode = 0; // 0: 판매글, 1: 숨긴 후기
  List<Map<String, dynamic>> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(adminApiProvider);
      final items = _mode == 0 ? await api.listPosts() : await api.listReviews(hidden: true);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(adminApiProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('판매글')),
              ButtonSegment(value: 1, label: Text('숨긴 후기')),
            ],
            selected: {_mode},
            onSelectionChanged: (next) {
              setState(() => _mode = next.first);
              _load();
            },
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingView()
              : _error != null
                  ? ErrorView(message: _error!, onRetry: _load)
                  : _items.isEmpty
                      ? const Center(child: Text('항목이 없습니다.'))
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              if (_mode == 0) {
                                final id = item['id'] as int;
                                return ListTile(
                                  title: Text('${item['title']}'),
                                  subtitle: Text('${formatPrice(item['price'] as int)} · ${item['status']}'),
                                  trailing: TextButton(
                                    onPressed: () async {
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (_) => _AdminReasonDialog(
                                          title: '글 #$id 삭제',
                                          onConfirm: (reason, _) => api.deletePost(id, reason: reason),
                                        ),
                                      );
                                      if (ok == true) _load();
                                    },
                                    child: Text('삭제', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                                  ),
                                );
                              }
                              final id = item['id'] as int;
                              return ListTile(
                                title: Text('후기 #$id · ${item['rating']}'),
                                subtitle: Text('${item['content'] ?? '(내용 없음)'}'),
                                trailing: OutlinedButton(
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (_) => _AdminReasonDialog(
                                        title: '후기 #$id 숨김 해제',
                                        onConfirm: (reason, _) => api.unhideReview(id, reason: reason),
                                      ),
                                    );
                                    if (ok == true) _load();
                                  },
                                  child: const Text('숨김 해제'),
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }
}

class _SchoolsAndLogsTab extends ConsumerStatefulWidget {
  const _SchoolsAndLogsTab();

  @override
  ConsumerState<_SchoolsAndLogsTab> createState() => _SchoolsAndLogsTabState();
}

class _SchoolsAndLogsTabState extends ConsumerState<_SchoolsAndLogsTab> {
  int _section = 0; // 0: 학교, 1: 재가입 차단, 2: 관리 기록
  final _schoolSearch = TextEditingController();
  final _schoolName = TextEditingController();
  final _unbanEmail = TextEditingController();
  final _unbanReason = TextEditingController();
  List<Map<String, dynamic>> _schools = const [];
  List<Map<String, dynamic>> _bans = const [];
  List<Map<String, dynamic>> _actions = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _schoolSearch.dispose();
    _schoolName.dispose();
    _unbanEmail.dispose();
    _unbanReason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(adminApiProvider);
      final res = await Future.wait([api.listSchools(), api.listEmailBans(), api.listActions()]);
      if (!mounted) return;
      setState(() {
        _schools = res[0];
        _bans = res[1];
        _actions = res[2];
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submitUnban() async {
    if (_unbanEmail.text.trim().isEmpty || _unbanReason.text.trim().isEmpty) return;
    try {
      await ref.read(adminApiProvider).unbanEmail(email: _unbanEmail.text, reason: _unbanReason.text);
      _unbanEmail.clear();
      _unbanReason.clear();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('재가입 차단을 해제했습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  Future<void> _addSchool() async {
    final name = _schoolName.text.trim();
    if (name.isEmpty) return;
    try {
      await ref.read(adminApiProvider).createSchool(name: name);
      _schoolName.clear();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    final api = ref.read(adminApiProvider);
    final query = _schoolSearch.text.trim().toLowerCase();
    final filteredSchools = query.isEmpty
        ? _schools
        : _schools.where((s) => '${s['name']}'.toLowerCase().contains(query)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              segments: [
                ButtonSegment(value: 0, label: Text('학교 (${_schools.length})')),
                ButtonSegment(value: 1, label: Text('차단 (${_bans.length})')),
                ButtonSegment(value: 2, label: Text('기록 (${_actions.length})')),
              ],
              selected: {_section},
              onSelectionChanged: (next) => setState(() => _section = next.first),
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: switch (_section) {
              0 => Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Column(
                        children: [
                          TextField(
                            controller: _schoolSearch,
                            decoration: InputDecoration(
                              hintText: '학교 이름 검색 (${filteredSchools.length}개)',
                              prefixIcon: const Icon(Icons.search, size: 18),
                              isDense: true,
                              suffixIcon: _schoolSearch.text.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () => setState(() => _schoolSearch.clear()),
                                    ),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _schoolName,
                                  decoration: const InputDecoration(hintText: '새 학교 이름 추가', isDense: true),
                                  onSubmitted: (_) => _addSchool(),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(onPressed: _addSchool, child: const Text('추가')),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: filteredSchools.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final s = filteredSchools[index];
                          return SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text('${s['name']}'),
                            value: s['is_active'] == true,
                            onChanged: (next) async {
                              await api.updateSchool(s['id'] as int, isActive: next);
                              _load();
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              1 => ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text('재가입 차단 해제', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _unbanEmail,
                      decoration: const InputDecoration(hintText: '해제할 이메일', isDense: true),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _unbanReason,
                            decoration: const InputDecoration(hintText: '해제 사유 (필수)', isDense: true),
                            onSubmitted: (_) => _submitUnban(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(onPressed: _submitUnban, child: const Text('차단 해제')),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_bans.isEmpty)
                      const Center(child: Text('재가입 차단 이력이 없습니다.'))
                    else
                      for (final b in _bans)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text('${b['reason'] ?? '(사유 없음)'}'),
                          subtitle: Text('${b['created_at']}'),
                        ),
                  ],
                ),
              _ => _actions.isEmpty
                  ? const Center(child: Text('최근 관리 기록이 없습니다.'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _actions.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final a = _actions[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text('${a['action']} (${a['target_type']} #${a['target_id']})'),
                          subtitle: Text('${a['reason'] ?? '(사유 없음)'}'),
                        );
                      },
                    ),
            },
          ),
        ),
      ],
    );
  }
}

/// 사유(및 선택적 정지 일수) 입력 공용 관리자 대화상자
class _AdminReasonDialog extends StatefulWidget {
  const _AdminReasonDialog({required this.title, this.askDays = false, required this.onConfirm});
  final String title;
  final bool askDays;
  final Future<void> Function(String reason, int days) onConfirm;

  @override
  State<_AdminReasonDialog> createState() => _AdminReasonDialogState();
}

class _AdminReasonDialogState extends State<_AdminReasonDialog> {
  final _reason = TextEditingController();
  final _days = TextEditingController(text: '7');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    _days.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reason.text.trim().isEmpty) {
      setState(() => _error = '사유를 입력해 주세요.');
      return;
    }
    var days = 7;
    if (widget.askDays) {
      final parsed = int.tryParse(_days.text.trim());
      if (parsed == null || parsed < 1 || parsed > 365) {
        setState(() => _error = '정지 일수는 1~365 사이의 숫자로 입력해 주세요.');
        return;
      }
      days = parsed;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirm(_reason.text, days);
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
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.askDays) ...[
            TextField(
              controller: _days,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '정지 일수 (1~365)'),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _reason,
            enabled: !_busy,
            maxLines: 2,
            decoration: const InputDecoration(labelText: '사유 (필수)'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('취소')),
        FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? '처리 중…' : '확인')),
      ],
    );
  }
}
