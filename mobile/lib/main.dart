import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  // 토큰만 암호화 저장소(Keystore/Keychain)에서 읽고, 테마·언어·최근 기록은 SharedPreferences로 빠르게 읽는다.
  final storage = SecureTokenStorage();
  final sharedPrefs = await SharedPreferences.getInstance();
  final kvStore = SharedPrefsKeyValueStore(sharedPrefs);
  final localeController = LocaleController(kvStore);
  final localPrefs = LocalPrefs(kvStore);
  final results = await Future.wait<Object?>([
    storage.read(),
    kvStore.read(ThemeModeController.storageKey),
    localeController.load(),
  ]);
  final session = Session(signedIn: results[0] != null);
  final themeController = ThemeModeController(
    initial: ThemeModeController.parse(results[1] as String?),
    onPersist: (value) => kvStore.write(ThemeModeController.storageKey, value),
  );
  runApp(ProviderScope(
    overrides: [
      tokenStorageProvider.overrideWithValue(storage),
      sessionProvider.overrideWithValue(session),
      themeModeProvider.overrideWithValue(themeController),
      localeProvider.overrideWithValue(localeController),
      localPrefsProvider.overrideWithValue(localPrefs),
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
