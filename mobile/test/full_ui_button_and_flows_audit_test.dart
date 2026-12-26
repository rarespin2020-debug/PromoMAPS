import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/core/auth_session.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/promotion_repository.dart';
import 'package:local_promotions/data/repositories/saved_promotions_repository.dart';
import 'package:local_promotions/data/repositories/watchlist_repository.dart';
import 'package:local_promotions/features/account/account_screen.dart';
import 'package:local_promotions/features/basket/smart_basket_panel.dart';
import 'package:local_promotions/features/feedback/feedback_screen.dart';
import 'package:local_promotions/features/merchant/merchant_screen.dart';
import 'package:local_promotions/features/onboarding/onboarding_screen.dart';
import 'package:local_promotions/features/promotions/promotion_detail_screen.dart';
import 'package:local_promotions/features/promotions/store_screen.dart';
import 'package:local_promotions/features/settings/settings_screen.dart';
import 'package:local_promotions/features/watchlist/watchlist_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient _fakeSupabase() => SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Guest Save button works immediately on PromotionDetailScreen, StoreScreen (Bucharest deep link), WatchlistScreen, and FeedbackScreen',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);
    final client = _fakeSupabase();
    final auth = AuthSessionService(client, db, forceLocalMode: true);
    final savedRepo = SavedPromotionsRepository(db, client, auth);
    final watchRepo = WatchlistRepository(client, db, auth);
    final promoRepo = PromotionRepository(
      client,
      db,
      now: () => DateTime.utc(2026, 12, 20, 10, 0),
      hasRemoteBackend: false,
    );

    final bucharestPromo = Promotion(
      id: '30000000-0000-4000-8000-000000000881',
      title: 'Cafea Jacobs Kronung 500g',
      product: 'Cafea Jacobs 500g',
      promoPrice: 24.99,
      regularPrice: 36.99,
      currency: 'RON',
      discountPercent: 32.4,
      chainId: '30000000-0000-4000-8000-000000000002',
      chainName: 'Kaufland',
      storeId: '40000000-0000-4000-8000-bucuresti001',
      storeName: 'Kaufland București Colentina',
      storeAddress: 'Șoseaua Colentina 6, București',
      sourceUrl: 'https://www.kaufland.ro/oferte.html',
      latitude: 44.4620,
      longitude: 26.1350,
      validFrom: DateTime.utc(2026, 12, 18),
      validTo: DateTime.utc(2026, 12, 24),
      lastVerifiedAt: DateTime.utc(2026, 12, 20, 8, 0),
      createdAt: DateTime.utc(2026, 12, 20, 8, 0),
    );
    await db.cachePromotions([bucharestPromo.toCacheRow()]);

    final overrides = [
      appDatabaseProvider.overrideWithValue(db),
      supabaseProvider.overrideWithValue(client),
      authSessionServiceProvider.overrideWithValue(auth),
      savedPromotionsRepositoryProvider.overrideWithValue(savedRepo),
      watchlistRepositoryProvider.overrideWithValue(watchRepo),
      promotionRepositoryProvider.overrideWithValue(promoRepo),
    ];

    // 1. PromotionDetailScreen: Guest taps Save -> saves immediately without login wall
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(home: PromotionDetailScreen(promotion: bucharestPromo)),
      ),
    );
    await tester.pumpAndSettle();

    final saveBtn = find.byTooltip('Save promotion');
    expect(saveBtn, findsOneWidget);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(await savedRepo.contains(bucharestPromo.id), isTrue);
    expect(find.text('Saved to your offers.'), findsOneWidget);
    expect(find.byTooltip('Remove from saved'), findsOneWidget);

    // Tapping Navigate opens the 3-provider navigation sheet cleanly
    await tester.tap(find.text('Navigate').first);
    await tester.pumpAndSettle();
    expect(find.text('Google Maps'), findsOneWidget);
    expect(find.text('Waze'), findsOneWidget);
    expect(find.text('Apple Maps'), findsOneWidget);
    Navigator.of(tester.element(find.text('Google Maps'))).pop();
    await tester.pumpAndSettle();

    // Tapping Save again removes cleanly
    await tester.tap(find.byTooltip('Remove from saved'));
    await tester.pumpAndSettle();
    expect(await savedRepo.contains(bucharestPromo.id), isFalse);

    // 2. StoreScreen opened by Bucharest storeId ONLY (no Promotion passed)
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: StoreScreen(storeId: bucharestPromo.storeId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cafea Jacobs Kronung 500g'), findsOneWidget);

    // Guest taps Favorite store -> toggles immediately without login redirect
    final favBtn = find.text('Favorite store');
    expect(favBtn, findsOneWidget);
    await tester.tap(favBtn);
    await tester.pumpAndSettle();
    expect(find.text('Remove favorite'), findsOneWidget);

    // 3. WatchlistScreen: Guest can save a local watchlist immediately
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(home: WatchlistScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'lapte, cafea');
    await tester.tap(find.widgetWithText(FilledButton, 'Save watchlist'));
    await tester.pumpAndSettle();
    final savedWatchlist = await watchRepo.load();
    expect(savedWatchlist, isNotNull);
    expect(savedWatchlist!.watchwords, ['lapte', 'cafea']);

    // 4. FeedbackScreen: Empty tap gives validation message; filled tap saves even with diagnostics off
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(home: FeedbackScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Send feedback'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('enter your feedback'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Super aplicație!');
    await tester.tap(find.widgetWithText(FilledButton, 'Send feedback'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Thank you'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'AccountScreen Firebase Cloud Auth lifecycle: signup, verify gate, resend, login, forgot password, and delete',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);
    final client = _fakeSupabase();

    var emailVerified = false;
    var verifyEmailsSent = 0;
    var resetEmailsSent = 0;
    var accountDeleted = false;

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (path.endsWith('accounts:signUp')) {
        return http.Response(
          jsonEncode({
            'localId': 'fb-uid-1',
            'email': body['email'],
            'idToken': 'id-tok-1',
            'refreshToken': 'ref-tok-1',
            'expiresIn': '3600',
          }),
          200,
        );
      }
      if (path.endsWith('accounts:update')) {
        return http.Response(
          jsonEncode({'localId': 'fb-uid-1', 'displayName': body['displayName']}),
          200,
        );
      }
      if (path.endsWith('accounts:sendOobCode')) {
        if (body['requestType'] == 'VERIFY_EMAIL') verifyEmailsSent++;
        if (body['requestType'] == 'PASSWORD_RESET') resetEmailsSent++;
        return http.Response(jsonEncode({'email': body['email'] ?? 'user@promoro.ro'}), 200);
      }
      if (path.endsWith('accounts:signInWithPassword')) {
        return http.Response(
          jsonEncode({
            'localId': 'fb-uid-1',
            'email': body['email'],
            'displayName': 'Maria Ion',
            'idToken': 'id-tok-2',
            'refreshToken': 'ref-tok-2',
            'expiresIn': '3600',
          }),
          200,
        );
      }
      if (path.endsWith('accounts:lookup')) {
        return http.Response(
          jsonEncode({
            'users': [
              {
                'localId': 'fb-uid-1',
                'email': 'maria@promoro.ro',
                'displayName': 'Maria Ion',
                'emailVerified': emailVerified,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('accounts:delete')) {
        accountDeleted = true;
        return http.Response(jsonEncode({}), 200);
      }
      return http.Response('{"error":{"message":"UNKNOWN"}}', 400);
    });

    final auth = AuthSessionService(
      client,
      db,
      firebaseApiKeyOverride: 'test-firebase-api-key',
      httpClient: mockHttp,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(client),
          authSessionServiceProvider.overrideWithValue(auth),
        ],
        child: const MaterialApp(home: AccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Create account mode
    await tester.tap(find.text('Create account').first);
    await tester.pumpAndSettle();

    // Solve dynamic math human check shown on screen
    final promptWidget = tester.widget<Text>(
      find.textContaining('Human check: What is '),
    );
    final match = RegExp(r'What is (\d+) ([+\-−×]) (\d+)\?')
        .firstMatch(promptWidget.data!)!;
    final a = int.parse(match.group(1)!);
    final op = match.group(2)!;
    final b = int.parse(match.group(3)!);
    final answer = op == '+' ? a + b : (op == '×' ? a * b : a - b);

    await tester.enterText(find.widgetWithText(TextField, 'Full name'), 'Maria Ion');
    await tester.enterText(find.widgetWithText(TextField, 'Email address'), 'maria@promoro.ro');
    await tester.enterText(find.byType(TextField).at(2), 'PromoRoSecure!99');
    await tester.enterText(find.widgetWithText(TextField, 'Confirm password'), 'PromoRoSecure!99');
    await tester.enterText(find.widgetWithText(TextField, 'Your answer (number)'), '$answer');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithText(
        FilledButton,
        'Create account & send verification email',
      ),
    );
    await tester.pumpAndSettle();

    expect(verifyEmailsSent, 1);
    expect(find.textContaining('Resend verification email'), findsOneWidget);

    // Tap Resend verification email button
    await tester.tap(find.textContaining('Resend verification email'));
    await tester.pumpAndSettle();
    expect(verifyEmailsSent, 2);

    // Mark email verified and sign in
    emailVerified = true;
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'PromoRoSecure!99');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect((await auth.currentUser())?.email, 'maria@promoro.ro');
    expect(find.text('maria@promoro.ro'), findsWidgets);

    // Sign out, test Forgot password button, sign back in, and delete account
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(await auth.currentUser(), isNull);

    await tester.enterText(find.widgetWithText(TextField, 'Email address'), 'maria@promoro.ro');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(resetEmailsSent, 1);

    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'PromoRoSecure!99');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Delete account and all data'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await tester.pumpAndSettle();

    expect(accountDeleted, isTrue);
    expect(await auth.currentUser(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'SettingsScreen, OnboardingScreen, SmartBasketPanel & MerchantScreen buttons respond properly',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);
    final client = _fakeSupabase();
    final auth = AuthSessionService(client, db, forceLocalMode: true);

    final overrides = [
      appDatabaseProvider.overrideWithValue(db),
      supabaseProvider.overrideWithValue(client),
      authSessionServiceProvider.overrideWithValue(auth),
    ];

    // SettingsScreen: diagnostics consent toggle persists
    final router = GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
        GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
        GoRoute(path: '/account', builder: (_, __) => const AccountScreen()),
        GoRoute(path: '/merchant', builder: (_, __) => const MerchantScreen()),
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home'))),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(await db.readPreference('telemetry_consent'), 'true');

    // OnboardingScreen: Skip/Finish routes cleanly to Home and marks onboarding complete
    await tester.tap(find.text('Show the welcome tour'));
    await tester.pumpAndSettle();
    expect(find.text('Find promotions near you'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(await db.readPreference('onboarding_complete'), 'true');

    // SmartBasketPanel: add custom item works
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: SmartBasketPanel(
              promotions: const [],
              onPromotionTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Pâine integrală');
    await tester.tap(find.byTooltip('Add item'));
    await tester.pumpAndSettle();
    expect(find.text('Pâine integrală'), findsWidgets);

    // MerchantScreen: Store registration flow for signed-in merchant
    await auth.createAccount(
      email: 'shop@promoro.ro',
      password: 'ShopPassword!99',
      displayName: 'Băcănia Cluj',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(home: MerchantScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Empty Find address gives immediate validation feedback
    await tester.tap(find.text('Find address'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a street address or city first.'), findsOneWidget);

    // Fill valid store registration and submit
    await tester.enterText(find.widgetWithText(TextField, 'Business name'), 'Băcănia Cluj SRL');
    await tester.enterText(find.widgetWithText(TextField, 'Contact name'), 'Andrei Pop');
    await tester.enterText(find.widgetWithText(TextField, 'Store name'), 'Băcănia Cluj Centru');
    await tester.enterText(find.widgetWithText(TextField, 'Full street address'), 'Str. Memorandumului 12, Cluj-Napoca');
    await tester.enterText(find.widgetWithText(TextField, 'Latitude'), '46.7712');
    await tester.enterText(find.widgetWithText(TextField, 'Longitude'), '23.5900');
    await tester.ensureVisible(find.text('Submit store for review'));
    await tester.tap(find.text('Submit store for review'));
    await tester.pumpAndSettle();

    expect(find.text('Store application under review'), findsOneWidget);
    expect(find.text('Send via email to PromoMAPS'), findsOneWidget);

    // Edit application details button re-opens editable form
    await tester.tap(find.text('Edit application details'));
    await tester.pumpAndSettle();
    expect(find.text('Update your store application'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'PromotionDetailScreen shows Imagine ilustrativă pill for first-party PromoMAPS visuals while keeping retailer offer button',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);
    final client = _fakeSupabase();
    final auth = AuthSessionService(client, db, forceLocalMode: true);
    final savedRepo = SavedPromotionsRepository(db, client, auth);

    final promoWithFirstPartyVisual = Promotion(
      id: '30000000-0000-4000-8000-000000000991',
      title: 'Cafea boabe Julius Meinl 1 kg',
      product: 'Cafea boabe Julius Meinl 1 kg',
      promoPrice: 49.99,
      regularPrice: 74.99,
      currency: 'RON',
      discountPercent: 33.3,
      chainId: '30000000-0000-4000-8000-000000000002',
      chainName: 'Kaufland',
      storeId: '40000000-0000-4000-8000-sm0000000001',
      storeName: 'Kaufland — Satu Mare',
      storeAddress: 'Drumul Careiului 77, Satu Mare',
      sourceUrl: 'https://www.kaufland.ro/oferte.html',
      imageUrl: 'https://promomaps.web.app/assets/products/cafea-boabe.webp',
      latitude: 47.78,
      longitude: 22.87,
      validFrom: DateTime.utc(2026, 12, 23),
      validTo: DateTime.utc(2026, 12, 29),
      lastVerifiedAt: DateTime.utc(2026, 12, 25, 8, 0),
      createdAt: DateTime.utc(2026, 12, 25, 8, 0),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(client),
          authSessionServiceProvider.overrideWithValue(auth),
          savedPromotionsRepositoryProvider.overrideWithValue(savedRepo),
        ],
        child: MaterialApp(
          home: PromotionDetailScreen(promotion: promoWithFirstPartyVisual),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Imagine ilustrativă'), findsOneWidget);
    expect(find.text('Source: kaufland.ro'), findsNothing);
    expect(find.text('View offer on retailer page'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
