import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'api/token_storage.dart';
import 'auth/auth_service.dart';
import 'l10n.dart';
import 'local_prefs.dart';
import 'providers.dart';
import 'router.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 앨범은 안드로이드 사진 선택기로 고른다. 저장소 읽기 권한을 요구하지 않는다.
  final picker = ImagePickerPlatform.instance;
  if (picker is ImagePickerAndroid) picker.useAndroidPhotoPicker = true;
  // 저장된 토큰·테마·언어를 첫 프레임 전에 읽어 깜빡임을 막는다.
  final storage = SecureTokenStorage();
  const prefs = FlutterSecureStorage();
  final localeController = LocaleController(SecureKeyValueStore(prefs));
  final results = await Future.wait<Object?>([
    storage.read(),
    loadSavedThemeMode(prefs),
    localeController.load(),
  ]);
  final session = Session(signedIn: results[0] != null);
  final themeController = ThemeModeController(
    initial: results[1] as ThemeMode,
    onPersist: (value) => prefs.write(key: ThemeModeController.storageKey, value: value),
  );
  runApp(ProviderScope(
    overrides: [
      tokenStorageProvider.overrideWithValue(storage),
      sessionProvider.overrideWithValue(session),
      themeModeProvider.overrideWithValue(themeController),
      localeProvider.overrideWithValue(localeController),
    ],
    child: CampusBooksApp(router: buildRouter(session)),
  ));
}

class CampusBooksApp extends ConsumerWidget {
  const CampusBooksApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeController = ref.watch(themeModeProvider);
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeController,
      builder: (context, mode, _) => MaterialApp.router(
        title: '캠퍼스북스',
        theme: buildTheme(),
        darkTheme: buildDarkTheme(),
        themeMode: mode,
        routerConfig: router,
        debugShowCheckedModeBanner: false,
      ),
    );
  }
}
