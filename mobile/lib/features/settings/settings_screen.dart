import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/launch_config.dart';
import '../../core/providers.dart';
import '../../core/security.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = ref.watch(consentProvider);
    final adminStatus = ref.watch(adminStatusProvider).valueOrNull;
    final isAdmin = adminStatus?.isAdmin ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings and privacy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const AppPreferenceControls(),
          _ConsentControl(consent: consent),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: const Text('Sign in or manage account'),
            onTap: () => context.push('/account'),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Watchlist and push alerts'),
            onTap: () => context.push('/watchlist'),
          ),
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Submit store promotions'),
            subtitle: const Text('For local stores and verified websites'),
            onTap: () => context.push('/merchant'),
          ),
          if (isAdmin) ...[
            ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('Admin Control Center'),
              subtitle: Text(
                adminStatus?.isPrimaryAdmin == true
                    ? 'Primary admin · Visibility, affiliates & roles'
                    : 'Visibility, affiliates & moderation',
              ),
              onTap: () => context.push('/admin'),
            ),
            ListTile(
              leading: const Icon(Icons.fact_check_outlined),
              title: const Text('Review store and website offers'),
              onTap: () => context.push('/merchant-review'),
            ),
          ],
          ListTile(
            leading: const Icon(Icons.feedback_outlined),
            title: const Text('Send feedback'),
            onTap: () => context.push('/feedback'),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: const Text('Legal, privacy & takedown'),
            subtitle: const Text('GDPR, Terms of Use & retailer SLA'),
            onTap: () => context.push('/legal'),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About & data attribution'),
            subtitle: const Text('© OpenStreetMap contributors, tiles & fonts'),
            onTap: () => context.push('/about'),
          ),
          ListTile(
            leading: const Icon(Icons.policy_outlined),
            title: const Text('Third-party licences'),
            subtitle: const Text('Package notices & copyleft review flags'),
            onTap: () => context.push('/licences'),
          ),
          if (kDebugMode)
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Design system catalog'),
              subtitle: const Text('Tokens, components, themes, and 200% text'),
              onTap: () => context.push('/catalog'),
            ),
          ListTile(
            leading: const Icon(Icons.sync_rounded),
            title: const Text('Refresh live sales now'),
            subtitle: const Text('Updates deal statuses without an app update'),
            onTap: () => _refreshLiveDeals(context, ref),
          ),
          const _AppUpdateTile(),
          ListTile(
            leading: const Icon(Icons.waving_hand_outlined),
            title: const Text('Show the welcome tour'),
            onTap: () async {
              await ref
                  .read(appDatabaseProvider)
                  .writePreference('onboarding_complete', 'false');
              if (context.mounted) context.push('/onboarding');
            },
          ),
        ],
      ),
    );
  }
}

class SettingsPanel extends ConsumerWidget {
  const SettingsPanel({
    this.onWatchlistTap,
    this.onFeedbackTap,
    super.key,
  });

  final VoidCallback? onWatchlistTap;
  final VoidCallback? onFeedbackTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = ref.watch(consentProvider);
    final adminStatus = ref.watch(adminStatusProvider).valueOrNull;
    final isAdmin = adminStatus?.isAdmin ?? false;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      elevation: 8,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 28),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            'Privacy and app preferences',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 12),
          const AppPreferenceControls(),
          const SizedBox(height: 8),
          _ConsentControl(consent: consent),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: const Text('Sign in or manage account'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/account'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Watchlist and alerts'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onWatchlistTap ?? () => context.push('/watchlist'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: const Text('Submit store promotions'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/merchant'),
                ),
                const Divider(height: 1),
                if (isAdmin) ...[
                  ListTile(
                    leading: const Icon(Icons.admin_panel_settings_outlined),
                    title: const Text('Admin Control Center'),
                    subtitle: Text(
                      adminStatus?.isPrimaryAdmin == true
                          ? 'Primary admin · Visibility, affiliates & roles'
                          : 'Visibility, affiliates & moderation',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/admin'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: const Text('Review store and website offers'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/merchant-review'),
                  ),
                  const Divider(height: 1),
                ],
                ListTile(
                  leading: const Icon(Icons.feedback_outlined),
                  title: const Text('Send feedback'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onFeedbackTap ?? () => context.push('/feedback'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.gavel_outlined),
                  title: const Text('Legal, privacy & takedown'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/legal'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('About & data attribution'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/about'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.policy_outlined),
                  title: const Text('Third-party licences'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/licences'),
                ),
                if (kDebugMode) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.palette_outlined),
                    title: const Text('Design system catalog'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/catalog'),
                  ),
                ],
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: const Text('Refresh live sales now'),
                  subtitle:
                      const Text('Updates deal statuses without an app update'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _refreshLiveDeals(context, ref),
                ),
                const Divider(height: 1),
                const _AppUpdateTile(),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.waving_hand_outlined),
                  title: const Text('Show the welcome tour'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await ref
                        .read(appDatabaseProvider)
                        .writePreference('onboarding_complete', 'false');
                    if (context.mounted) context.push('/onboarding');
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ConsentControl extends ConsumerWidget {
  const _ConsentControl({required this.consent});
  final AsyncValue<bool> consent;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
        child: consent.when(
          loading: () => const ListTile(
            title: Text('Anonymous diagnostics'),
            trailing: CircularProgressIndicator(),
          ),
          error: (_, __) => const ListTile(
            title: Text('Anonymous diagnostics'),
            subtitle: Text('[APP-011] Could not read the local preference.'),
          ),
          data: (enabled) => SwitchListTile.adaptive(
            title: const Text('Share anonymous diagnostics'),
            subtitle: const Text(
              'Usage events, crash summaries, and feedback. Turning this off '
              'deletes previously submitted data.',
            ),
            value: enabled,
            onChanged: (value) async {
              try {
                await ref.read(settingsRepositoryProvider).setConsent(value);
                ref.invalidate(consentProvider);
              } on Exception {
                ref.invalidate(consentProvider);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        value
                            ? '[APP-007] Could not enable diagnostics.'
                            : '[APP-007] Opt-out remains active locally; sync failed.',
                      ),
                    ),
                  );
                }
              }
            },
          ),
        ),
      );
}

class AppPreferenceControls extends ConsumerWidget {
  const AppPreferenceControls({super.key});

  Future<void> _saveUnit(
    BuildContext context,
    WidgetRef ref,
    String unit,
  ) async {
    try {
      await ref
          .read(appDatabaseProvider)
          .writePreference('distance_unit', unit);
      ref.invalidate(distanceUnitProvider);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('[APP-013] Could not save preferences.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(distanceUnitProvider);
    final themePref = ref.watch(themeModePreferenceProvider);
    final languagePref = ref.watch(appLanguageProvider);
    final expandDropdown = MediaQuery.textScalerOf(context).scale(16) > 22;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Language',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  languagePref.when(
                    loading: () => const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    error: (_, __) => const Text('English'),
                    data: (value) => DropdownButton<String>(
                      isExpanded: expandDropdown,
                      value: value == 'ro' ? 'ro' : 'en',
                      items: const [
                        DropdownMenuItem(
                          value: 'en',
                          child: Text('English', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'ro',
                          child: Text('Română', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (next) async {
                        if (next == null) return;
                        await ref
                            .read(appDatabaseProvider)
                            .writePreference('app_language', next);
                        ref.invalidate(appLanguageProvider);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Distance units',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  unit.when(
                    loading: () => const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    error: (_, __) => const Text('[APP-011]'),
                    data: (value) => DropdownButton<String>(
                      isExpanded: expandDropdown,
                      value: value == 'mi' ? 'mi' : 'km',
                      items: const [
                        DropdownMenuItem(
                          value: 'km',
                          child: Text(
                            'Kilometres',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'mi',
                          child: Text('Miles', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) _saveUnit(context, ref, value);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Theme',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  themePref.when(
                    loading: () => const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    error: (_, __) => const Text('System'),
                    data: (value) => DropdownButton<String>(
                      isExpanded: expandDropdown,
                      value: switch (value) {
                        'light' => 'light',
                        'dark' => 'dark',
                        _ => 'system',
                      },
                      items: const [
                        DropdownMenuItem(
                          value: 'system',
                          child: Text('System', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'light',
                          child: Text('Light', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'dark',
                          child: Text('Dark', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (next) async {
                        if (next == null) return;
                        await ref
                            .read(appDatabaseProvider)
                            .writePreference('theme_mode', next);
                        ref.invalidate(themeModePreferenceProvider);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _refreshLiveDeals(BuildContext context, WidgetRef ref) async {
  try {
    final report = await ref
        .read(promotionRepositoryProvider)
        .autoActualise(maxAgeDays: 7, forceRemoteSync: true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Live deals synced: ${report.activeVerifiedCount} active offers '
          '(${report.totalRemoved} ended/removed).',
        ),
      ),
    );
  } on Exception {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not reach live catalog; using cached deals.'),
      ),
    );
  }
}

class _AppUpdateTile extends ConsumerWidget {
  const _AppUpdateTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = ref.watch(launchConfigProvider);
    final config = ref.watch(remoteLaunchConfigProvider).maybeWhen(
          data: (value) => value,
          orElse: () => base,
        );
    final updateAvailable = LaunchConfig.isUpdateAvailable(
      AppConfig.appVersion,
      config.latestAppVersion,
    );
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final storeUri = SafeUrl.parseExternalHttpsUri(
      config.effectiveUpdateUrl(
        isIOS: isIOS,
        fallbackAndroidUrl: AppConfig.androidStoreUrl,
        fallbackIosUrl: AppConfig.iosStoreUrl,
      ),
    );
    return ListTile(
      leading: Icon(
        updateAvailable
            ? Icons.system_update_alt_rounded
            : Icons.verified_outlined,
        color: updateAvailable ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(
        updateAvailable
            ? 'App update available (v${config.latestAppVersion})'
            : 'App updates · v${AppConfig.appVersion}',
      ),
      subtitle: Text(
        updateAvailable
            ? 'Tap to open the PromoMAPS update page and install over this version'
            : 'You are on the latest version · Tap to check now',
      ),
      trailing: updateAvailable
          ? const Icon(Icons.open_in_new)
          : const Icon(Icons.refresh),
      onTap: () async {
        if (updateAvailable && storeUri != null) {
          try {
            final opened = await launchUrl(
              storeUri,
              mode: LaunchMode.externalApplication,
            );
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('[APP-010] Could not open the update page.'),
                ),
              );
            }
          } on Exception {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('[APP-010] Could not open the update page.'),
                ),
              );
            }
          }
          return;
        }
        try {
          ref.read(remoteConfigForceRefreshProvider.notifier).state++;
          ref.invalidate(remoteLaunchConfigProvider);
          final refreshed = await ref.read(remoteLaunchConfigProvider.future);
          if (!context.mounted) return;
          final hasNewer = LaunchConfig.isUpdateAvailable(
            AppConfig.appVersion,
            refreshed.latestAppVersion,
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                hasNewer
                    ? 'Update v${refreshed.latestAppVersion} is available!'
                    : 'PromoMAPS v${AppConfig.appVersion} is up to date.',
              ),
            ),
          );
        } on Exception {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not check for updates right now.'),
            ),
          );
        }
      },
    );
  }
}
