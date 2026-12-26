import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/data/repositories/push_registration_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('push registration reports missing Firebase without blocking app use',
      () async {
    final client = SupabaseClient('http://127.0.0.1:56321', 'test-key');
    final repository = PushRegistrationRepository(client, null);

    await expectLater(
      repository.requestAndRegister(),
      throwsA(
        isA<PushRegistrationException>().having(
          (error) => error.code,
          'code',
          'APP-012',
        ),
      ),
    );
    await client.dispose();
  });
}
