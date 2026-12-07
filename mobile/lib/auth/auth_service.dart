import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../api/auth_interceptor.dart';
import '../api/token_storage.dart';
import 'pkce.dart';
import 'signup_rules.dart';

/// 로그인 상태. 라우터가 듣고 있다가 로그아웃·만료 때 로그인 화면으로 보낸다.
class Session extends ChangeNotifier {
  Session({required bool signedIn}) : _signedIn = signedIn; // ignore: prefer_initializing_formals

  bool _signedIn;
  bool _expired = false;

  bool get signedIn => _signedIn;

  /// 갱신이 거절되어 로그아웃된 경우. 로그인 화면에서 안내한다.
  bool get expired => _expired;

  void signIn() {
    _signedIn = true;
    _expired = false;
    notifyListeners();
  }

  void signOut({bool expired = false}) {
    if (!_signedIn && _expired == expired) return;
    _signedIn = false;
    _expired = expired;
    notifyListeners();
  }

  void expire() => signOut(expired: true);

  /// 만료 안내를 보고 로그인 없이 둘러보기로 한 경우
  void clearExpired() {
    if (!_expired) return;
    _expired = false;
    notifyListeners();
  }
}

class AuthService {
  AuthService({required this.dio, required this.storage, required this.session});

  final Dio dio;
  final TokenStorage storage;
  final Session session;

  // 내 사용자 번호. 상세에서 내 글인지 볼 때마다 /users/me를 부르지 않도록 한 번만 받아 둔다.
  int? _myId;

  static String get _deviceName => defaultTargetPlatform == TargetPlatform.iOS ? 'iOS' : 'Android';

  Future<void> login(String email, String password) async {
    final response = await dio.post<dynamic>(
      '/auth/token',
      data: {'username': email.trim(), 'password': password, 'device_name': _deviceName},
      options: Options(contentType: Headers.formUrlEncodedContentType, extra: {skipAuth: true}),
    );
    await storage.save(TokenPair.fromJson(response.data as Map<String, dynamic>));
    _myId = null;
    session.signIn();
  }

  /// 서버에서 활성화된 소셜 로그인 제공자 목록('kakao', 'google').
  Future<List<String>> oauthProviders() async {
    try {
      final response = await dio.get<dynamic>(
        '/auth/oauth/providers',
        options: Options(extra: {skipAuth: true}),
      );
      final list = (response.data as Map)['providers'] as List?;
      return list?.cast<String>() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// 시스템 브라우저(Custom Tabs)로 PKCE S256 소셜 로그인을 진행하고 1회용 코드를 토큰으로 교환한다.
  Future<void> loginWithOAuth(String provider) async {
    final pkce = PkcePair.generate();
    final challenge = Uri.encodeQueryComponent(pkce.challenge);
    final startUrl =
        '${dio.options.baseUrl}/auth/oauth/$provider/start?client=app&code_challenge=$challenge&code_challenge_method=S256';
    final callbackUrl = await FlutterWebAuth2.authenticate(
      url: startUrl,
      callbackUrlScheme: 'campusbooks',
    );
    await completeOAuthCallback(callbackUrl, codeVerifier: pkce.verifier);
  }

  /// campusbooks://oauth-callback?code=... (PKCE) 또는 구버전 프래그먼트를 처리해 로그인 완료한다.
  Future<void> completeOAuthCallback(String callbackUrl, {String? codeVerifier}) async {
    final uri = Uri.parse(callbackUrl);
    final queryParams = uri.queryParameters;
    final fragParams = uri.fragment.isNotEmpty ? Uri.splitQueryString(uri.fragment) : const <String, String>{};
    final error = queryParams['oauth_error'] ?? fragParams['oauth_error'];
    if (error != null && error.isNotEmpty) {
      if (error == 'banned') {
        throw const FormatException('이용이 제한된 이메일입니다.');
      }
      if (error == 'suspended') {
        throw const FormatException('이용 정지된 계정입니다.');
      }
      throw const FormatException('소셜 로그인에 실패했습니다. 다시 시도해 주세요.');
    }

    final code = queryParams['code'];
    if (code != null && code.isNotEmpty) {
      if (codeVerifier == null || codeVerifier.isEmpty) {
        throw const FormatException('PKCE 검증 정보가 없습니다.');
      }
      final response = await dio.post<dynamic>(
        '/auth/oauth/exchange',
        data: {'code': code, 'code_verifier': codeVerifier, 'device_name': _deviceName},
        options: Options(extra: {skipAuth: true}),
      );
      await storage.save(TokenPair.fromJson(response.data as Map<String, dynamic>));
      _myId = null;
      session.signIn();
      return;
    }

    final access = fragParams['access_token'];
    final refresh = fragParams['refresh_token'];
    if (access == null || access.isEmpty || refresh == null || refresh.isEmpty) {
      throw const FormatException('로그인 토큰을 받지 못했습니다.');
    }
    await storage.save(TokenPair(accessToken: access, refreshToken: refresh));
    _myId = null;
    session.signIn();
  }

  /// 가입한 뒤 바로 로그인한다. 가입은 됐는데 로그인이 실패하면(드묾) SignedUpButLoginFailed.
  Future<void> signup(SignupInput input) async {
    await dio.post<dynamic>('/auth/signup', data: input.toJson(), options: Options(extra: {skipAuth: true}));
    try {
      await login(input.email, input.password);
    } on DioException catch (e) {
      throw SignedUpButLoginFailed(e);
    }
  }

  /// 로그인한 사용자의 번호. 로그인하지 않았거나 확인하지 못하면 null(그래도 화면은 그대로 보여준다).
  Future<int?> myId() async {
    if (!session.signedIn || await storage.read() == null) return null;
    if (_myId != null) return _myId;
    try {
      final response = await dio.get<dynamic>('/users/me');
      return _myId = (response.data as Map)['id'] as int;
    } on DioException {
      return null;
    }
  }

  /// 가입 화면의 학교 목록(활성 학교만, 로그인 불필요)
  Future<List<School>> schools() async {
    final response = await dio.get<dynamic>('/schools', options: Options(extra: {skipAuth: true}));
    return [
      for (final item in (response.data as Map)['items'] as List)
        School(id: (item as Map)['id'] as int, name: item['name'] as String),
    ];
  }

  /// 가입 화면의 본인 확인 질문 목록
  Future<List<SecurityQuestion>> securityQuestions() async {
    final response = await dio.get<dynamic>('/auth/security-questions', options: Options(extra: {skipAuth: true}));
    return [
      for (final item in (response.data as Map)['items'] as List)
        SecurityQuestion(key: (item as Map)['key'] as String, text: item['text'] as String),
    ];
  }

  /// 저장된 토큰을 먼저 지운 뒤 서버에 알린다.
  /// 서버 호출이 실패해도(오프라인 등) 이 기기에서는 확실히 로그아웃된다.
  Future<void> logout() async {
    final tokens = await storage.read();
    await storage.clear();
    _myId = null;
    session.signOut();
    if (tokens == null) return;
    try {
      await dio.post<dynamic>(
        '/auth/logout',
        data: {'refresh_token': tokens.refreshToken},
        options: Options(extra: {skipAuth: true}),
      );
    } on DioException {
      // 서버의 refresh 토큰은 30일 뒤 만료된다. 여기서 더 할 일은 없다.
    }
  }
}

class School {
  const School({required this.id, required this.name});
  final int id;
  final String name;
}

class SecurityQuestion {
  const SecurityQuestion({required this.key, required this.text});
  final String key;
  final String text;
}

/// 가입은 성공했지만 이어서 한 로그인이 실패함. 가입 화면을 다시 보여주지 않고 로그인 화면으로 보낸다.
class SignedUpButLoginFailed implements Exception {
  const SignedUpButLoginFailed(this.cause);
  final DioException cause;
}
