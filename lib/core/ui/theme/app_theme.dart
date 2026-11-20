import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// Design tokens that Material's ColorScheme has no slot for
/// (chat bubbles, wallpaper, brand gradient). Read with `context.palette`.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brandGradient,
    required this.outgoingBubble,
    required this.onOutgoing,
    required this.incomingBubble,
    required this.onIncoming,
    required this.chatBackground,
    required this.chatPattern,
    required this.subtle,
    required this.online,
    required this.danger,
  });

  final Gradient brandGradient;
  final Gradient outgoingBubble;
  final Color onOutgoing;
  final Color incomingBubble;
  final Color onIncoming;
  final Gradient chatBackground;
  final Color chatPattern;
  final Color subtle;
  final Color online;
  final Color danger;

  static const _violet = Color(0xFF7B61FF);
  static const _blue = Color(0xFF3D8BFF);
  static const _pink = Color(0xFFFF6FB5);

  static const light = AppPalette(
    brandGradient: LinearGradient(
      colors: [_violet, _blue],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    outgoingBubble: LinearGradient(
      colors: [Color(0xFF8A6CFF), Color(0xFF4F8DFF)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    onOutgoing: Colors.white,
    incomingBubble: Colors.white,
    onIncoming: Color(0xFF1B1D29),
    chatBackground: LinearGradient(
      colors: [Color(0xFFEDEBFF), Color(0xFFE6F1FF), Color(0xFFFDEBF5)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chatPattern: Color(0x147B61FF),
    subtle: Color(0xFF7A7F95),
    online: Color(0xFF22C55E),
    danger: Color(0xFFEF4444),
  );

  static const dark = AppPalette(
    brandGradient: LinearGradient(
      colors: [_violet, _blue],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    outgoingBubble: LinearGradient(
      colors: [Color(0xFF7056F0), Color(0xFF3A74E6)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    onOutgoing: Colors.white,
    incomingBubble: Color(0xFF222433),
    onIncoming: Color(0xFFEDEEF5),
    chatBackground: LinearGradient(
      colors: [Color(0xFF12121C), Color(0xFF0F1626), Color(0xFF1A1020)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chatPattern: Color(0x1A9C8CFF),
    subtle: Color(0xFF9097AE),
    online: Color(0xFF34D399),
    danger: Color(0xFFF87171),
  );

  static const accent = _pink;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) =>
      t < 0.5 ? this : (other as AppPalette? ?? this);
}

extension PaletteX on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;
}

abstract final class AppTheme {
  static const fontFamily = 'PlusJakartaSans';

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final isDark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF7B61FF),
      brightness: b,
    ).copyWith(
      surface: isDark ? const Color(0xFF14151E) : const Color(0xFFF7F7FB),
      surfaceContainerLowest: isDark ? const Color(0xFF101119) : Colors.white,
      surfaceContainerLow: isDark ? const Color(0xFF1A1B26) : Colors.white,
      surfaceContainer: isDark ? const Color(0xFF1E2030) : const Color(0xFFF0F0F7),
      surfaceContainerHighest:
          isDark ? const Color(0xFF2A2C3D) : const Color(0xFFE8E8F2),
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [isDark ? AppPalette.dark : AppPalette.light],
    );

    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        headlineLarge: base.textTheme.headlineLarge
            ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8),
        headlineMedium: base.textTheme.headlineMedium
            ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
        headlineSmall: base.textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
        titleLarge:
            base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        titleMedium:
            base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        labelLarge:
            base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: scheme.onSurface,
          letterSpacing: -0.3,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.4),
        thickness: 0.6,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
