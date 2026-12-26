import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/features/merchant/merchant_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('merchant application requires a registered account',
      (tester) async {
    final client = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [supabaseProvider.overrideWithValue(client)],
        child: const MaterialApp(home: MerchantScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('For local stores'), findsOneWidget);
    expect(
      find.text(
        'Sign in with email to register your store and submit promotions.',
      ),
      findsOneWidget,
    );
    expect(find.text('Sign in with email'), findsOneWidget);
  });
}
