import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Single source of truth for PromoMAPS design tokens:
/// colors, typography, spacing (8 dp grid), corner radius, elevation, and motion.
abstract final class DesignTokens {
  static const String brandName = 'PromoMAPS';
  static const String brandPromise = 'See what is on sale near you, right now.';

  // ---------------------------------------------------------------------------
  // 1. Neutral 10-step Slate Scale
  // ---------------------------------------------------------------------------
  static const Color neutral50 = Color(0xFFF9FCFF);
  static const Color neutral100 = Color(0xFFF3F9FD);
  static const Color neutral200 = Color(0xFFEAF6FE);
  static const Color neutral300 = Color(0xFFD8EAF5);
  static const Color neutral400 = Color(0xFFB7D9EC);
  static const Color neutral500 = Color(0xFF5B7487);
  static const Color neutral600 = Color(0xFF425B6D);
  static const Color neutral700 = Color(0xFF304856);
  static const Color neutral800 = Color(0xFF203441);
  static const Color neutral900 = Color(0xFF111E27);
  static const Color neutral950 = Color(0xFF0C1820);

  // ---------------------------------------------------------------------------
  // 2. Primary Accent Scale (Confident Ocean / Teal-Blue)
  // ---------------------------------------------------------------------------
  static const Color accent50 = Color(0xFFE7F5FF);
  static const Color accent100 = Color(0xFFD0EBFF);
  static const Color accent200 = Color(0xFFA5D8FF);
  static const Color accent300 = Color(0xFF8BD1F5); // Dark theme primary
  static const Color accent500 = Color(0xFF247FA8);
  static const Color accent600 = Color(0xFF0E71AD); // Light theme primary (WCAG AA 5.25:1 on white)
  static const Color accent700 = Color(0xFF0A5585);
  static const Color accent900 = Color(0xFF082B40);

  // ---------------------------------------------------------------------------
  // 3. Warm Deal Highlight Scale (Used ONLY for discounts & "Ending soon")
  // ---------------------------------------------------------------------------
  static const Color deal50 = Color(0xFFFFF1EC);
  static const Color deal100 = Color(0xFFFFDFD4);
  static const Color deal300 = Color(0xFFFF9E7D); // Dark theme deal text/icon (WCAG AA 8.4:1 on dark)
  static const Color deal500 = Color(0xFFE04F1A);
  static const Color deal600 = Color(0xFFB8390E); // Light theme deal text (WCAG AA 5.6:1 on deal50)
  static const Color deal900 = Color(0xFF3A1305);

  // ---------------------------------------------------------------------------
  // 4. Semantic Status Colors (WCAG AA compliant in light & dark)
  // ---------------------------------------------------------------------------
  static const Color successLight = Color(0xFF146C43);
  static const Color successSurfaceLight = Color(0xFFE6F4EA);
  static const Color successDark = Color(0xFF75E0A7);
  static const Color successSurfaceDark = Color(0xFF0F3322);

  static const Color warningLight = Color(0xFF8A4B08);
  static const Color warningSurfaceLight = Color(0xFFFFF4E5);
  static const Color warningDark = Color(0xFFFEC84B);
  static const Color warningSurfaceDark = Color(0xFF362407);

  static const Color errorLight = Color(0xFFB42318);
  static const Color errorSurfaceLight = Color(0xFFFEE4E2);
  static const Color errorDark = Color(0xFFFDA29B);
  static const Color errorSurfaceDark = Color(0xFF3B1210);

  static const Color infoLight = Color(0xFF0E71AD);
  static const Color infoSurfaceLight = Color(0xFFE7F5FF);
  static const Color infoDark = Color(0xFF8BD1F5);
  static const Color infoSurfaceDark = Color(0xFF102A3B);

  // Primary ink for light mode (WCAG AAA 12.4:1 on neutral50)
  static const Color inkLight = Color(0xFF17354B);
  // Primary ink for dark mode (WCAG AAA 14.1:1 on neutral900)
  static const Color inkDark = Color(0xFFEAF5FC);
  // Secondary muted ink (WCAG AA >= 4.7:1 in both themes)
  static const Color mutedInkLight = Color(0xFF425B6D);
  static const Color mutedInkDark = Color(0xFFB3C7D6);

  // ---------------------------------------------------------------------------
  // 5. Spacing Scale (8 dp grid + 4 dp fine detail)
  // ---------------------------------------------------------------------------
  static const double space4 = 4.0;
  static const double space8 = 8.0;
  static const double space12 = 12.0;
  static const double space16 = 16.0;
  static const double space20 = 20.0;
  static const double space24 = 24.0;
  static const double space32 = 32.0;
  static const double space40 = 40.0;
  static const double space48 = 48.0;

  // Minimum accessible touch target size (48x48 dp)
  static const double minTapTarget = 48.0;
  static const double iconSize = 24.0;
  static const double iconSizeSmall = 18.0;

  // ---------------------------------------------------------------------------
  // 6. Corner Radius Scale (8, 12, 20, 28)
  // ---------------------------------------------------------------------------
  static const double radius8 = 8.0;
  static const double radius12 = 12.0;
  static const double radius20 = 20.0;
  static const double radius28 = 28.0;

  static const BorderRadius borderRadius8 =
      BorderRadius.all(Radius.circular(radius8));
  static const BorderRadius borderRadius12 =
      BorderRadius.all(Radius.circular(radius12));
  static const BorderRadius borderRadius20 =
      BorderRadius.all(Radius.circular(radius20));
  static const BorderRadius borderRadius28 =
      BorderRadius.all(Radius.circular(radius28));

  // ---------------------------------------------------------------------------
  // 7. Elevation Scale (At most 3 subtle levels with thin borders)
  // ---------------------------------------------------------------------------
  static List<BoxShadow> elevation1(Brightness brightness) => [
        BoxShadow(
          color: brightness == Brightness.light
              ? const Color(0x0F0C1820)
              : const Color(0x33000000),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ];

  static List<BoxShadow> elevation2(Brightness brightness) => [
        BoxShadow(
          color: brightness == Brightness.light
              ? const Color(0x170C1820)
              : const Color(0x4D000000),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];

  static List<BoxShadow> elevation3(Brightness brightness) => [
        BoxShadow(
          color: brightness == Brightness.light
              ? const Color(0x220C1820)
              : const Color(0x66000000),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ];

  // ---------------------------------------------------------------------------
  // 8. Motion & Haptics (150–250 ms ease-out, respects Reduce Motion)
  // ---------------------------------------------------------------------------
  static const Duration motionFast = Duration(milliseconds: 150);
  static const Duration motionNormal = Duration(milliseconds: 200);
  static const Duration motionSlow = Duration(milliseconds: 250);
  static const Curve motionCurve = Curves.easeOutCubic;

  static Duration effectiveDuration(
    BuildContext context, [
    Duration duration = motionNormal,
  ]) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return reduceMotion ? Duration.zero : duration;
  }

  static Future<void> hapticSelect() => HapticFeedback.selectionClick();
  static Future<void> hapticLight() => HapticFeedback.lightImpact();

  // ---------------------------------------------------------------------------
  // 9. Typography Scale (8 semantic styles + tabular figures on prices)
  // ---------------------------------------------------------------------------
  static const String fontFamily = 'Plus Jakarta Sans';
  static const List<String> fontFamilyFallback = [
    'Inter',
    '.SF UI Text',
    'Roboto',
    'sans-serif',
  ];

  static TextStyle displayStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 28,
        height: 1.2,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
        color: color,
      );

  static TextStyle titleStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        color: color,
      );

  static TextStyle sectionStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w700,
        color: color,
      );

  static TextStyle bodyStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 15,
        height: 1.4,
        fontWeight: FontWeight.w400,
        color: color,
      );

  static TextStyle bodySmallStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 13,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: color,
      );

  static TextStyle labelStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 13,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle priceStyle(Color color, {double fontSize = 18}) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: fontSize,
        height: 1.15,
        fontWeight: FontWeight.w800,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: color,
      );

  static TextStyle captionStyle(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: color,
      );

  // ---------------------------------------------------------------------------
  // 10. Theme-aware Semantic Helpers & WCAG Contrast Calculator
  // ---------------------------------------------------------------------------
  static Color dealForeground(Brightness brightness) =>
      brightness == Brightness.light ? deal600 : deal300;

  static Color dealSurface(Brightness brightness) =>
      brightness == Brightness.light ? deal50 : deal900;

  static Color dealBorder(Brightness brightness) =>
      brightness == Brightness.light ? deal100 : const Color(0xFF6B2810);

  static Color successForeground(Brightness brightness) =>
      brightness == Brightness.light ? successLight : successDark;

  static Color successSurface(Brightness brightness) =>
      brightness == Brightness.light ? successSurfaceLight : successSurfaceDark;

  static Color warningForeground(Brightness brightness) =>
      brightness == Brightness.light ? warningLight : warningDark;

  static Color warningSurface(Brightness brightness) =>
      brightness == Brightness.light ? warningSurfaceLight : warningSurfaceDark;

  static Color errorForeground(Brightness brightness) =>
      brightness == Brightness.light ? errorLight : errorDark;

  static Color errorSurface(Brightness brightness) =>
      brightness == Brightness.light ? errorSurfaceLight : errorSurfaceDark;

  static Color mutedInk(Brightness brightness) =>
      brightness == Brightness.light ? mutedInkLight : mutedInkDark;

  /// Computes the WCAG 2.1 contrast ratio between [foreground] and [background].
  static double contrastRatio(Color foreground, Color background) {
    final lumA = foreground.computeLuminance();
    final lumB = background.computeLuminance();
    final brightest = math.max(lumA, lumB);
    final darkest = math.min(lumA, lumB);
    return (brightest + 0.05) / (darkest + 0.05);
  }
}
