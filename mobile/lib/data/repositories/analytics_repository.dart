import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import 'package:flutter/foundation.dart';

import 'settings_repository.dart';

enum AnalyticsEvent {
  mapOpen('map_open'),
  filterUse('filter_use'),
  promotionView('promotion_view'),
  navigateTap('navigate_tap');

  const AnalyticsEvent(this.value);
  final String value;
}

class AnalyticsRepository {
  AnalyticsRepository(this._client, this._settings);

  final SupabaseClient _client;
  final SettingsRepository _settings;

  Future<void> record(AnalyticsEvent event) async {
    try {
      if (!AppConfig.hasRemoteBackend) return;
      if (!await _settings.hasConsent()) return;
      await _client
          .from('analytics_events')
          .insert({'event_name': event.value});
    } on Exception catch (error) {
      debugPrint(
          'APP-004: analytics event was not recorded (${error.runtimeType})');
    }
  }
}

class CrashReporter {
  CrashReporter(this._settings, this._client);

  final SettingsRepository _settings;
  final SupabaseClient _client;

  Future<void> report(Object error) async {
    try {
      if (!AppConfig.hasRemoteBackend) return;
      if (!await _settings.hasConsent()) return;
      await _client.from('crash_reports').insert({
        'error_code': 'APP-500',
        'error_type': error.runtimeType.toString(),
        'app_version': AppConfig.appVersion,
      });
    } on Exception catch (reportingError) {
      debugPrint(
        'APP-005: crash report was not recorded (${reportingError.runtimeType})',
      );
    }
  }
}
