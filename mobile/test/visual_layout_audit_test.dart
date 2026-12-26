import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/app.dart';
import 'package:local_promotions/core/app_theme.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/account/account_screen.dart';
import 'package:local_promotions/features/admin/admin_dashboard_screen.dart';
import 'package:local_promotions/features/basket/smart_basket_panel.dart';
import 'package:local_promotions/features/feedback/feedback_screen.dart';
import 'package:local_promotions/features/map/map_adapter.dart';
import 'package:local_promotions/features/map/map_screen.dart';
import 'package:local_promotions/features/merchant/merchant_review_screen.dart';
import 'package:local_promotions/features/merchant/merchant_screen.dart';
import 'package:local_promotions/features/onboarding/onboarding_screen.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';
import 'package:local_promotions/features/promotions/promotion_detail_screen.dart';
import 'package:local_promotions/features/promotions/store_screen.dart';
import 'package:local_promotions/features/settings/about_attribution_screen.dart';
import 'package:local_promotions/features/settings/legal_screen.dart';
import 'package:local_promotions/features/settings/settings_screen.dart';
import 'package:local_promotions/features/watchlist/watchlist_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NoopMapAdapter implements PromotionMapAdapter {
  @override
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {}

  @override
  Widget build({
    required MapCoordinate initialCenter,
    required List<Promotion> promotions,
    required String? selectedPromotionId,
    required MapCoordinate? userLocation,
    MapCoordinate? rangeCenter,
    int? radiusMeters,
    required ValueChanged<MapViewport> onViewportChanged,
    required ValueChanged<Promotion> onPromotionTap,
  }) {
    return ColoredBox(
      color: const Color(0xFFE9F2F8),
      child: promotions.isEmpty
          ? const SizedBox.expand()
          : Center(
              child: ElevatedButton(
                key: const ValueKey('audit-map-pin'),
                onPressed: () => onPromotionTap(promotions.first),
                child: const Text('Pin'),
              ),
            ),
    );
  }
}

void main() {
  testWidgets(
      'Visual & structural layout audit across all screens, viewports, 200% text scale, and dark mode',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    final client = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final now = DateTime.utc(2026, 11, 23);
    final samplePromo = Promotion(
      id: '30000000-0000-4000-8000-000000000401',
      title: 'Persil Discs Detergent capsule 42 buc (Reclamă TV)',
      product: 'Persil Discs 42 buc',
      brand: 'Persil',
      description:
          'Ofertă reclamă TV Kaufland: detergent capsule Persil Discs 42 spălări.',
      discount: '53% off',
      promoPrice: 39.99,
      regularPrice: 84.99,
      currency: 'RON',
      discountPercent: 52.95,
      category: 'home_diy',
      sourceType: 'flyer',
      sourceUrl: 'https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html',
      storeId: '40000000-0000-4000-8000-000000000102',
      storeName: 'Kaufland — Satu Mare (Str. Careiului 9)',
      storeAddress: 'Strada Careiului 9, Satu Mare 440157',
      chainId: '30000000-0000-4000-8000-000000000002',
      chainName: 'Kaufland',
      openingHours: const {'mon-sat': '07:30-22:00', 'sun': '07:30-21:00'},
      createdAt: now,
      lastVerifiedAt: now,
      validFrom: now,
      validTo: now.add(const Duration(days: 5)),
      latitude: 47.785258,
      longitude: 22.872799,
    );

    final screens = <String, Widget>{
      'MapScreen': const MapScreen(),
      'PromotionCard': Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            PromotionCard(
              promotion: samplePromo,
              distanceMeters: 450,
              onTap: () {},
              onShareTap: () {},
              trailing: IconButton(
                onPressed: () {},
                icon: const Icon(Icons.bookmark_border),
              ),
            ),
          ],
        ),
      ),
      'PromotionDetailScreen': PromotionDetailScreen(promotion: samplePromo),
      'StoreScreen': StoreScreen(promotion: samplePromo),
      'SmartBasketPanel': Scaffold(
        body: SmartBasketPanel(
          promotions: [samplePromo],
          onPromotionTap: (_) {},
        ),
      ),
      'AccountScreen': const AccountScreen(),
      'SettingsScreen': const SettingsScreen(),
      'OnboardingScreen': const OnboardingScreen(),
      'WatchlistScreen': const WatchlistScreen(),
      'FeedbackScreen': const FeedbackScreen(),
      'MerchantScreen': const MerchantScreen(),
      'MerchantReviewScreen': const MerchantReviewScreen(),
      'AdminDashboardScreen': const AdminDashboardScreen(),
      'AboutAttributionScreen': const AboutAttributionScreen(),
      'ThirdPartyLicencesScreen': const ThirdPartyLicencesScreen(),
      'LegalScreen': const LegalScreen(),
    };

    final configs = <({String label, Size size, double textScale, bool dark})>[
      (label: '320x640@1.0x-light', size: const Size(320, 640), textScale: 1.0, dark: false),
      (label: '390x844@2.0x-light', size: const Size(390, 844), textScale: 2.0, dark: false),
      (label: '390x844@1.0x-dark', size: const Size(390, 844), textScale: 1.0, dark: true),
    ];

    final capturedErrors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final full = details.toString();
      final lines = full.split('\n');
      final first = details.exceptionAsString().split('\n').first;
      final creator = lines.firstWhere(
        (l) => l.contains('The relevant error-causing widget was:') || l.contains('package:local_promotions/'),
        orElse: () => '',
      );
      final creatorIdx = lines.indexOf(creator);
      final detail = creatorIdx >= 0
          ? lines.skip(creatorIdx).take(3).map((l) => l.trim()).join(' | ')
          : '';
      capturedErrors.add(detail.isEmpty ? first : '$first :: $detail');
    };

    try {
      for (final cfg in configs) {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;

        for (final entry in screens.entries) {
          final startCount = capturedErrors.length;
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('scope-${cfg.label}-${entry.key}'),
              overrides: [
                supabaseProvider.overrideWithValue(client),
                appDatabaseProvider.overrideWithValue(db),
                mapAdapterProvider.overrideWithValue(_NoopMapAdapter()),
              ],
              child: MaterialApp(
                theme: cfg.dark ? AppTheme.dark() : AppTheme.light(),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(cfg.textScale),
                  ),
                  child: child!,
                ),
                home: entry.value,
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
          final err = tester.takeException();
          if (err != null) {
            capturedErrors.add('${entry.key} [${cfg.label}] EXCEPTION: $err');
          }
          for (var i = startCount; i < capturedErrors.length; i++) {
            if (!capturedErrors[i].startsWith('${entry.key} [')) {
              capturedErrors[i] = '${entry.key} [${cfg.label}] ${capturedErrors[i]}';
            }
          }
        }

        // Also audit PromotionsApp with BOTH soft update banner + maintenance banner AND mandatory update screen!
        for (final mode in ['soft-update+maintenance', 'mandatory-update']) {
          final startCount = capturedErrors.length;
          final remoteCfg = LaunchConfig.defaultConfig.mergeRemoteConfig(
            mode == 'mandatory-update'
                ? {
                    'min_app_version': '2.0.0',
                    'latest_app_version': '2.0.0',
                    'update_message':
                        'O versiune nouă de PromoMAPS este obligatorie pentru a continua.',
                  }
                : {
                    'min_app_version': '1.0.0',
                    'latest_app_version': '1.5.0',
                    'update_message':
                        'A newer version of PromoMAPS is ready with improvements and fresh local deals.',
                    'maintenance_banner': {
                      'enabled': true,
                      'level': 'warning',
                      'message': 'Scheduled maintenance notice for local deals.',
                      'action_url': 'https://promomap.ro/status.html',
                    },
                  },
          );
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('scope-${cfg.label}-$mode'),
              overrides: [
                supabaseProvider.overrideWithValue(client),
                appDatabaseProvider.overrideWithValue(db),
                mapAdapterProvider.overrideWithValue(_NoopMapAdapter()),
                remoteLaunchConfigProvider.overrideWith((_) async => remoteCfg),
              ],
              child: MediaQuery(
                data: MediaQueryData(
                  size: cfg.size,
                  textScaler: TextScaler.linear(cfg.textScale),
                ),
                child: const PromotionsApp(initialLocation: '/'),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
          final err = tester.takeException();
          if (err != null) {
            capturedErrors.add('PromotionsApp($mode) [${cfg.label}] EXCEPTION: $err');
          }
          for (var i = startCount; i < capturedErrors.length; i++) {
            if (!capturedErrors[i].startsWith('PromotionsApp(')) {
              capturedErrors[i] =
                  'PromotionsApp($mode) [${cfg.label}] ${capturedErrors[i]}';
            }
          }
        }
      }
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      await db.close();
    }

    if (capturedErrors.isNotEmpty) {
      // Print all captured visual/layout issues cleanly so every single one is visible.
      fail('Visual/structural layout bugs found (${capturedErrors.length}):\n'
          '${capturedErrors.map((e) => '  - $e').join('\n')}');
    }
  });
}
