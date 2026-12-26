import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import '../local/app_database.dart';

class SettingsRepository {
  SettingsRepository(this._client, this._database);

  final SupabaseClient _client;
  final AppDatabase _database;
  static const _consentKey = 'telemetry_consent';

  Future<bool> hasConsent() async =>
      await _database.readPreference(_consentKey) == 'true';

  Future<void> setConsent(bool enabled) async {
    if (!enabled) {
      await _database.writePreference(_consentKey, 'false');
    }
    if (AppConfig.hasRemoteBackend) {
      await _client.rpc(
        'set_telemetry_consent',
        params: {'p_enabled': enabled},
      );
    }
    await _database.writePreference(_consentKey, enabled.toString());
  }
}
