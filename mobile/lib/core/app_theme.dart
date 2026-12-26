import 'package:flutter/material.dart';

import 'design_tokens.dart';

abstract final class AppTheme {
  static const sky = DesignTokens.accent600;
  static const paleSky = DesignTokens.accent50;
  static const ink = DesignTokens.inkLight;

  static Color accentSurface(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light
          ? DesignTokens.accent50
          : Theme.of(context).colorScheme.surfaceContainerHighest;

  static Color dealSurface(BuildContext context) =>
      DesignTokens.dealSurface(Theme.of(context).brightness);

  static Color dealForeground(BuildContext context) =>
      DesignTokens.dealForeground(Theme.of(context).brightness);

  static Color mutedText(BuildContext context) =>
      DesignTokens.mutedInk(Theme.of(context).brightness);

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final primaryText =
        isLight ? DesignTokens.inkLight : DesignTokens.inkDark;
    final secondaryText =
        isLight ? DesignTokens.mutedInkLight : DesignTokens.mutedInkDark;
    final base = ColorScheme.fromSeed(
      seedColor: DesignTokens.accent500,
      brightness: brightness,
    );
    final scheme = base.copyWith(
      primary: isLight ? DesignTokens.accent600 : DesignTokens.accent300,
      onPrimary: isLight ? Colors.white : DesignTokens.accent900,
      secondary: isLight ? DesignTokens.accent500 : DesignTokens.accent200,
      tertiary: isLight ? DesignTokens.deal600 : DesignTokens.deal300,
      surface: isLight ? DesignTokens.neutral50 : DesignTokens.neutral900,
      onSurface: primaryText,
      onSurfaceVariant: secondaryText,
      error: isLight ? DesignTokens.errorLight : DesignTokens.errorDark,
      surfaceContainerHighest:
          isLight ? DesignTokens.neutral200 : DesignTokens.neutral800,
      outline: isLight ? DesignTokens.neutral400 : DesignTokens.neutral600,
      outlineVariant:
          isLight ? DesignTokens.neutral300 : DesignTokens.neutral700,
    );

    final textTheme = TextTheme(
      displaySmall: DesignTokens.displayStyle(primaryText),
      headlineSmall: DesignTokens.displayStyle(primaryText).copyWith(
        fontSize: 24,
      ),
      titleLarge: DesignTokens.titleStyle(primaryText),
      titleMedium: DesignTokens.sectionStyle(primaryText),
      titleSmall: DesignTokens.labelStyle(primaryText),
      bodyLarge: DesignTokens.bodyStyle(primaryText),
      bodyMedium: DesignTokens.bodyStyle(primaryText).copyWith(fontSize: 14),
      bodySmall: DesignTokens.bodySmallStyle(secondaryText),
      labelLarge: DesignTokens.labelStyle(primaryText),
      labelMedium: DesignTokens.captionStyle(secondaryText),
      labelSmall: DesignTokens.captionStyle(secondaryText).copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    );

    final shape = RoundedRectangleBorder(
      borderRadius: DesignTokens.borderRadius20,
      side: BorderSide(color: scheme.outlineVariant),
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: DesignTokens.borderRadius20,
      borderSide: BorderSide(color: scheme.outlineVariant),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      textTheme: textTheme,
      scaffoldBackgroundColor:
          isLight ? DesignTokens.neutral100 : DesignTokens.neutral950,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: DesignTokens.titleStyle(scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: shape,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surface,
        selectedColor: isLight ? DesignTokens.accent50 : DesignTokens.neutral800,
        side: BorderSide(color: scheme.outlineVariant),
        shape: const RoundedRectangleBorder(
          borderRadius: DesignTokens.borderRadius12,
        ),
        labelStyle: DesignTokens.labelStyle(scheme.onSurface),
        padding: const EdgeInsets.symmetric(
          horizontal: DesignTokens.space12,
          vertical: DesignTokens.space8,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DesignTokens.space16,
          vertical: DesignTokens.space16,
        ),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(
            DesignTokens.minTapTarget,
            DesignTokens.minTapTarget,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: DesignTokens.borderRadius12,
          ),
          textStyle: DesignTokens.labelStyle(scheme.onPrimary),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(
            DesignTokens.minTapTarget,
            DesignTokens.minTapTarget,
          ),
          side: BorderSide(color: scheme.outline),
          shape: const RoundedRectangleBorder(
            borderRadius: DesignTokens.borderRadius12,
          ),
          textStyle: DesignTokens.labelStyle(scheme.onSurface),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        indicatorColor:
            isLight ? DesignTokens.accent50 : const Color(0xFF24465B),
        labelTextStyle: WidgetStatePropertyAll(
          DesignTokens.captionStyle(scheme.onSurface).copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: DesignTokens.borderRadius12,
        ),
      ),
    );
  }
}
