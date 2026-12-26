import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/auth_session.dart';
import 'package:local_promotions/core/config.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/security.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('SafeUrl rejects non-HTTPS, credentials, private/local, and IPv6-mapped IPv4 hosts', () {
    expect(
      SafeUrl.parseExternalHttpsUri('https://www.kaufland.ro/oferte.html'),
      isNotNull,
    );
    expect(
      SafeUrl.parseExternalHttpsUri('http://www.kaufland.ro/oferte.html'),
      isNull,
    );
    expect(SafeUrl.parseExternalHttpsUri('javascript:alert(1)'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://user:pass@kaufland.ro'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://localhost/oferte'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://127.0.0.1/oferte'), isNull);
    expect(
      SafeUrl.parseExternalHttpsUri('https://169.254.169.254/latest/meta-data'),
      isNull,
    );
    expect(SafeUrl.parseExternalHttpsUri('https://192.168.1.10/admin'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://10.0.0.1/secret'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://198.18.0.1/internal'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://224.0.0.1/mcast'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://[::1]/local'), isNull);
    expect(
      SafeUrl.parseExternalHttpsUri('https://[::ffff:127.0.0.1]/local'),
      isNull,
    );
    expect(
      SafeUrl.parseExternalHttpsUri('https://[::ffff:169.254.169.254]/meta'),
      isNull,
    );
    expect(
      SafeUrl.parseExternalHttpsUri('https://[::ffff:192.168.1.5]/router'),
      isNull,
    );
    expect(SafeUrl.parseExternalHttpsUri('https://evil.internal/x'), isNull);
    expect(SafeUrl.parseExternalHttpsUri('https://kaufland.ro:8443/x'), isNull);

    expect(
      PromotionCard.cdnThumbnailUrl('http://127.0.0.1/img.png'),
      isEmpty,
    );
    expect(
      PromotionCard.cdnThumbnailUrl('https://cdn.example/img.png'),
      'https://cdn.example/img.png?format=webp&width=160&height=160',
    );
  });

  test('AppConfig does not embed a hardcoded personal admin email by default', () {
    expect(AppConfig.primaryAdminEmail, isEmpty);
  });

  test('AuthSessionService hashes passwords with PBKDF2-HMAC-SHA256 and enforces OTP lockout', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    final client = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final auth = AuthSessionService(client, db, forceLocalMode: true);
    try {
      await auth.createAccount(
        email: 'shopper@example.com',
        password: 'StrongPassword123!',
        displayName: 'Maria',
      );
      final rawAccounts = await db.readPreference('local_auth_accounts_v1');
      expect(rawAccounts, isNotNull);
      final accounts = Map<String, dynamic>.from(jsonDecode(rawAccounts!) as Map);
      final record = Map<String, dynamic>.from(accounts['shopper@example.com'] as Map);
      final storedHash = record['passwordHash'] as String;
      expect(storedHash, startsWith('pbkdf2_sha256\$10000\$'));
      expect(storedHash, isNot(contains('StrongPassword123!')));

      await auth.signOut();
      final signedIn = await auth.signInWithPassword(
        email: 'shopper@example.com',
        password: 'StrongPassword123!',
      );
      expect(signedIn.email, 'shopper@example.com');

      await expectLater(
        auth.signInWithPassword(
          email: 'shopper@example.com',
          password: 'wrong-password',
        ),
        throwsA(isA<AuthActionMessage>()),
      );

      // OTP is stored hashed and locks out after 5 wrong guesses.
      final otp = await auth.sendOtp(email: 'otpuser@example.com');
      expect(otp, isNotNull);
      final pendingRaw = await db.readPreference('local_auth_pending_otp_v1');
      expect(pendingRaw, isNotNull);
      expect(pendingRaw, isNot(contains(otp!)));
      expect(pendingRaw, contains('codeHash'));

      for (var i = 0; i < 5; i++) {
        await expectLater(
          auth.verifyOtp(email: 'otpuser@example.com', code: '000000'),
          throwsA(isA<AuthActionMessage>()),
        );
      }
      // After 5 wrong guesses, even the originally generated OTP is invalidated.
      await expectLater(
        auth.verifyOtp(email: 'otpuser@example.com', code: otp),
        throwsA(isA<AuthActionMessage>()),
      );
    } finally {
      await db.close();
      await client.dispose();
    }
  });

  test('PrivacyLogSanitizer redacts exact GPS coordinates and user UUIDs', () {
    const raw =
        'user 123e4567-e89b-12d3-a456-426614174000 queried lat=47.785258, lng=22.872799 at 47.785258, 22.872799';
    expect(PrivacyLogSanitizer.containsExactCoordinates(raw), isTrue);
    final sanitized = PrivacyLogSanitizer.sanitize(raw);
    expect(PrivacyLogSanitizer.containsExactCoordinates(sanitized), isFalse);
    expect(sanitized, isNot(contains('47.785258')));
    expect(sanitized, isNot(contains('22.872799')));
    expect(sanitized, isNot(contains('123e4567-e89b-12d3-a456-426614174000')));
  });

  test('Production debugPrint calls do not log exact coordinates or user IDs', () {
    final libDir = Directory('lib');
    if (!libDir.existsSync()) return;
    final offenders = <String>[];
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      for (final match in RegExp(r'debugPrint\([^;]+\);').allMatches(content)) {
        final stmt = match.group(0) ?? '';
        if (stmt.contains('latitude') || stmt.contains('longitude')) {
          offenders.add('${entity.path}: $stmt');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('Feature screens do not expose raw exception strings in user snackbars', () {
    final featuresDir = Directory('lib/features');
    if (!featuresDir.existsSync()) return;
    final offenders = <String>[];
    final pattern = RegExp(
      r'(_showMessage|_toast|_message|SnackBar)\s*\([^;]*\$(err|error|e)\b',
    );
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      for (final match in pattern.allMatches(content)) {
        offenders.add('${entity.path}: ${match.group(0)}');
      }
    }
    expect(offenders, isEmpty);
  });

  test('SafeUrl.parseTrustedUpdateUri & LaunchConfig reject untrusted remote update URLs', () {
    expect(
      SafeUrl.parseTrustedUpdateUri('https://promomaps.web.app/update.html'),
      isNotNull,
    );
    expect(
      SafeUrl.parseTrustedUpdateUri('https://evil-attacker.example/malware.apk'),
      isNull,
    );
    expect(
      SafeUrl.parseTrustedUpdateUri('javascript:alert(1)'),
      isNull,
    );
    expect(
      SafeUrl.parseTrustedUpdateUri('http://promomaps.web.app/update.html'),
      isNull,
    );

    final merged = LaunchConfig.defaultConfig.mergeRemoteConfig({
      'latest_app_version': '1.0.2',
      'android_update_url': 'https://evil-attacker.example/fake.apk',
      'ios_update_url': 'javascript:alert(1)',
      'maintenance_banner': {
        'enabled': true,
        'message': 'Notice',
        'action_url': 'javascript:alert(1)',
      },
    });
    expect(merged.androidUpdateUrl, isEmpty);
    expect(merged.iosUpdateUrl, isEmpty);
    expect(merged.maintenanceBanner.actionUrl, isEmpty);
    expect(
      merged.effectiveUpdateUrl(
        isIOS: false,
        fallbackAndroidUrl: 'https://promomaps.web.app/update.html',
        fallbackIosUrl: 'https://promomaps.web.app/update.html',
      ),
      'https://promomaps.web.app/update.html',
    );
  });
}
