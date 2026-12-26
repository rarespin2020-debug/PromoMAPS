import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/guest_session_initializer.dart';

void main() {
  test('guest sign-in timeout is reported without blocking startup', () async {
    final pendingSignIn = Completer<void>();
    final errors = <String>[];

    await initializeGuestSession(
      signIn: () => pendingSignIn.future,
      onError: errors.add,
      timeout: const Duration(milliseconds: 5),
    );

    expect(errors, hasLength(1));
    expect(errors.single, startsWith('APP-015:'));
    pendingSignIn.complete();
  });

  test('successful guest sign-in does not report an error', () async {
    final errors = <String>[];

    await initializeGuestSession(
      signIn: () async {},
      onError: errors.add,
      timeout: const Duration(milliseconds: 5),
    );

    expect(errors, isEmpty);
  });
}
