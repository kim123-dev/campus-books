import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_error.dart';
import '../l10n.dart';
import '../providers.dart';

/// 로그인(이메일·비밀번호). 성공하면 session이 바뀌고 라우터가 홈으로 보낸다.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.notice});

  /// 다른 화면에서 넘어올 때 위에 보여줄 안내 (예: 가입은 됐지만 자동 로그인 실패)
  final String? notice;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  List<String> _oauthProviders = const [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadOAuthProviders();
  }

  Future<void> _loadOAuthProviders() async {
    final providers = await ref.read(authServiceProvider).oauthProviders();
    if (mounted && providers.isNotEmpty) {
      setState(() => _oauthProviders = providers);
    }
  }

  Future<void> _submitOAuth(String provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authServiceProvider).loginWithOAuth(provider);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      // 사용자가 브라우저 창을 닫아 취소한 경우 포함
      if (mounted) setState(() => _error = '소셜 로그인이 취소되었거나 실패했습니다.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = '이메일과 비밀번호를 입력해 주세요.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authServiceProvider).login(_email.text, _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = loginErrorMessage(ApiError.from(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final expired = ref.watch(sessionProvider).expired;
    final notice = widget.notice ?? (expired ? '로그인이 만료되었습니다. 다시 로그인해 주세요.' : null);
    return ValueListenableBuilder<AppLang>(
      valueListenable: ref.watch(localeProvider),
      builder: (context, lang, _) => Scaffold(
        appBar: AppBar(
          leading: BackButton(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                ref.read(sessionProvider).clearExpired();
                context.go('/home');
              }
            },
          ),
          title: Text(tr(lang, 'login.title')),
        ),
        // 키보드가 올라오면 화면이 줄고(기본값), 포커스된 칸이 보이도록 ListView가 스크롤된다.
        body: SafeArea(
          child: AutofillGroup(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.all(16),
              children: [
                if (notice != null) ...[
                  Text(notice),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(labelText: tr(lang, 'login.email')),
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(labelText: tr(lang, 'login.password')),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const Key('login-error'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? '로그인 중…' : tr(lang, 'login.submit')),
                ),
                if (_oauthProviders.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          tr(lang, 'login.or'),
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
                        ),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_oauthProviders.contains('kakao')) ...[
                    FilledButton.icon(
                      key: const Key('oauth-kakao'),
                      onPressed: _busy ? null : () => _submitOAuth('kakao'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFFEE500),
                        foregroundColor: const Color(0xFF191919),
                      ),
                      icon: const Icon(Icons.chat_bubble, size: 18),
                      label: Text(tr(lang, 'login.kakao')),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_oauthProviders.contains('google'))
                    OutlinedButton.icon(
                      key: const Key('oauth-google'),
                      onPressed: _busy ? null : () => _submitOAuth('google'),
                      icon: const Icon(Icons.g_mobiledata, size: 24),
                      label: Text(tr(lang, 'login.google')),
                    ),
                ],
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('forgot-password-btn'),
                  onPressed: _busy ? null : () => context.push('/reset-password'),
                  child: Text(tr(lang, 'login.forgot')),
                ),
                TextButton(
                  onPressed: _busy ? null : () => context.push('/signup'),
                  child: Text(tr(lang, 'login.signup')),
                ),
                // 웹처럼 글 목록과 상세는 로그인 없이 볼 수 있다.
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          ref.read(sessionProvider).clearExpired();
                          context.go('/home');
                        },
                  child: Text(tr(lang, 'login.browse')),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => launchUrl(
                        Uri.parse('${ref.read(dioProvider).options.baseUrl}/static/privacy.html'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: Text('개인정보처리방침', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline)),
                    ),
                    Text('·', style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                    TextButton(
                      onPressed: () => launchUrl(
                        Uri.parse('${ref.read(dioProvider).options.baseUrl}/static/terms.html'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: Text('이용약관', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
