import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../data/local/app_database.dart';
import 'config.dart';

class AppUser {
  const AppUser({
    required this.id,
    this.email,
    this.displayName,
    required this.isRemote,
    this.isCloudAuth = false,
    this.emailVerified = false,
    this.isAnonymous = false,
  });

  final String id;
  final String? email;
  final String? displayName;

  /// True only when backed by a live Supabase Postgres session.
  final bool isRemote;

  /// True when authenticated online via Firebase Cloud Auth or Supabase.
  final bool isCloudAuth;
  final bool emailVerified;
  final bool isAnonymous;

  factory AppUser.fromSupabase(User user) {
    final fullName = user.userMetadata?['full_name'];
    return AppUser(
      id: user.id,
      email: user.email,
      displayName: fullName is String && fullName.trim().isNotEmpty
          ? fullName.trim()
          : null,
      isRemote: true,
      isCloudAuth: !user.isAnonymous,
      emailVerified: user.emailConfirmedAt != null,
      isAnonymous: user.isAnonymous,
    );
  }
}

class AuthActionMessage implements Exception {
  const AuthActionMessage(this.message, {this.requiresEmailVerification = false});
  final String message;
  final bool requiresEmailVerification;

  @override
  String toString() => message;
}

class PasswordStrengthStatus {
  const PasswordStrengthStatus({
    required this.hasMinLength,
    required this.hasUppercase,
    required this.hasLowercase,
    required this.hasDigit,
    required this.hasSpecial,
  });

  final bool hasMinLength;
  final bool hasUppercase;
  final bool hasLowercase;
  final bool hasDigit;
  final bool hasSpecial;

  bool get isValid =>
      hasMinLength && hasUppercase && hasLowercase && hasDigit && hasSpecial;
}

class AuthSessionService {
  AuthSessionService(
    this._client,
    this._db, {
    bool? forceLocalMode,
    String? firebaseApiKeyOverride,
    http.Client? httpClient,
    DateTime Function()? now,
  })  : _forceLocalMode = forceLocalMode,
        _firebaseApiKeyOverride = firebaseApiKeyOverride,
        _httpClient = httpClient ?? _sharedHttpClient,
        _now = now ?? (() => DateTime.now().toUtc());

  static final http.Client _sharedHttpClient = http.Client();

  static const _accountsKey = 'local_auth_accounts_v1';
  static const _currentKey = 'local_auth_current_v1';
  static const _pendingOtpKey = 'local_auth_pending_otp_v1';
  static const _signupLogKey = 'auth_signup_timestamps_v1';
  static const _loginFailuresKey = 'auth_login_failures_v1';
  static const localWatchlistPrefix = 'local_watchlist:';
  static const localSavedStoresPrefix = 'local_saved_stores:';
  static const localMerchantAppPrefix = 'local_merchant_app:';
  static const localMerchantOffersPrefix = 'local_merchant_offers:';
  static const localReportsKey = 'local_moderation_reports_v1';
  static const int _pbkdf2Iterations = 10000;
  static const int _maxOtpAttempts = 5;
  static const int _maxSignupsPer24h = 3;
  static const Duration _signupCooldown = Duration(seconds: 60);
  static const int _maxLoginFailures = 5;
  static const Duration _loginLockout = Duration(seconds: 60);

  static const Set<String> _disposableDomains = {
    'mailinator.com',
    'guerrillamail.com',
    'guerrillamailblock.com',
    'tempmail.com',
    'temp-mail.org',
    '10minutemail.com',
    'yopmail.com',
    'trashmail.com',
    'trashmail.de',
    'sharklasers.com',
    'throwawaymail.com',
    'getnada.com',
    'dispostable.com',
    'maildrop.cc',
    'fakeinbox.com',
    'mohmal.com',
    'emailondeck.com',
    'mintemail.com',
    'mailnesia.com',
    'mytemp.email',
    'tempmailo.com',
    'burnermail.io',
    'mailcatch.com',
    'inboxbear.com',
    'getairmail.com',
    'crazymailing.com',
    'grr.la',
    'spam4.me',
    'bccto.me',
    'tempail.com',
  };

  final SupabaseClient _client;
  final AppDatabase _db;
  final bool? _forceLocalMode;
  final String? _firebaseApiKeyOverride;
  final http.Client _httpClient;
  final DateTime Function() _now;
  String? _pendingVerificationIdToken;

  String get _firebaseApiKey =>
      (_firebaseApiKeyOverride ?? AppConfig.firebaseWebApiKey).trim();

  bool get isFirebaseCloudMode {
    if (_forceLocalMode == true) return false;
    return !AppConfig.hasRemoteBackend && _firebaseApiKey.isNotEmpty;
  }

  bool get isLocalMode {
    if (_forceLocalMode != null) return _forceLocalMode;
    return !AppConfig.hasRemoteBackend && !isFirebaseCloudMode;
  }

  bool get hasPendingVerificationToken =>
      _pendingVerificationIdToken != null &&
      _pendingVerificationIdToken!.isNotEmpty;

  static PasswordStrengthStatus evaluatePassword(String password) =>
      PasswordStrengthStatus(
        hasMinLength: password.length >= 10,
        hasUppercase: RegExp(r'[A-Z]').hasMatch(password),
        hasLowercase: RegExp(r'[a-z]').hasMatch(password),
        hasDigit: RegExp(r'[0-9]').hasMatch(password),
        hasSpecial: RegExp(r'[^A-Za-z0-9\s]').hasMatch(password),
      );

  static bool isDisposableEmail(String email) {
    final normalized = _normalizeEmail(email);
    final atIndex = normalized.indexOf('@');
    if (atIndex < 0 || atIndex == normalized.length - 1) return false;
    final domain = normalized.substring(atIndex + 1).trim();
    if (_disposableDomains.contains(domain)) return true;
    final parts = domain.split('.');
    if (parts.length > 2) {
      final root = '${parts[parts.length - 2]}.${parts.last}';
      if (_disposableDomains.contains(root)) return true;
    }
    return false;
  }

  Future<AppUser?> currentUser() async {
    final remote = _client.auth.currentUser;
    if (remote != null && !remote.isAnonymous) {
      return AppUser.fromSupabase(remote);
    }
    final raw = await _db.readPreference(_currentKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final id = decoded['id'] as String?;
      final email = decoded['email'] as String?;
      if (id == null || id.isEmpty || email == null || email.isEmpty) {
        return null;
      }
      final isCloud = decoded['provider'] == 'firebase';
      return AppUser(
        id: id,
        email: email,
        displayName: decoded['displayName'] as String?,
        isRemote: false,
        isCloudAuth: isCloud,
        emailVerified: (decoded['emailVerified'] as bool?) ?? !isCloud,
      );
    } on Exception {
      return null;
    }
  }

  Future<AppUser> createAccount({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final normalized = _normalizeEmail(email);
    _validateEmail(normalized);
    if (isDisposableEmail(normalized)) {
      throw const AuthActionMessage(
        'Temporary or disposable email addresses are not allowed. Use your real email address.',
      );
    }
    if (!evaluatePassword(password).isValid) {
      throw const AuthActionMessage(
        'Password must be at least 10 characters and include uppercase, lowercase, a number, and a symbol.',
      );
    }
    final cleanName = displayName?.trim();
    final effectiveName =
        (cleanName == null || cleanName.isEmpty) ? null : cleanName;

    await _enforceSignupRateLimit();

    if (isFirebaseCloudMode) {
      final created = await _firebasePost('signUp', {
        'email': normalized,
        'password': password,
        'returnSecureToken': true,
      });
      final idToken = created['idToken'] as String? ?? '';
      if (effectiveName != null && idToken.isNotEmpty) {
        await _firebasePost('update', {
          'idToken': idToken,
          'displayName': effectiveName,
          'returnSecureToken': false,
        });
      }
      if (idToken.isNotEmpty) {
        await _firebasePost('sendOobCode', {
          'requestType': 'VERIFY_EMAIL',
          'idToken': idToken,
        });
        _pendingVerificationIdToken = idToken;
      }
      await _recordSignupAttempt();
      throw AuthActionMessage(
        'Account created! We sent a verification link to $normalized. '
        'Click the link in your email (check Spam too), then sign in.',
        requiresEmailVerification: true,
      );
    }

    if (!isLocalMode) {
      final response = await _client.auth.signUp(
        email: normalized,
        password: password,
        data: {if (effectiveName != null) 'full_name': effectiveName},
      );
      await _recordSignupAttempt();
      final user = response.user;
      if (user == null || response.session == null) {
        throw const AuthActionMessage(
          'Account created. Check your email inbox to confirm, then sign in.',
          requiresEmailVerification: true,
        );
      }
      return AppUser.fromSupabase(user);
    }

    final accounts = await _readAccounts();
    if (accounts.containsKey(normalized)) {
      throw const AuthActionMessage(
        'An account with this email already exists. Switch to Sign in.',
      );
    }
    final id = const Uuid().v4();
    final salt = _randomHex(16);
    final hash = _hashPassword(password, salt);
    final record = <String, dynamic>{
      'id': id,
      'email': normalized,
      'displayName': effectiveName,
      'salt': salt,
      'passwordHash': hash,
      'createdAt': _now().toIso8601String(),
    };
    accounts[normalized] = record;
    await _db.writePreference(_accountsKey, jsonEncode(accounts));
    await _recordSignupAttempt();
    final appUser = AppUser(
      id: id,
      email: normalized,
      displayName: effectiveName,
      isRemote: false,
      emailVerified: true,
    );
    await _writeCurrentLocalUser(appUser);
    return appUser;
  }

  Future<AppUser> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final normalized = _normalizeEmail(email);
    _validateEmail(normalized);
    if (password.isEmpty) {
      throw const AuthActionMessage('Enter your password.');
    }
    await _enforceLoginLockout();

    if (isFirebaseCloudMode) {
      try {
        final signedIn = await _firebasePost('signInWithPassword', {
          'email': normalized,
          'password': password,
          'returnSecureToken': true,
        });
        final idToken = signedIn['idToken'] as String? ?? '';
        final refreshToken = signedIn['refreshToken'] as String? ?? '';
        final expiresInSec =
            int.tryParse('${signedIn['expiresIn'] ?? '3600'}') ?? 3600;
        final lookup = await _firebasePost('lookup', {'idToken': idToken});
        final users = lookup['users'] as List<dynamic>? ?? const [];
        final userInfo = users.isNotEmpty
            ? Map<String, dynamic>.from(users.first as Map)
            : const <String, dynamic>{};
        final verified = userInfo['emailVerified'] == true;
        if (!verified) {
          _pendingVerificationIdToken = idToken;
          throw const AuthActionMessage(
            'Your email is not verified yet. Open the verification link in your inbox, or tap "Resend verification email".',
            requiresEmailVerification: true,
          );
        }
        await _clearLoginFailures();
        _pendingVerificationIdToken = null;
        final appUser = AppUser(
          id: (signedIn['localId'] as String?) ?? const Uuid().v4(),
          email: normalized,
          displayName: (userInfo['displayName'] as String?) ??
              (signedIn['displayName'] as String?),
          isRemote: false,
          isCloudAuth: true,
          emailVerified: true,
        );
        await _writeCurrentCloudUser(
          appUser,
          idToken: idToken,
          refreshToken: refreshToken,
          expiresAt: _now().add(Duration(seconds: expiresInSec)),
        );
        return appUser;
      } on AuthActionMessage {
        rethrow;
      } on Exception {
        await _recordLoginFailure();
        rethrow;
      }
    }

    if (!isLocalMode) {
      try {
        final response = await _client.auth.signInWithPassword(
          email: normalized,
          password: password,
        );
        final user = response.user;
        if (user == null) {
          await _recordLoginFailure();
          throw const AuthActionMessage(
            'Could not sign in with those details.',
          );
        }
        await _clearLoginFailures();
        return AppUser.fromSupabase(user);
      } on AuthActionMessage {
        rethrow;
      } on Exception {
        await _recordLoginFailure();
        rethrow;
      }
    }

    final accounts = await _readAccounts();
    final rawRecord = accounts[normalized];
    if (rawRecord == null) {
      await _recordLoginFailure();
      throw AuthActionMessage(
        'No account found for $normalized. Switch to Create account to register.',
      );
    }
    final record = Map<String, dynamic>.from(rawRecord as Map);
    final storedHash = record['passwordHash'] as String? ?? '';
    final salt = record['salt'] as String? ?? '';
    if (storedHash.isEmpty) {
      throw const AuthActionMessage(
        'This account uses email verification code login. Use the Email Code tab.',
      );
    }
    if (!_verifyPassword(password, salt, storedHash)) {
      await _recordLoginFailure();
      throw const AuthActionMessage('Incorrect password. Please try again.');
    }
    await _clearLoginFailures();
    // Transparently upgrade any legacy single-round SHA-256 hashes to PBKDF2-HMAC-SHA256.
    if (!storedHash.startsWith('pbkdf2_sha256\$')) {
      final upgradedSalt = salt.isEmpty ? _randomHex(16) : salt;
      record['salt'] = upgradedSalt;
      record['passwordHash'] = _hashPassword(password, upgradedSalt);
      accounts[normalized] = record;
      await _db.writePreference(_accountsKey, jsonEncode(accounts));
    }
    final appUser = AppUser(
      id: record['id'] as String,
      email: normalized,
      displayName: record['displayName'] as String?,
      isRemote: false,
      emailVerified: true,
    );
    await _writeCurrentLocalUser(appUser);
    return appUser;
  }

  Future<void> resendVerificationEmail() async {
    if (!isFirebaseCloudMode) {
      throw const AuthActionMessage(
        'Email verification is only required for cloud accounts.',
      );
    }
    final token = _pendingVerificationIdToken;
    if (token == null || token.isEmpty) {
      throw const AuthActionMessage(
        'Try signing in first so we can resend your verification email.',
      );
    }
    await _firebasePost('sendOobCode', {
      'requestType': 'VERIFY_EMAIL',
      'idToken': token,
    });
  }

  Future<void> sendPasswordResetEmail({required String email}) async {
    final normalized = _normalizeEmail(email);
    _validateEmail(normalized);
    if (isFirebaseCloudMode) {
      await _firebasePost('sendOobCode', {
        'requestType': 'PASSWORD_RESET',
        'email': normalized,
      });
      return;
    }
    if (!isLocalMode) {
      await _client.auth.resetPasswordForEmail(normalized);
      return;
    }
    throw const AuthActionMessage(
      'Password reset emails are available only when connected to online accounts.',
    );
  }

  /// Sends an email OTP code. Returns a 6-digit verification code when running
  /// in local account mode so sign-in can complete without an external SMTP relay.
  Future<String?> sendOtp({required String email}) async {
    final normalized = _normalizeEmail(email);
    _validateEmail(normalized);

    if (isFirebaseCloudMode) {
      throw const AuthActionMessage(
        'Online accounts use verified email & password sign-in.',
      );
    }

    if (!isLocalMode) {
      await _client.auth.signInWithOtp(
        email: normalized,
        emailRedirectTo: AppConfig.publicWebBaseUrl.isEmpty
            ? null
            : AppConfig.publicWebBaseUrl,
      );
      return null;
    }

    final rng = Random.secure();
    final code = (100000 + rng.nextInt(900000)).toString();
    final otpSalt = _randomHex(16);
    final codeHash = _sha256Hex('$otpSalt:$code');
    await _db.writePreference(
      _pendingOtpKey,
      jsonEncode({
        'email': normalized,
        'salt': otpSalt,
        'codeHash': codeHash,
        'attempts': 0,
        'expiresAt': _now().add(const Duration(minutes: 15)).toIso8601String(),
      }),
    );
    return code;
  }

  Future<AppUser> verifyOtp({
    required String email,
    required String code,
  }) async {
    final normalized = _normalizeEmail(email);
    _validateEmail(normalized);
    final trimmedCode = code.trim();
    if (trimmedCode.length < 6) {
      throw const AuthActionMessage('Enter the 6-digit verification code.');
    }

    if (isFirebaseCloudMode) {
      throw const AuthActionMessage(
        'Online accounts use verified email & password sign-in.',
      );
    }

    if (!isLocalMode) {
      final response = await _client.auth.verifyOTP(
        email: normalized,
        token: trimmedCode,
        type: OtpType.email,
      );
      final user = response.user;
      if (user == null) {
        throw const AuthActionMessage('Verification failed.');
      }
      return AppUser.fromSupabase(user);
    }

    final pendingRaw = await _db.readPreference(_pendingOtpKey);
    if (pendingRaw == null || pendingRaw.isEmpty) {
      throw const AuthActionMessage('Send a verification code first.');
    }
    final pending = Map<String, dynamic>.from(jsonDecode(pendingRaw) as Map);
    final expiresAt = DateTime.tryParse(pending['expiresAt'] as String? ?? '');
    final attempts = (pending['attempts'] as num?)?.toInt() ?? 0;
    if (expiresAt == null || _now().isAfter(expiresAt)) {
      await _db.writePreference(_pendingOtpKey, '');
      throw const AuthActionMessage(
        'Verification code has expired. Send a new code.',
      );
    }
    if (attempts >= _maxOtpAttempts) {
      await _db.writePreference(_pendingOtpKey, '');
      throw const AuthActionMessage(
        'Too many incorrect attempts. Request a new verification code.',
      );
    }
    final otpSalt = pending['salt'] as String? ?? '';
    final storedHash = pending['codeHash'] as String? ?? '';
    final legacyPlain = pending['code'] as String? ?? '';
    final codeMatches = storedHash.isNotEmpty
        ? _constantTimeEquals(storedHash, _sha256Hex('$otpSalt:$trimmedCode'))
        : (legacyPlain.isNotEmpty &&
            _constantTimeEquals(legacyPlain, trimmedCode));
    if (pending['email'] != normalized || !codeMatches) {
      final nextAttempts = attempts + 1;
      if (nextAttempts >= _maxOtpAttempts) {
        await _db.writePreference(_pendingOtpKey, '');
        throw const AuthActionMessage(
          'Too many incorrect attempts. Request a new verification code.',
        );
      }
      pending['attempts'] = nextAttempts;
      await _db.writePreference(_pendingOtpKey, jsonEncode(pending));
      throw const AuthActionMessage(
        'Verification code is invalid or expired. Send a new code.',
      );
    }

    final accounts = await _readAccounts();
    final existing = accounts[normalized] as Map?;
    late final AppUser appUser;
    if (existing != null) {
      final record = Map<String, dynamic>.from(existing);
      appUser = AppUser(
        id: record['id'] as String,
        email: normalized,
        displayName: record['displayName'] as String?,
        isRemote: false,
        emailVerified: true,
      );
    } else {
      final id = const Uuid().v4();
      accounts[normalized] = {
        'id': id,
        'email': normalized,
        'displayName': null,
        'salt': '',
        'passwordHash': '',
        'createdAt': _now().toIso8601String(),
      };
      await _db.writePreference(_accountsKey, jsonEncode(accounts));
      appUser = AppUser(
        id: id,
        email: normalized,
        isRemote: false,
        emailVerified: true,
      );
    }
    await _db.writePreference(_pendingOtpKey, '');
    await _writeCurrentLocalUser(appUser);
    return appUser;
  }

  Future<AppUser?> updateDisplayName(String displayName) async {
    final user = await currentUser();
    if (user == null) return null;
    final clean = displayName.trim();
    final effective = clean.isEmpty ? null : clean;

    if (user.isRemote) {
      final response = await _client.auth.updateUser(
        UserAttributes(data: {'full_name': effective}),
      );
      final updated = response.user;
      return updated == null ? user : AppUser.fromSupabase(updated);
    }

    if (user.isCloudAuth && isFirebaseCloudMode) {
      final token = await _ensureFreshFirebaseToken();
      if (token != null) {
        await _firebasePost('update', {
          'idToken': token,
          'displayName': effective ?? '',
          'returnSecureToken': false,
        });
      }
      final raw = await _db.readPreference(_currentKey);
      if (raw != null && raw.isNotEmpty) {
        final session = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        session['displayName'] = effective;
        await _db.writePreference(_currentKey, jsonEncode(session));
      }
      return AppUser(
        id: user.id,
        email: user.email,
        displayName: effective,
        isRemote: false,
        isCloudAuth: true,
        emailVerified: user.emailVerified,
      );
    }

    final email = user.email;
    if (email != null) {
      final accounts = await _readAccounts();
      final existing = accounts[email];
      if (existing is Map) {
        final updatedRecord = Map<String, dynamic>.from(existing)
          ..['displayName'] = effective;
        accounts[email] = updatedRecord;
        await _db.writePreference(_accountsKey, jsonEncode(accounts));
      }
    }
    final updated = AppUser(
      id: user.id,
      email: user.email,
      displayName: effective,
      isRemote: false,
      emailVerified: true,
    );
    await _writeCurrentLocalUser(updated);
    return updated;
  }

  Future<void> signOut() async {
    _pendingVerificationIdToken = null;
    await _db.writePreference(_currentKey, '');
    await _db.writePreference(_pendingOtpKey, '');
    try {
      await _client.auth.signOut();
    } on Exception {
      // Offline / no active Supabase session.
    }
  }

  Future<Map<String, dynamic>> exportUserData() async {
    final user = await currentUser();
    if (user == null) {
      throw const AuthActionMessage('Sign in first to export your data.');
    }
    if (user.isRemote && !isLocalMode) {
      try {
        final raw = await _client.rpc('export_my_data');
        if (raw is Map) {
          return Map<String, dynamic>.from(raw);
        }
      } on Exception {
        // Fall through to local snapshot if RPC unreachable.
      }
    }
    final watchlistRaw =
        await _db.readPreference('$localWatchlistPrefix${user.id}');
    final storesRaw =
        await _db.readPreference('$localSavedStoresPrefix${user.id}');
    final reportsRaw = await _db.readPreference(localReportsKey);
    final prefs = await _db.select(_db.localPreferences).get();
    final savedPromotions = <Map<String, dynamic>>[];
    for (final pref in prefs) {
      if (pref.key.startsWith('saved-promotion:')) {
        try {
          savedPromotions.add(
            Map<String, dynamic>.from(jsonDecode(pref.value) as Map),
          );
        } on Exception {
          savedPromotions
              .add({'id': pref.key.substring('saved-promotion:'.length)});
        }
      }
    }
    return {
      'exported_at': _now().toIso8601String(),
      'mode': user.isRemote
          ? 'supabase'
          : (user.isCloudAuth ? 'firebase_cloud' : 'local_account'),
      'user': {
        'id': user.id,
        'email': user.email,
        'display_name': user.displayName,
        'email_verified': user.emailVerified,
      },
      'saved_promotions': savedPromotions,
      'watchlist': watchlistRaw != null && watchlistRaw.isNotEmpty
          ? jsonDecode(watchlistRaw)
          : null,
      'saved_store_ids': storesRaw != null && storesRaw.isNotEmpty
          ? jsonDecode(storesRaw)
          : <String>[],
      'submitted_reports': reportsRaw != null && reportsRaw.isNotEmpty
          ? jsonDecode(reportsRaw)
          : <Object?>[],
    };
  }

  Future<void> deleteAccount() async {
    final user = await currentUser();
    if (user == null) return;

    if (user.isRemote && !isLocalMode) {
      await _client.rpc('delete_my_account');
    } else if (user.isCloudAuth && isFirebaseCloudMode) {
      final token = await _ensureFreshFirebaseToken();
      if (token != null) {
        await _firebasePost('delete', {'idToken': token});
      }
    }

    if (user.email != null) {
      final accounts = await _readAccounts();
      accounts.remove(_normalizeEmail(user.email!));
      await _db.writePreference(_accountsKey, jsonEncode(accounts));
    }
    _pendingVerificationIdToken = null;
    await _db.writePreference(_currentKey, '');
    await _db.writePreference(_pendingOtpKey, '');
    await _db.writePreference('$localWatchlistPrefix${user.id}', '');
    await _db.writePreference('$localSavedStoresPrefix${user.id}', '');
    await _db.writePreference('$localMerchantAppPrefix${user.id}', '');
    await _db.writePreference('$localMerchantOffersPrefix${user.id}', '');
    await _db.clearUserSessionData();
    try {
      await _client.auth.signOut();
    } on Exception {
      // Ignore if offline or unauthenticated remotely.
    }
  }

  Future<Map<String, dynamic>> _firebasePost(
    String endpoint,
    Map<String, Object?> payload,
  ) async {
    final uri = Uri.https(
      'identitytoolkit.googleapis.com',
      '/v1/accounts:$endpoint',
      {'key': _firebaseApiKey},
    );
    final response = await _httpClient
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 12));
    Map<String, dynamic> decoded = const {};
    try {
      final parsed = jsonDecode(response.body);
      if (parsed is Map) decoded = Map<String, dynamic>.from(parsed);
    } on Object {
      // Keep empty map.
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errObj = decoded['error'];
      final code =
          errObj is Map ? '${errObj['message'] ?? ''}' : 'AUTH_ERROR';
      throw AuthActionMessage(_mapFirebaseError(code));
    }
    return decoded;
  }

  Future<String?> _ensureFreshFirebaseToken() async {
    final raw = await _db.readPreference(_currentKey);
    if (raw == null || raw.isEmpty) return null;
    final session = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final idToken = session['idToken'] as String?;
    final refreshToken = session['refreshToken'] as String?;
    final expiresAt = DateTime.tryParse(session['expiresAt'] as String? ?? '');
    if (idToken != null &&
        idToken.isNotEmpty &&
        expiresAt != null &&
        _now().isBefore(expiresAt.subtract(const Duration(minutes: 1)))) {
      return idToken;
    }
    if (refreshToken == null || refreshToken.isEmpty) return idToken;
    final uri = Uri.https(
      'securetoken.googleapis.com',
      '/v1/token',
      {'key': _firebaseApiKey},
    );
    final response = await _httpClient
        .post(
          uri,
          headers: const {
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body:
              'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(refreshToken)}',
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return idToken;
    final data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    final nextId = data['id_token'] as String? ?? idToken;
    final nextRefresh = data['refresh_token'] as String? ?? refreshToken;
    final expiresSec = int.tryParse('${data['expires_in'] ?? '3600'}') ?? 3600;
    session['idToken'] = nextId;
    session['refreshToken'] = nextRefresh;
    session['expiresAt'] =
        _now().add(Duration(seconds: expiresSec)).toIso8601String();
    await _db.writePreference(_currentKey, jsonEncode(session));
    return nextId;
  }

  static String _mapFirebaseError(String code) {
    final upper = code.toUpperCase();
    if (upper.contains('EMAIL_EXISTS')) {
      return 'An account with this email already exists. Switch to Sign in.';
    }
    if (upper.contains('INVALID_LOGIN_CREDENTIALS') ||
        upper.contains('EMAIL_NOT_FOUND') ||
        upper.contains('INVALID_PASSWORD')) {
      return 'Incorrect email or password.';
    }
    if (upper.contains('TOO_MANY_ATTEMPTS_TRY_LATER')) {
      return 'Too many attempts. Wait a moment and try again.';
    }
    if (upper.contains('USER_DISABLED')) {
      return 'This account has been disabled.';
    }
    if (upper.contains('INVALID_EMAIL')) {
      return 'Enter a valid email address.';
    }
    if (upper.contains('WEAK_PASSWORD')) {
      return 'Password is too weak. Choose a stronger password.';
    }
    if (upper.contains('CREDENTIAL_TOO_OLD_LOGIN_AGAIN')) {
      return 'Please sign out and sign in again before deleting your account.';
    }
    return 'Authentication could not be completed. Check your connection and try again.';
  }

  Future<void> _enforceSignupRateLimit() async {
    final nowMs = _now().millisecondsSinceEpoch;
    final timestamps = await _readSignupTimestamps(nowMs);
    if (timestamps.isNotEmpty) {
      final elapsedMs = nowMs - timestamps.last;
      if (elapsedMs < _signupCooldown.inMilliseconds) {
        final waitSec =
            ((_signupCooldown.inMilliseconds - elapsedMs) / 1000).ceil();
        throw AuthActionMessage(
          'Please wait $waitSec seconds before creating another account.',
        );
      }
    }
    if (timestamps.length >= _maxSignupsPer24h) {
      throw const AuthActionMessage(
        'Daily limit reached (max 3 new accounts per 24 hours on this device).',
      );
    }
  }

  Future<void> _recordSignupAttempt() async {
    final nowMs = _now().millisecondsSinceEpoch;
    final timestamps = await _readSignupTimestamps(nowMs)..add(nowMs);
    await _db.writePreference(_signupLogKey, jsonEncode(timestamps));
  }

  Future<List<int>> _readSignupTimestamps(int nowMs) async {
    final raw = await _db.readPreference(_signupLogKey);
    if (raw == null || raw.isEmpty) return <int>[];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => (e as num).toInt())
          .where((ts) => nowMs - ts < const Duration(hours: 24).inMilliseconds)
          .toList();
    } on Exception {
      return <int>[];
    }
  }

  Future<void> _enforceLoginLockout() async {
    final raw = await _db.readPreference(_loginFailuresKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final state = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lockedUntil = (state['lockedUntil'] as num?)?.toInt() ?? 0;
      final nowMs = _now().millisecondsSinceEpoch;
      if (lockedUntil > nowMs) {
        final waitSec = ((lockedUntil - nowMs) / 1000).ceil();
        throw AuthActionMessage(
          'Too many failed sign-in attempts. Try again in $waitSec seconds.',
        );
      }
    } on AuthActionMessage {
      rethrow;
    } on Exception {
      // Ignore corrupt state.
    }
  }

  Future<void> _recordLoginFailure() async {
    var count = 0;
    final raw = await _db.readPreference(_loginFailuresKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final state = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        count = (state['count'] as num?)?.toInt() ?? 0;
      } on Exception {
        count = 0;
      }
    }
    count += 1;
    var lockedUntil = 0;
    if (count >= _maxLoginFailures) {
      lockedUntil = _now().millisecondsSinceEpoch + _loginLockout.inMilliseconds;
      count = 0;
    }
    await _db.writePreference(
      _loginFailuresKey,
      jsonEncode({'count': count, 'lockedUntil': lockedUntil}),
    );
  }

  Future<void> _clearLoginFailures() =>
      _db.writePreference(_loginFailuresKey, '');

  Future<Map<String, dynamic>> _readAccounts() async {
    final raw = await _db.readPreference(_accountsKey);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } on Exception {
      return <String, dynamic>{};
    }
  }

  Future<void> _writeCurrentLocalUser(AppUser user) => _db.writePreference(
        _currentKey,
        jsonEncode({
          'id': user.id,
          'email': user.email,
          'displayName': user.displayName,
          'provider': 'local',
          'emailVerified': true,
        }),
      );

  Future<void> _writeCurrentCloudUser(
    AppUser user, {
    required String idToken,
    required String refreshToken,
    required DateTime expiresAt,
  }) =>
      _db.writePreference(
        _currentKey,
        jsonEncode({
          'id': user.id,
          'email': user.email,
          'displayName': user.displayName,
          'provider': 'firebase',
          'emailVerified': user.emailVerified,
          'idToken': idToken,
          'refreshToken': refreshToken,
          'expiresAt': expiresAt.toIso8601String(),
        }),
      );

  static String _normalizeEmail(String email) => email.trim().toLowerCase();

  static void _validateEmail(String email) {
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(email)) {
      throw const AuthActionMessage('Enter a valid email address.');
    }
  }

  static String _randomHex(int bytesLength) {
    final rng = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < bytesLength; i++) {
      buffer.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String _hashPassword(String password, String salt) {
    final dk = _pbkdf2HmacSha256(
      utf8.encode(password),
      utf8.encode(salt),
      _pbkdf2Iterations,
    );
    return 'pbkdf2_sha256\$$_pbkdf2Iterations\$${_bytesToHex(dk)}';
  }

  static bool _verifyPassword(String password, String salt, String storedHash) {
    if (storedHash.startsWith('pbkdf2_sha256\$')) {
      final parts = storedHash.split('\$');
      if (parts.length != 3) return false;
      final iterations = int.tryParse(parts[1]);
      if (iterations == null || iterations < 1000 || iterations > 200000) {
        return false;
      }
      final dk = _pbkdf2HmacSha256(
        utf8.encode(password),
        utf8.encode(salt),
        iterations,
      );
      return _constantTimeEquals(parts[2], _bytesToHex(dk));
    }
    // Backward compatibility for legacy single-round SHA-256 hashes.
    final legacyCandidate = _sha256Hex('$salt:$password');
    return _constantTimeEquals(storedHash, legacyCandidate);
  }

  static Uint8List _pbkdf2HmacSha256(
    List<int> password,
    List<int> salt,
    int iterations,
  ) {
    final saltBlock = Uint8List(salt.length + 4)
      ..setRange(0, salt.length, salt)
      ..[salt.length + 3] = 1;
    var u = _hmacSha256(password, saltBlock);
    final result = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = _hmacSha256(password, u);
      for (var j = 0; j < 32; j++) {
        result[j] ^= u[j];
      }
    }
    return result;
  }

  static Uint8List _hmacSha256(List<int> key, List<int> message) {
    const blockSize = 64;
    final keyBlock = Uint8List(blockSize);
    final effectiveKey = key.length > blockSize ? _sha256Bytes(key) : key;
    keyBlock.setRange(0, effectiveKey.length, effectiveKey);

    final inner = Uint8List(blockSize + message.length);
    final outer = Uint8List(blockSize + 32);
    for (var i = 0; i < blockSize; i++) {
      inner[i] = keyBlock[i] ^ 0x36;
      outer[i] = keyBlock[i] ^ 0x5c;
    }
    inner.setRange(blockSize, inner.length, message);
    final innerHash = _sha256Bytes(inner);
    outer.setRange(blockSize, outer.length, innerHash);
    return _sha256Bytes(outer);
  }

  static String _bytesToHex(Uint8List bytes) {
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static String _sha256Hex(String input) =>
      _bytesToHex(_sha256Bytes(utf8.encode(input)));

  static Uint8List _sha256Bytes(List<int> bytes) {
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
      0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
      0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
      0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
      0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
      0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
      0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
      0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
      0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    final h = <int>[
      0x6a09e667,
      0xbb67ae85,
      0x3c6ef372,
      0xa54ff53a,
      0x510e527f,
      0x9b05688c,
      0x1f83d9ab,
      0x5be0cd19,
    ];
    final bitLen = bytes.length * 8;
    final paddedLen = ((bytes.length + 9 + 63) ~/ 64) * 64;
    final padded = Uint8List(paddedLen)..setRange(0, bytes.length, bytes);
    padded[bytes.length] = 0x80;
    final data = ByteData.sublistView(padded);
    data.setUint32(paddedLen - 8, (bitLen >> 32) & 0xffffffff);
    data.setUint32(paddedLen - 4, bitLen & 0xffffffff);

    int rotr(int x, int n) =>
        ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

    final w = List<int>.filled(64, 0);
    for (var offset = 0; offset < paddedLen; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = data.getUint32(offset + i * 4);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^
            rotr(w[i - 15], 18) ^
            ((w[i - 15] & 0xffffffff) >>> 3);
        final s1 = rotr(w[i - 2], 17) ^
            rotr(w[i - 2], 19) ^
            ((w[i - 2] & 0xffffffff) >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];
      for (var i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final temp1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;
        hh = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }
      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }
    final out = Uint8List(32);
    final outData = ByteData.sublistView(out);
    for (var i = 0; i < 8; i++) {
      outData.setUint32(i * 4, h[i]);
    }
    return out;
  }
}
