import 'package:flutter/material.dart';

/// The shared "clean SaaS" look: neutral canvas, white bordered cards, one
/// teal accent. Both apps use `AppTheme.light` / `AppTheme.dark`.
abstract final class AppTheme {
  static const radius = 12.0;
  static const _teal = Color(0xFF0F766E);

  static ThemeData get light => _build(
    Brightness.light,
    primary: _teal,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFFCCFBF1),
    onPrimaryContainer: const Color(0xFF134E4A),
    canvas: const Color(0xFFF7F8FA),
    surface: Colors.white,
    surfaceAlt: const Color(0xFFF2F4F7),
    border: const Color(0xFFE4E7EC),
    text: const Color(0xFF101828),
    muted: const Color(0xFF667085),
    error: const Color(0xFFD92D20),
  );

  static ThemeData get dark => _build(
    Brightness.dark,
    primary: const Color(0xFF2DD4BF),
    onPrimary: const Color(0xFF042F2E),
    primaryContainer: const Color(0xFF134E4A),
    onPrimaryContainer: const Color(0xFFCCFBF1),
    canvas: const Color(0xFF0B0F14),
    surface: const Color(0xFF12171E),
    surfaceAlt: const Color(0xFF1A212B),
    border: const Color(0xFF252D38),
    text: const Color(0xFFE6E8EB),
    muted: const Color(0xFF98A2B3),
    error: const Color(0xFFF97066),
  );

  static ThemeData _build(
    Brightness brightness, {
    required Color primary,
    required Color onPrimary,
    required Color primaryContainer,
    required Color onPrimaryContainer,
    required Color canvas,
    required Color surface,
    required Color surfaceAlt,
    required Color border,
    required Color text,
    required Color muted,
    required Color error,
  }) {
    final scheme = ColorScheme.fromSeed(seedColor: _teal, brightness: brightness).copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: muted,
      surfaceContainerLowest: canvas,
      surfaceContainerLow: canvas,
      surfaceContainer: surfaceAlt,
      surfaceContainerHigh: surfaceAlt,
      surfaceContainerHighest: surfaceAlt,
      outline: muted,
      outlineVariant: border,
      error: error,
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness);
    // Merge in the type geometry so styles copied into component themes (like
    // the app bar title) keep their sizes; ThemeData only adds geometry later,
    // when the theme is localized.
    final sized = Typography.material2021().englishLike
        .merge(base.textTheme)
        .apply(bodyColor: text, displayColor: text);
    final textTheme = sized.copyWith(
      headlineSmall: sized.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.4),
      titleLarge: sized.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.2),
      titleMedium: sized.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: sized.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );
    OutlineInputBorder inputBorder(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c, width: w),
    );
    const buttonPadding = EdgeInsets.symmetric(horizontal: 18, vertical: 14);
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));

    return base.copyWith(
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      textTheme: textTheme,
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: 18),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: shape.copyWith(side: BorderSide(color: border)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        hintStyle: TextStyle(color: muted),
        border: inputBorder(border),
        enabledBorder: inputBorder(border),
        focusedBorder: inputBorder(primary, 1.5),
        errorBorder: inputBorder(error),
        focusedErrorBorder: inputBorder(error, 1.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(padding: buttonPadding, shape: buttonShape, textStyle: textTheme.labelLarge),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: buttonPadding,
          shape: buttonShape,
          foregroundColor: text,
          side: BorderSide(color: border),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: buttonShape, textStyle: textTheme.labelLarge),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceAlt,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: textTheme.labelMedium?.copyWith(color: text),
      ),
      listTileTheme: ListTileThemeData(shape: shape, iconColor: muted),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: primaryContainer,
        elevation: 0,
        height: 68,
      ),
      dialogTheme: DialogThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent, shape: shape),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: text, borderRadius: BorderRadius.circular(6)),
        textStyle: TextStyle(color: surface, fontSize: 12),
      ),
    );
  }
}
