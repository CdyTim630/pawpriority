import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// 色票沿用提案簡報的藍。紅色只留給傷病和急件，其他地方不要用。
abstract final class PawColors {
  static const ink = Color(0xFF1A1A1A);
  static const muted = Color(0xFF5B6775);
  static const primary = Color(0xFF0067BD); // 放在淺藍底上也有 4.5:1
  static const bright = Color(0xFF0795FF);
  static const sky = Color(0xFF73C3FF);
  static const tint = Color(0xFFEAF4FF);
  static const canvas = Color(0xFFF5F8FC);
  static const danger = Color(0xFFC62828);
  static const dangerTint = Color(0xFFFFE9E7);

  /// 不能碰面。紅色留給傷病和急件，所以用琥珀色。
  static const amber = Color(0xFFB86E00);

  static const peach = Color(0xFFFFDFC4);
  static const lilac = Color(0xFFE3DBFF);
  static const mint = Color(0xFFD9F2DE);
  static const lemon = Color(0xFFFFEFB8);
  static const blue = Color(0xFFCFE8FF);

  static const _tiles = [peach, lilac, mint, lemon, blue];
  static Color tileFor(int id) => _tiles[id % _tiles.length];
}

const pawRadius = BorderRadius.all(Radius.circular(24));

/// ios：志工端用。按下去變暗，沒有水波紋；次要按鈕是灰底，不是外框。
/// web：管理端和獸醫端用。照 macOS、iPad 的習慣：小圓角、灰底次要按鈕、沒有水波紋。
ThemeData pawTheme({bool ios = false, bool web = false}) {
  ios = ios || web;
  final base = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: PawColors.primary,
      primary: PawColors.primary,
      error: PawColors.danger,
      surface: Colors.white,
      secondaryContainer: PawColors.tint,
      onSecondaryContainer: PawColors.primary,
    ),
    splashFactory: ios ? NoSplash.splashFactory : null,
    highlightColor: ios ? const Color(0x14000000) : null,
    scaffoldBackgroundColor: PawColors.canvas,
    fontFamily: web ? 'Inter' : null, // 字型檔在 apps/staff_web/fonts
    fontFamilyFallback: const ['PingFang TC', 'Noto Sans TC'],
  );
  final themed = base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: PawColors.ink, displayColor: PawColors.ink),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: pawRadius),
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: PawColors.ink),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        side: const WidgetStatePropertyAll(BorderSide(color: Color(0xFFC9D6E3))),
        minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
      ),
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide(color: Color(0xFFC9D6E3)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: !ios
        ? null
        : OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(64, 56),
              side: BorderSide.none,
              backgroundColor: const Color(0xFFE4EAF1),
              foregroundColor: PawColors.primary,
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
              textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
  );
  return web ? _web(themed) : themed;
}

ThemeData _web(ThemeData t) {
  const small = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10)));
  const fill = Color(0xFFEDF0F4);
  const label = TextStyle(fontFamily: 'Inter', fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 0);
  const field = OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10)), borderSide: BorderSide.none);
  // 去掉 Material 的字距
  TextStyle? flat(TextStyle? s) => s?.copyWith(letterSpacing: 0);
  final x = t.textTheme;
  return t.copyWith(
    textTheme: x.copyWith(
      titleLarge: flat(x.titleLarge),
      titleMedium: flat(x.titleMedium),
      titleSmall: flat(x.titleSmall),
      bodyLarge: flat(x.bodyLarge),
      bodyMedium: flat(x.bodyMedium),
      bodySmall: flat(x.bodySmall),
      labelLarge: flat(x.labelLarge),
      labelMedium: flat(x.labelMedium),
      labelSmall: flat(x.labelSmall),
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {for (final p in TargetPlatform.values) p: const CupertinoPageTransitionsBuilder()},
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: small, textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        side: BorderSide.none,
        backgroundColor: fill,
        foregroundColor: PawColors.primary,
        shape: small,
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: small, textStyle: label),
    ),
    chipTheme: const ChipThemeData(
      showCheckmark: false,
      side: BorderSide.none,
      shape: small,
      backgroundColor: fill,
      selectedColor: PawColors.blue,
    ),
    dialogTheme: t.dialogTheme.copyWith(
      elevation: 12,
      shadowColor: const Color(0x66000000),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
      titleTextStyle: const TextStyle(fontFamily: 'Inter', fontSize: 20, fontWeight: FontWeight.w700, color: PawColors.ink),
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: fill,
      border: field,
      enabledBorder: field,
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: Color(0xF22C2C2E), borderRadius: BorderRadius.all(Radius.circular(7))),
    ),
  );
}

/// 三端共用的 MaterialApp。固定台灣繁體中文，避免網頁挑到簡體字形。
class PawApp extends StatelessWidget {
  const PawApp({super.key, required this.title, required this.home, this.navigatorKey, this.builder, this.ios = false, this.web = false});
  final String title;
  final Widget home;
  final bool ios;
  final bool web;
  final GlobalKey<NavigatorState>? navigatorKey;

  /// 包住所有頁面，包括對話框。急件按鈕和急件警示放在這一層。
  final Widget Function(BuildContext context, Widget child)? builder;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: title,
    navigatorKey: navigatorKey,
    builder: builder == null ? null : (context, child) => builder!(context, child!),
    theme: pawTheme(ios: ios, web: web),
    debugShowCheckedModeBanner: false,
    locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
    supportedLocales: const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: home,
  );
}
