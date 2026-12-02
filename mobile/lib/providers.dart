import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';

import 'admin/admin_api.dart';
import 'api/api_client.dart';
import 'api/token_storage.dart';
import 'auth/auth_service.dart';
import 'chat/chat_api.dart';
import 'chat/realtime_client.dart';
import 'config.dart';
import 'l10n.dart';
import 'local_prefs.dart';
import 'photos/photo_service.dart';
import 'posts/post_api.dart';
import 'posts/post_events.dart';

/// main()에서 저장된 토큰을 읽은 뒤 덮어쓴다. (첫 화면을 로그인/홈 중 무엇으로 할지 정하려고)
final tokenStorageProvider = Provider<TokenStorage>((ref) => throw UnimplementedError());
final sessionProvider = Provider<Session>((ref) => throw UnimplementedError());

final offlineProvider = Provider<ValueNotifier<bool>>((ref) {
  final notifier = ValueNotifier<bool>(false);
  ref.onDispose(notifier.dispose);
  return notifier;
});

final dioProvider = Provider<Dio>((ref) {
  final session = ref.watch(sessionProvider);
  final offline = ref.watch(offlineProvider);
  return createApiDio(
    baseUrl: apiBase,
    storage: ref.watch(tokenStorageProvider),
    onSessionExpired: session.expire,
    onOfflineChanged: (isOffline) {
      if (offline.value != isOffline) offline.value = isOffline;
    },
  );
});

final authServiceProvider = Provider<AuthService>((ref) => AuthService(
      dio: ref.watch(dioProvider),
      storage: ref.watch(tokenStorageProvider),
      session: ref.watch(sessionProvider),
    ));

final postApiProvider = Provider<PostApi>((ref) => PostApi(ref.watch(dioProvider)));

final localPrefsProvider = Provider<LocalPrefs>((ref) {
  final prefs = LocalPrefs(SecureKeyValueStore());
  ref.onDispose(prefs.dispose);
  return prefs;
});

final localeProvider = Provider<LocaleController>((ref) {
  final controller = LocaleController(SecureKeyValueStore())..load();
  ref.onDispose(controller.dispose);
  return controller;
});

final chatApiProvider = Provider<ChatApi>((ref) => ChatApi(ref.watch(dioProvider)));

final adminApiProvider = Provider<AdminApi>((ref) => AdminApi(ref.watch(dioProvider)));

final realtimeClientProvider = Provider<RealtimeClient>((ref) {
  final client = RealtimeClient(
    dio: ref.watch(dioProvider),
    session: ref.watch(sessionProvider),
  );
  ref.onDispose(client.dispose);
  return client;
});

/// 하단 쪽지 탭에 보여줄 안 읽은 쪽지 수. 로그아웃되면 0으로 비운다.
class UnreadCountController extends ValueNotifier<int> {
  UnreadCountController({required this.api, required this.session}) : super(0) {
    session.addListener(_onSessionChanged);
  }

  final ChatApi api;
  final Session session;
  bool _disposed = false;

  void _onSessionChanged() {
    if (!session.signedIn) {
      if (!_disposed) value = 0;
    } else {
      refresh();
    }
  }

  Future<void> refresh() async {
    if (!session.signedIn || _disposed) return;
    try {
      final count = await api.unreadCount();
      if (!_disposed && session.signedIn) value = count;
    } catch (_) {
      // 배지 조회 실패가 다른 화면 동작을 막지 않게 조용히 넘긴다.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_onSessionChanged);
    super.dispose();
  }
}

final unreadCountProvider = Provider<UnreadCountController>((ref) {
  final controller = UnreadCountController(
    api: ref.watch(chatApiProvider),
    session: ref.watch(sessionProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// 홈 상단 종(알림) 아이콘에 보여줄 안 읽은 알림 수.
class AlertUnreadController extends ValueNotifier<int> {
  AlertUnreadController({required this.dio, required this.session}) : super(0) {
    session.addListener(_onSessionChanged);
  }

  final Dio dio;
  final Session session;
  bool _disposed = false;

  void _onSessionChanged() {
    if (!session.signedIn) {
      if (!_disposed) value = 0;
    } else {
      refresh();
    }
  }

  Future<void> refresh() async {
    if (!session.signedIn || _disposed) return;
    try {
      final res = await dio.get<dynamic>('/notifications/unread-count');
      final count = ((res.data as Map)['unread_count'] as int?) ?? 0;
      if (!_disposed && session.signedIn) value = count;
    } catch (_) {
      // 배지 조회 실패는 조용히 무시한다.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_onSessionChanged);
    super.dispose();
  }
}

final alertUnreadCountProvider = Provider<AlertUnreadController>((ref) {
  final controller = AlertUnreadController(
    dio: ref.watch(dioProvider),
    session: ref.watch(sessionProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

final photoServiceProvider = Provider<PhotoService>((ref) => ApiPhotoService(ref.watch(dioProvider)));
final imagePickerProvider = Provider<ImagePicker>((ref) => ImagePicker());

/// 글을 등록·수정·상태 변경·삭제하면 알린다. 홈 목록·상세·내 글 목록이 듣고 있다가 바로 반영한다.
final postEventsProvider = Provider<PostEvents>((ref) {
  final events = PostEvents();
  ref.onDispose(events.dispose);
  return events;
});

/// 앱 화면 테마(시스템·라이트·다크). 선택값을 기기에 저장해 다음 실행에도 유지한다.
class ThemeModeController extends ValueNotifier<ThemeMode> {
  ThemeModeController({ThemeMode initial = ThemeMode.system, this.onPersist}) : super(initial);

  static const storageKey = 'campus_books.theme_mode';
  final Future<void> Function(String value)? onPersist;

  static ThemeMode parse(String? raw) => switch (raw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  static String serialize(ThemeMode mode) => switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };

  Future<void> setMode(ThemeMode mode) async {
    if (value == mode) return;
    value = mode;
    try {
      await onPersist?.call(serialize(mode));
    } catch (_) {
      // 저장이 실패해도 현재 세션의 테마 전환은 유지한다.
    }
  }

  /// 홈 상단 아이콘용 라이트 ↔ 다크 빠른 전환.
  Future<void> toggle(Brightness currentBrightness) {
    return setMode(currentBrightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark);
  }
}

Future<ThemeMode> loadSavedThemeMode([FlutterSecureStorage? storage]) async {
  try {
    final s = storage ?? const FlutterSecureStorage();
    return ThemeModeController.parse(await s.read(key: ThemeModeController.storageKey));
  } catch (_) {
    return ThemeMode.system;
  }
}

final themeModeProvider = Provider<ThemeModeController>((ref) {
  final controller = ThemeModeController();
  ref.onDispose(controller.dispose);
  return controller;
});
