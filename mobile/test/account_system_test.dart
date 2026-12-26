import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/core/auth_session.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/saved_promotions_repository.dart';
import 'package:local_promotions/data/repositories/watchlist_repository.dart';
import 'package:local_promotions/features/account/account_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late AppDatabase db;
  late SupabaseClient client;
  late AuthSessionService authService;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    client = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-key-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    authService = AuthSessionService(client, db, forceLocalMode: true);
  });

  tearDown(() async {
    await db.close();
  });

  test('account lifecycle supports create, sign-in, OTP, data save, export, and delete', () async {
    expect(await authService.currentUser(), isNull);

    final created = await authService.createAccount(
      email: 'Elena.Pop@Example.com',
      password: 'SecretPassword123!',
      displayName: 'Elena Pop',
    );
    expect(created.email, 'elena.pop@example.com');
    expect(created.displayName, 'Elena Pop');
    expect(created.isRemote, isFalse);

    // Sign out clears active session, preserves credentials
    await authService.signOut();
    expect(await authService.currentUser(), isNull);

    // Wrong password rejects cleanly
    await expectLater(
      authService.signInWithPassword(
        email: 'elena.pop@example.com',
        password: 'WrongPassword123!',
      ),
      throwsA(isA<AuthActionMessage>()),
    );

    // Correct password signs back in
    final signedIn = await authService.signInWithPassword(
      email: 'elena.pop@example.com',
      password: 'SecretPassword123!',
    );
    expect(signedIn.id, created.id);

    // Saved promotions & Watchlist work with signed-in local user
    final savedRepo = SavedPromotionsRepository(db, client, authService);
    final watchlistRepo = WatchlistRepository(client, db, authService);

    final promo = Promotion(
      id: 'offer-lidl-1',
      title: 'Persil Discs 42 buc',
      chainName: 'Lidl',
      promoPrice: 44.99,
      regularPrice: 64.99,
      currency: 'RON',
      createdAt: DateTime.utc(2026),
    );
    await savedRepo.save(promo);
    expect(await savedRepo.contains(promo.id), isTrue);
    expect((await savedRepo.all()).single.id, promo.id);

    await watchlistRepo.save(
      watchwords: const ['cafea', 'detergent'],
      latitude: 47.79,
      longitude: 22.88,
      radiusKm: 10,
    );
    final loadedWatchlist = await watchlistRepo.load();
    expect(loadedWatchlist?.watchwords, ['cafea', 'detergent']);

    // Export JSON includes profile, saved promotion, and watchlist
    final exported = await authService.exportUserData();
    expect((exported['user'] as Map)['email'], 'elena.pop@example.com');
    expect((exported['saved_promotions'] as List).length, 1);
    expect(((exported['watchlist'] as Map)['watchwords'] as List), ['cafea', 'detergent']);

    // Delete account clears credentials + saved promotions + watchlist
    await authService.deleteAccount();
    expect(await authService.currentUser(), isNull);
    expect(await savedRepo.all(), isEmpty);
    expect(await watchlistRepo.load(), isNull);

    // Deleted account cannot sign back in without creating again
    await expectLater(
      authService.signInWithPassword(
        email: 'elena.pop@example.com',
        password: 'SecretPassword123!',
      ),
      throwsA(isA<AuthActionMessage>()),
    );
  });

  test('anti-abuse blocks disposable emails, weak passwords, rapid signups, and brute-force logins', () async {
    var fakeNow = DateTime.utc(2026, 11, 26, 10, 0);
    final guarded = AuthSessionService(
      client,
      db,
      forceLocalMode: true,
      now: () => fakeNow,
    );

    // Blocks disposable email
    await expectLater(
      guarded.createAccount(
        email: 'spammer@mailinator.com',
        password: 'StrongPassword123!',
        displayName: 'Spammer',
      ),
      throwsA(isA<AuthActionMessage>()),
    );

    // Blocks weak password
    await expectLater(
      guarded.createAccount(
        email: 'real@example.com',
        password: 'weakpassword',
        displayName: 'Real User',
      ),
      throwsA(isA<AuthActionMessage>()),
    );

    // First valid signup succeeds
    await guarded.createAccount(
      email: 'user1@example.com',
      password: 'StrongPassword123!',
      displayName: 'User One',
    );
    await guarded.signOut();

    // Immediate second signup is blocked by 60-second cooldown
    await expectLater(
      guarded.createAccount(
        email: 'user2@example.com',
        password: 'StrongPassword123!',
        displayName: 'User Two',
      ),
      throwsA(isA<AuthActionMessage>()),
    );

    // After 61s, signups 2 and 3 succeed, then 4th in 24h is blocked
    fakeNow = fakeNow.add(const Duration(seconds: 61));
    await guarded.createAccount(
      email: 'user2@example.com',
      password: 'StrongPassword123!',
      displayName: 'User Two',
    );
    fakeNow = fakeNow.add(const Duration(seconds: 61));
    await guarded.createAccount(
      email: 'user3@example.com',
      password: 'StrongPassword123!',
      displayName: 'User Three',
    );
    fakeNow = fakeNow.add(const Duration(seconds: 61));
    await expectLater(
      guarded.createAccount(
        email: 'user4@example.com',
        password: 'StrongPassword123!',
        displayName: 'User Four',
      ),
      throwsA(isA<AuthActionMessage>()),
    );

    // 5 failed sign-in attempts trigger 60s lockout even for the correct password
    await guarded.signOut();
    for (var i = 0; i < 5; i++) {
      await expectLater(
        guarded.signInWithPassword(
          email: 'user1@example.com',
          password: 'WrongPassword123!',
        ),
        throwsA(isA<AuthActionMessage>()),
      );
    }
    await expectLater(
      guarded.signInWithPassword(
        email: 'user1@example.com',
        password: 'StrongPassword123!',
      ),
      throwsA(
        isA<AuthActionMessage>().having(
          (e) => e.message,
          'message',
          contains('Too many failed sign-in attempts'),
        ),
      ),
    );
  });

  test('Firebase cloud auth enforces email verification before sign-in and supports delete', () async {
    var verified = false;
    var verificationEmailsSent = 0;
    var deleteCalled = false;

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith(':signUp')) {
        return http.Response(
          jsonEncode({
            'idToken': 'id-tok-1',
            'refreshToken': 'ref-tok-1',
            'expiresIn': '3600',
            'localId': 'fb-uid-1',
            'email': 'ion@example.com',
          }),
          200,
        );
      }
      if (path.endsWith(':update')) {
        return http.Response(jsonEncode({'displayName': 'Ion Popescu'}), 200);
      }
      if (path.endsWith(':sendOobCode')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['requestType'] == 'VERIFY_EMAIL') {
          verificationEmailsSent++;
        }
        return http.Response(jsonEncode({'email': 'ion@example.com'}), 200);
      }
      if (path.endsWith(':signInWithPassword')) {
        return http.Response(
          jsonEncode({
            'idToken': 'id-tok-2',
            'refreshToken': 'ref-tok-2',
            'expiresIn': '3600',
            'localId': 'fb-uid-1',
            'email': 'ion@example.com',
            'displayName': 'Ion Popescu',
          }),
          200,
        );
      }
      if (path.endsWith(':lookup')) {
        return http.Response(
          jsonEncode({
            'users': [
              {
                'localId': 'fb-uid-1',
                'email': 'ion@example.com',
                'displayName': 'Ion Popescu',
                'emailVerified': verified,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith(':delete')) {
        deleteCalled = true;
        return http.Response(jsonEncode({}), 200);
      }
      return http.Response(jsonEncode({'error': {'message': 'NOT_FOUND'}}), 404);
    });

    final cloudAuth = AuthSessionService(
      client,
      db,
      firebaseApiKeyOverride: 'test-firebase-api-key',
      httpClient: mockHttp,
    );
    expect(cloudAuth.isFirebaseCloudMode, isTrue);

    // Signup sends real verification email and refuses immediate session
    await expectLater(
      cloudAuth.createAccount(
        email: 'ion@example.com',
        password: 'StrongPassword123!',
        displayName: 'Ion Popescu',
      ),
      throwsA(
        isA<AuthActionMessage>().having(
          (e) => e.requiresEmailVerification,
          'requiresEmailVerification',
          isTrue,
        ),
      ),
    );
    expect(verificationEmailsSent, 1);
    expect(await cloudAuth.currentUser(), isNull);

    // Unverified sign-in is rejected
    await expectLater(
      cloudAuth.signInWithPassword(
        email: 'ion@example.com',
        password: 'StrongPassword123!',
      ),
      throwsA(
        isA<AuthActionMessage>().having(
          (e) => e.requiresEmailVerification,
          'requiresEmailVerification',
          isTrue,
        ),
      ),
    );

    // Once user clicks verification link, sign-in succeeds
    verified = true;
    final user = await cloudAuth.signInWithPassword(
      email: 'ion@example.com',
      password: 'StrongPassword123!',
    );
    expect(user.isCloudAuth, isTrue);
    expect(user.emailVerified, isTrue);
    expect(user.displayName, 'Ion Popescu');

    // Delete account calls Firebase :delete and clears local state
    await cloudAuth.deleteAccount();
    expect(deleteCalled, isTrue);
    expect(await cloudAuth.currentUser(), isNull);
  });

  test('local OTP sign-in issues 6-digit code and verifies user', () async {
    final code = await authService.sendOtp(email: 'otp.user@example.com');
    expect(code, isNotNull);
    expect(code!.length, 6);

    await expectLater(
      authService.verifyOtp(email: 'otp.user@example.com', code: '000000'),
      throwsA(isA<AuthActionMessage>()),
    );

    final verified = await authService.verifyOtp(
      email: 'otp.user@example.com',
      code: code,
    );
    expect(verified.email, 'otp.user@example.com');
  });

  testWidgets('AccountScreen creates account with strong password & human check, exports data, signs out, and signs back in',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseProvider.overrideWithValue(client),
          appDatabaseProvider.overrideWithValue(db),
          authSessionServiceProvider.overrideWithValue(authService),
        ],
        child: const MaterialApp(home: AccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Create account mode
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    // Parse the live human check math challenge from the rendered prompt
    final promptWidget = tester.widget<Text>(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data?.startsWith('Human check: What is ') ?? false),
      ),
    );
    final match = RegExp(r'What is (\d+) ([+−×]) (\d+)\?')
        .firstMatch(promptWidget.data!)!;
    final a = int.parse(match.group(1)!);
    final op = match.group(2)!;
    final b = int.parse(match.group(3)!);
    final answer = op == '+' ? a + b : (op == '−' ? a - b : a * b);

    await tester.enterText(
      find.widgetWithText(TextField, 'Full name'),
      'Andrei Ionescu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Email address'),
      'andrei@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Strong password (min 10 characters)'),
      'Parola1234!',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Confirm password'),
      'Parola1234!',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Your answer (number)'),
      '$answer',
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Andrei Ionescu'), findsOneWidget);
    expect(find.text('andrei@example.com'), findsOneWidget);

    // Export data opens JSON dialog
    await tester.tap(find.text('Export my data (JSON)'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your PromoMAPS data export (JSON)'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Sign out returns to Sign in view
    await tester.tap(find.text('Sign out'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);

    // Sign back in
    await tester.enterText(
      find.widgetWithText(TextField, 'Email address'),
      'andrei@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Parola1234!',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Andrei Ionescu'), findsOneWidget);
  });
}
