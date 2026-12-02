import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_error.dart';
import '../api/auth_interceptor.dart';
import '../providers.dart';

/// 비밀번호 재설정 화면.
/// 서버가 이메일 인증 코드를 지원하면(Brevo 설정) 6자리 코드 방식을 기본으로,
/// 본인 확인 질문 방식도 함께 선택할 수 있게 한다.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  ConsumerState<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

enum _ResetMethod { emailCode, question }

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _email = TextEditingController();
  final _codeOrAnswer = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _emailCodeEnabled = true;
  _ResetMethod _method = _ResetMethod.emailCode;

  // 단계: 0 = 이메일 입력, 1 = 코드/질문 답 확인, 2 = 새 비밀번호 설정
  int _step = 0;
  String? _questionText;
  String? _resetToken;
  String? _notice;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadMethods();
  }

  @override
  void dispose() {
    _email.dispose();
    _codeOrAnswer.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _loadMethods() async {
    try {
      final res = await ref.read(dioProvider).get<dynamic>(
            '/auth/password-reset/methods',
            options: Options(extra: {skipAuth: true}),
          );
      final data = res.data as Map<String, dynamic>;
      final enabled = data['email_code'] == true;
      if (!mounted) return;
      setState(() {
        _emailCodeEnabled = enabled;
        if (!enabled) _method = _ResetMethod.question;
      });
    } catch (_) {
      // 조회 실패 시 기본값 유지
    }
  }

  void _switchMethod(_ResetMethod next) {
    if (_method == next || _busy) return;
    setState(() {
      _method = next;
      _step = 0;
      _questionText = null;
      _resetToken = null;
      _notice = null;
      _error = null;
      _codeOrAnswer.clear();
    });
  }

  Future<void> _step1Submit() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = '올바른 이메일을 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final dio = ref.read(dioProvider);
    try {
      if (_method == _ResetMethod.emailCode) {
        final res = await dio.post<dynamic>(
          '/auth/password-reset/email/send',
          data: {'email': email},
          options: Options(extra: {skipAuth: true}),
        );
        final msg = (res.data as Map<String, dynamic>)['message'] as String? ??
            '6자리 인증 코드를 보냈어요. 메일함을 확인해 주세요.';
        if (!mounted) return;
        setState(() {
          _step = 1;
          _notice = msg;
        });
      } else {
        final res = await dio.post<dynamic>(
          '/auth/password-reset/question',
          data: {'email': email},
          options: Options(extra: {skipAuth: true}),
        );
        final question = (res.data as Map<String, dynamic>)['question'] as String;
        if (!mounted) return;
        setState(() {
          _step = 1;
          _questionText = question;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _step2Verify() async {
    final email = _email.text.trim();
    final input = _codeOrAnswer.text.trim();
    if (input.isEmpty) {
      setState(() => _error = _method == _ResetMethod.emailCode
          ? '6자리 인증 코드를 입력해 주세요.'
          : '본인 확인 질문의 답을 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final dio = ref.read(dioProvider);
    try {
      final res = _method == _ResetMethod.emailCode
          ? await dio.post<dynamic>(
              '/auth/password-reset/email/verify',
              data: {'email': email, 'code': input},
              options: Options(extra: {skipAuth: true}),
            )
          : await dio.post<dynamic>(
              '/auth/password-reset/verify',
              data: {'email': email, 'answer': input},
              options: Options(extra: {skipAuth: true}),
            );
      final token = (res.data as Map<String, dynamic>)['reset_token'] as String;
      if (!mounted) return;
      setState(() {
        _resetToken = token;
        _step = 2;
        _notice = '인증이 완료되었습니다. 새 비밀번호를 설정해 주세요.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _step3Reset() async {
    final pw = _newPassword.text;
    final confirm = _confirmPassword.text;
    if (pw.length < 8) {
      setState(() => _error = '새 비밀번호는 8자 이상이어야 합니다.');
      return;
    }
    if (pw != confirm) {
      setState(() => _error = '새 비밀번호가 서로 일치하지 않습니다.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(dioProvider).post<dynamic>(
        '/auth/password-reset',
        data: {'reset_token': _resetToken, 'new_password': pw},
        options: Options(extra: {skipAuth: true}),
      );
      if (!mounted) return;
      context.go('/login', extra: '비밀번호를 재설정했습니다. 새 비밀번호로 로그인해 주세요.');
    } catch (e) {
      if (mounted) setState(() => _error = ApiError.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('비밀번호 재설정')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (_emailCodeEnabled && _step < 2) ...[
              SegmentedButton<_ResetMethod>(
                key: const Key('reset-method-selector'),
                segments: const [
                  ButtonSegment(value: _ResetMethod.emailCode, label: Text('이메일 코드')),
                  ButtonSegment(value: _ResetMethod.question, label: Text('본인 확인 질문')),
                ],
                selected: {_method},
                onSelectionChanged: (next) => _switchMethod(next.first),
              ),
              const SizedBox(height: 16),
            ],
            if (_notice != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _notice!,
                  style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
                ),
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              key: const Key('reset-email'),
              controller: _email,
              enabled: _step == 0 && !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: '가입한 이메일'),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (_step == 0) _step1Submit();
              },
            ),
            if (_step == 0) ...[
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('reset-step1-btn'),
                onPressed: _busy ? null : _step1Submit,
                child: Text(
                  _busy
                      ? '처리 중…'
                      : (_method == _ResetMethod.emailCode ? '인증 코드 받기' : '질문 불러오기'),
                ),
              ),
            ],
            if (_step == 1) ...[
              const SizedBox(height: 14),
              if (_method == _ResetMethod.question && _questionText != null) ...[
                Text('질문: $_questionText', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
              ],
              TextField(
                key: const Key('reset-verify-input'),
                controller: _codeOrAnswer,
                enabled: !_busy,
                keyboardType:
                    _method == _ResetMethod.emailCode ? TextInputType.number : TextInputType.text,
                decoration: InputDecoration(
                  labelText: _method == _ResetMethod.emailCode ? '6자리 인증 코드' : '질문 답',
                ),
                onSubmitted: (_) => _step2Verify(),
              ),
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('reset-step2-btn'),
                onPressed: _busy ? null : _step2Verify,
                child: Text(_busy ? '확인 중…' : '인증 확인'),
              ),
              if (_method == _ResetMethod.emailCode)
                TextButton(
                  onPressed: _busy ? null : _step1Submit,
                  child: const Text('인증 코드 다시 받기'),
                ),
            ],
            if (_step == 2) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('reset-new-password'),
                controller: _newPassword,
                enabled: !_busy,
                obscureText: true,
                decoration: const InputDecoration(labelText: '새 비밀번호 (8자 이상)'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('reset-confirm-password'),
                controller: _confirmPassword,
                enabled: !_busy,
                obscureText: true,
                decoration: const InputDecoration(labelText: '새 비밀번호 확인'),
                onSubmitted: (_) => _step3Reset(),
              ),
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('reset-step3-btn'),
                onPressed: _busy ? null : _step3Reset,
                child: Text(_busy ? '변경 중…' : '비밀번호 변경'),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('reset-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
