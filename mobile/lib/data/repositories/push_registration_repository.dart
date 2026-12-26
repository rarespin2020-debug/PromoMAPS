import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PushRegistrationException implements Exception {
  const PushRegistrationException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '[$code] $message';
}

class PushRegistrationRepository {
  PushRegistrationRepository(this._client, this._messaging);

  final SupabaseClient _client;
  final FirebaseMessaging? _messaging;
  StreamSubscription<String>? _tokenSubscription;

  Future<void> requestAndRegister() async {
    final messaging = _messaging;
    if (messaging == null) {
      throw const PushRegistrationException(
        'APP-012',
        'Push alerts are unavailable until Firebase is configured.',
      );
    }
    final settings = await messaging.requestPermission();
    if (settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      throw const PushRegistrationException(
        'FCM-001',
        'Notification permission was not granted.',
      );
    }
    final token = await messaging.getToken();
    if (token == null || token.isEmpty) {
      throw const PushRegistrationException(
        'FCM-002',
        'Firebase did not return a device token.',
      );
    }
    try {
      await _saveToken(token);
    } on Exception {
      throw const PushRegistrationException(
        'FCM-003',
        'Could not save the device token.',
      );
    }
    _tokenSubscription ??= messaging.onTokenRefresh.listen(
      (updatedToken) => unawaited(_saveRefreshedToken(updatedToken)),
    );
  }

  Future<void> _saveToken(String token) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      throw const PushRegistrationException(
        'AUTH-001',
        'An authenticated anonymous session is required.',
      );
    }
    await _client.from('device_tokens').upsert(
      {
        'user_id': userId,
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
      },
      onConflict: 'user_id,platform',
    );
  }

  Future<void> _saveRefreshedToken(String token) async {
    try {
      await _saveToken(token);
    } on Exception {
      debugPrint('FCM-003: could not refresh the registered device token');
    }
  }

  Future<void> dispose() async {
    await _tokenSubscription?.cancel();
  }
}
