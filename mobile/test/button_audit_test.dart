import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/auth_session.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/admin_repository.dart';
import 'package:local_promotions/features/merchant/merchant_screen.dart';
import 'package:local_promotions/features/promotions/promotion_detail_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
      'MerchantScreen submits store application in local/CDN mode and reveals email button',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    final client = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final auth = AuthSessionService(client, db, forceLocalMode: true);
    await auth.createAccount(
      email: 'owner@localshop.ro',
      password: 'OwnerPassword123!',
      displayName: 'Ion Pop',
    );
    final currentUser = await auth.currentUser();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(client),
          authSessionServiceProvider.overrideWithValue(auth),
          appUserProvider.overrideWith((_) async => currentUser),
        ],
        child: const MaterialApp(home: MerchantScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Email is prefilled from local AuthSessionService.
    expect(find.text('owner@localshop.ro'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Business name'),
      'Brutăria Satu Mare SRL',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Contact name'),
      'Ion Pop',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Store name'),
      'Brutăria Centrală',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Full street address'),
      'Strada Mihai Viteazul 12, Satu Mare',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Latitude'),
      '47.792000',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Longitude'),
      '22.876000',
    );
    await tester.pump();

    await tester.tap(find.widgetWithText(FilledButton, 'Submit store for review'));
    await tester.pumpAndSettle();

    // Saved cleanly with working email-handoff and edit buttons (no dead-end error).
    expect(find.text('Store application under review'), findsOneWidget);
    expect(find.text('Send via email to PromoMAPS'), findsOneWidget);
    expect(find.text('Edit application details'), findsOneWidget);

    // Tapping Edit re-opens the form cleanly.
    await tester.tap(find.text('Edit application details'));
    await tester.pumpAndSettle();
    expect(find.text('Update your store application'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets(
      'PromotionDetailScreen admin Hide/Unhide button toggles live UI state',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    final client = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final promo = Promotion(
      id: 'promo-btn-1',
      title: 'Lapte Zuzu 1L -30%',
      createdAt: DateTime.utc(2026, 11, 25),
      promoPrice: 5.99,
      regularPrice: 8.59,
      currency: 'RON',
      discountPercent: 30,
      chainId: 'chain-1',
      chainName: 'Kaufland',
      storeName: 'Kaufland Satu Mare',
      latitude: 47.785258,
      longitude: 22.872799,
      sourceUrl: 'https://www.kaufland.ro/oferte.html',
    );
    await db.cachePromotions([promo.toCacheRow()]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(client),
          adminStatusProvider.overrideWith(
            (_) async => const AdminStatus(
              isAdmin: true,
              isPrimaryAdmin: true,
              email: 'admin@example.com',
            ),
          ),
          savedPromotionsProvider.overrideWith((_) async => const []),
        ],
        child: MaterialApp(home: PromotionDetailScreen(promotion: promo)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hide deal'), findsOneWidget);

    await tester.tap(find.text('Hide deal'));
    await tester.pumpAndSettle();

    expect(find.text('Unhide deal'), findsOneWidget);
    expect(find.text('Promotion hidden from shoppers.'), findsOneWidget);

    await tester.tap(find.text('Unhide deal'));
    await tester.pumpAndSettle();

    expect(find.text('Hide deal'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });
}
