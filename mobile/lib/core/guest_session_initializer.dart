import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> initializeGuestSession({
  required Future<void> Function() signIn,
  required void Function(String message) onError,
  Duration timeout = const Duration(seconds: 8),
}) async {
  try {
    await signIn().timeout(timeout);
  } on AuthException catch (error) {
    onError('APP-002: anonymous sign-in failed (${error.statusCode})');
  } on Exception catch (error) {
    onError('APP-015: backend unavailable during guest sign-in '
        '(${error.runtimeType})');
  }
}
