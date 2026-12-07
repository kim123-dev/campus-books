import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

const brandColor = Color(0xFF5B3FD6);
const brandColorDark = Color(0xFF8B74F7);

/// 웹(static/css/style.css)의 색상 토큰과 1:1로 맞춘 팔레트.
class AppColors {
  // 라이트 모드
  static const bgLight = Color(0xFFF7F8FA);
  static const surfaceLight = Color(0xFFFFFFFF);
  static const fillLight = Color(0xFFF1F3F5);
  static const lineLight = Color(0xFFE3E6EA);
  static const textLight = Color(0xFF191C21);
  static const mutedLight = Color(0xFF5C6370);
  static const onSaleLight = Color(0xFF0F6E4F);
  static const onSaleBgLight = Color(0xFFE3F5EE);
  static const reservedLight = Color(0xFF9A4A00);
  static const reservedBgLight = Color(0xFFFDF0DC);
  static const soldLight = Color(0xFF4E5563);
  static const soldBgLight = Color(0xFFECEEF1);

  // 다크 모드
  static const bgDark = Color(0xFF111318);
  static const surfaceDark = Color(0xFF191D24);
  static const fillDark = Color(0xFF232833);
  static const lineDark = Color(0xFF2E3543);
  static const textDark = Color(0xFFEEF1F6);
  static const mutedDark = Color(0xFF98A2B3);
  static const onSaleDark = Color(0xFF34D399);
  static const onSaleBgDark = Color(0x2934D399);
  static const reservedDark = Color(0xFFFBBF24);
  static const reservedBgDark = Color(0x29FBBF24);
  static const soldDark = Color(0xFF98A2B3);
  static const soldBgDark = Color(0xFF272D38);
}

/// 누르는 곳은 최소 48dp (웹의 44px 기준을 안드로이드 권장값으로).
const minTouch = Size(64, 48);

ThemeData buildTheme({Brightness brightness = Brightness.light}) {
  final isDark = brightness == Brightness.dark;
  final primary = isDark ? brandColorDark : brandColor;
  final bg = isDark ? AppColors.bgDark : AppColors.bgLight;
  final surface = isDark ? AppColors.surfaceDark : AppColors.surfaceLight;
  final fill = isDark ? AppColors.fillDark : AppColors.fillLight;
  final line = isDark ? AppColors.lineDark : AppColors.lineLight;
  final text = isDark ? AppColors.textDark : AppColors.textLight;
  final muted = isDark ? AppColors.mutedDark : AppColors.mutedLight;

  final base = ColorScheme.fromSeed(seedColor: brandColor, brightness: brightness);
  final scheme = base.copyWith(
    primary: primary,
    onPrimary: Colors.white,
    surface: surface,
    onSurface: text,
    surfaceContainerLowest: bg,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: fill,
    surfaceContainerHighest: fill,
    outline: muted,
    outlineVariant: line,
  );

  return ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: bg,
    // iOS에서 왼쪽 끝 스와이프 뒤로가기 제스처가 모든 push 화면에서 동작하도록 명시한다.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: line)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          color: selected ? primary : muted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? primary : muted, size: 24);
      }),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: minTouch,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: minTouch,
        side: BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: minTouch)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: primary, width: 1.5),
      ),
    ),
  );
}

ThemeData buildDarkTheme() => buildTheme(brightness: Brightness.dark);
