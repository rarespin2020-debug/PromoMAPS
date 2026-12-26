import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/app_theme.dart';
import 'package:local_promotions/core/design_tokens.dart';
import 'package:local_promotions/core/feedback_prompt.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/promotions/promotion_detail_screen.dart';
import 'package:local_promotions/features/settings/about_attribution_screen.dart';
import 'package:local_promotions/features/settings/legal_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

double _relativeLuminance(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test('DesignTokens primary & deal foregrounds satisfy WCAG AA >= 4.5:1', () {
    expect(
      _contrastRatio(DesignTokens.accent600, Colors.white),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(DesignTokens.deal600, DesignTokens.deal50),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(DesignTokens.deal300, DesignTokens.neutral950),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(DesignTokens.neutral900, DesignTokens.neutral50),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('Remote config merges maintenance banner and min_app_version', () {
    final merged = LaunchConfig.defaultConfig.mergeRemoteConfig({
      'min_app_version': '1.2.0',
      'feature_flags': {'smart_basket': false},
      'maintenance_banner': {
        'enabled': true,
        'level': 'warning',
        'message': 'Scheduled maintenance',
      },
      'disabled_chain_ids': ['chain-1'],
    });
    expect(merged.minAppVersion, '1.2.0');
    expect(merged.flagEnabled('smart_basket'), isFalse);
    expect(merged.maintenanceBanner.enabled, isTrue);
    expect(merged.maintenanceBanner.message, 'Scheduled maintenance');
    expect(merged.disabledChainIds, contains('chain-1'));
  });

  test('Copyleft detector flags GPL/AGPL/LGPL/MPL without false positives', () {
    expect(detectRestrictiveLicenceKeyword('GNU General Public License v3'), 'GPL');
    expect(detectRestrictiveLicenceKeyword('Affero General Public License'), 'AGPL');
    expect(detectRestrictiveLicenceKeyword('Mozilla Public License 2.0'), 'MPL-2.0');
    expect(detectRestrictiveLicenceKeyword('MIT License\nPermission is hereby granted'), isNull);
    expect(detectRestrictiveLicenceKeyword('BSD 3-Clause License'), isNull);
  });

  test('FeedbackPromptTracker triggers only after >= 2 positive actions', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final tracker = FeedbackPromptTracker(db);
    expect(await tracker.recordPositiveActionAndShouldPrompt(), isFalse);
    expect(await tracker.recordPositiveActionAndShouldPrompt(), isTrue);
    expect(await tracker.recordPositiveActionAndShouldPrompt(), isFalse);
    await db.close();
  });

  testWidgets('Screens render cleanly without overflow at 200% text scale',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final client = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final now = DateTime.utc(2026, 11, 19);
    final promo = Promotion(
      id: '30000000-0000-4000-8000-000000000401',
      title: 'Persil Discs Detergent capsule 42 buc',
      product: 'Persil Discs 42 buc',
      promoPrice: 39.99,
      regularPrice: 84.99,
      currency: 'RON',
      discountPercent: 52.95,
      sourceUrl: 'https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html',
      storeName: 'Kaufland — Satu Mare',
      createdAt: now,
      lastVerifiedAt: now,
      validFrom: now,
      validTo: now.add(const Duration(days: 5)),
      latitude: 47.785258,
      longitude: 22.872799,
    );

    for (final widget in [
      const AboutAttributionScreen(),
      const ThirdPartyLicencesScreen(),
      const LegalScreen(),
      PromotionDetailScreen(promotion: promo),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseProvider.overrideWithValue(client),
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
              ),
              child: child!,
            ),
            home: widget,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tester.scrollUntilVisible(
      find.text('Share promotion'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Share promotion'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Appeal or suggest correction'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Report wrong or expired'), findsOneWidget);
    expect(find.text('Appeal or suggest correction'), findsOneWidget);

    await db.close();
  });
}
