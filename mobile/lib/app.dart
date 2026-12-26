import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/app_theme.dart';
import 'core/config.dart';
import 'core/launch_config.dart';
import 'core/providers.dart';
import 'data/models/promotion.dart';
import 'features/account/account_screen.dart';
import 'features/admin/admin_dashboard_screen.dart';
import 'features/design_system/widget_catalog_screen.dart';
import 'features/feedback/feedback_screen.dart';
import 'features/map/map_screen.dart';
import 'features/merchant/merchant_screen.dart';
import 'features/merchant/merchant_review_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/promotions/promotion_detail_screen.dart';
import 'features/promotions/store_screen.dart';
import 'features/settings/about_attribution_screen.dart';
import 'features/settings/legal_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/watchlist/watchlist_screen.dart';
import 'core/security.dart';
import 'package:url_launcher/url_launcher.dart';

class PromotionsApp extends ConsumerStatefulWidget {
  const PromotionsApp({required this.initialLocation, super.key});

  final String initialLocation;

  @override
  ConsumerState<PromotionsApp> createState() => _PromotionsAppState();
}

class _PromotionsAppState extends ConsumerState<PromotionsApp> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = GoRouter(
      initialLocation: widget.initialLocation,
      routes: [
        GoRoute(path: '/', builder: (_, __) => const MapScreen()),
        GoRoute(path: '/account', builder: (_, __) => const AccountScreen()),
        GoRoute(
          path: '/onboarding',
          builder: (_, __) => const OnboardingScreen(),
        ),
        GoRoute(
          path: '/promotion/:id',
          builder: (_, state) => PromotionDetailScreen(
            promotionId: state.pathParameters['id'],
            promotion: state.extra as Promotion?,
          ),
        ),
        GoRoute(
          path: '/p/:id',
          builder: (_, state) => PromotionDetailScreen(
            promotionId: state.pathParameters['id'],
            promotion: state.extra as Promotion?,
          ),
        ),
        GoRoute(
          path: '/store',
          builder: (_, state) => StoreScreen(
            promotion: state.extra as Promotion?,
          ),
        ),
        GoRoute(
          path: '/store/:id',
          builder: (_, state) => StoreScreen(
            storeId: state.pathParameters['id'],
            promotion: state.extra as Promotion?,
          ),
        ),
        GoRoute(
          path: '/s/:id',
          builder: (_, state) => StoreScreen(
            storeId: state.pathParameters['id'],
            promotion: state.extra as Promotion?,
          ),
        ),
        GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
        GoRoute(path: '/legal', builder: (_, __) => const LegalScreen()),
        GoRoute(
          path: '/about',
          builder: (_, __) => const AboutAttributionScreen(),
        ),
        GoRoute(
          path: '/licences',
          builder: (_, __) => const ThirdPartyLicencesScreen(),
        ),
        GoRoute(
          path: '/catalog',
          builder: (_, __) =>
              kDebugMode ? const WidgetCatalogScreen() : const MapScreen(),
        ),
        GoRoute(path: '/merchant', builder: (_, __) => const MerchantScreen()),
        GoRoute(
          path: '/merchant-review',
          builder: (_, __) => const MerchantReviewScreen(),
        ),
        GoRoute(
          path: '/admin',
          builder: (_, __) => const AdminDashboardScreen(),
        ),
        GoRoute(path: '/feedback', builder: (_, __) => const FeedbackScreen()),
        GoRoute(
            path: '/watchlist', builder: (_, __) => const WatchlistScreen()),
      ],
      errorBuilder: (_, __) => const MapScreen(),
    );
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  Future<void> _safeLaunchExternal(Uri uri) async {
    final validated = SafeUrl.parseExternalHttpsUri(uri.toString());
    if (validated == null) return;
    try {
      await launchUrl(validated, mode: LaunchMode.externalApplication);
    } on Exception {
      // No external browser/handler available on this device.
    }
  }

  @override
  Widget build(BuildContext context) {
    final pref = ref.watch(themeModePreferenceProvider).valueOrNull ?? 'system';
    final baseConfig = ref.watch(launchConfigProvider);
    final launchConfig = ref.watch(remoteLaunchConfigProvider).maybeWhen(
          data: (value) => value,
          orElse: () => baseConfig,
        );
    final updateRequired = !LaunchConfig.isVersionSupported(
      AppConfig.appVersion,
      launchConfig.minAppVersion,
    );
    final updateAvailable = !updateRequired &&
        LaunchConfig.isUpdateAvailable(
          AppConfig.appVersion,
          launchConfig.latestAppVersion,
        );
    final dismissedVersion =
        ref.watch(dismissedUpdateVersionProvider).valueOrNull;
    final showSoftUpdateBanner =
        updateAvailable && dismissedVersion != launchConfig.latestAppVersion;
    final banner = launchConfig.maintenanceBanner;
    final mode = switch (pref) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp.router(
      title: 'PromoMAPS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      routerConfig: _router,
      builder: (context, child) {
        final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
        final updateUrl = SafeUrl.parseExternalHttpsUri(
          launchConfig.effectiveUpdateUrl(
            isIOS: isIOS,
            fallbackAndroidUrl: AppConfig.androidStoreUrl,
            fallbackIosUrl: AppConfig.iosStoreUrl,
          ),
        );
        if (!updateRequired) {
          final appBody = child ?? const SizedBox.shrink();
          final hasMaintenance = banner.enabled && banner.message.isNotEmpty;
          if (!hasMaintenance && !showSoftUpdateBanner) {
            return appBody;
          }
          final scheme = Theme.of(context).colorScheme;
          final isCritical = banner.level == 'critical';
          final actionUri = SafeUrl.parseExternalHttpsUri(banner.actionUrl);
          return Column(
            children: [
              if (hasMaintenance)
                Semantics(
                  liveRegion: true,
                  label: 'Service status notice: ${banner.message}',
                  child: Material(
                    color: isCritical
                        ? scheme.errorContainer
                        : scheme.tertiaryContainer,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    isCritical
                                        ? Icons.warning_amber_rounded
                                        : Icons.info_outline,
                                    size: 18,
                                    color: isCritical
                                        ? scheme.onErrorContainer
                                        : scheme.onTertiaryContainer,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    banner.message,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: isCritical
                                              ? scheme.onErrorContainer
                                              : scheme.onTertiaryContainer,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                            if (actionUri != null)
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () =>
                                      _safeLaunchExternal(actionUri),
                                  child: const Text('Status'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (showSoftUpdateBanner)
                Semantics(
                  liveRegion: true,
                  label:
                      'App update available: version ${launchConfig.latestAppVersion}',
                  child: Material(
                    key: const ValueKey('app-update-banner'),
                    color: scheme.primaryContainer,
                    child: SafeArea(
                      top: !hasMaintenance,
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.system_update_alt_rounded,
                                    size: 20,
                                    color: scheme.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        launchConfig.updateMessage.isNotEmpty
                                            ? 'Update v${launchConfig.latestAppVersion}: ${launchConfig.updateMessage}'
                                            : 'A new version of PromoMAPS (v${launchConfig.latestAppVersion}) is available. Installs over your current app without losing data.',
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: scheme.onPrimaryContainer,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      if (updateUrl != null)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 2),
                                          child: Text(
                                            '${updateUrl.host}${updateUrl.path} · No uninstall needed',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: scheme
                                                      .onPrimaryContainer
                                                      .withValues(alpha: 0.8),
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (updateUrl != null)
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: () =>
                                        _safeLaunchExternal(updateUrl),
                                    child: const Text('Update'),
                                  ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(appDatabaseProvider)
                                        .writePreference(
                                          'dismissed_update_version',
                                          launchConfig.latestAppVersion,
                                        );
                                    ref.invalidate(
                                        dismissedUpdateVersionProvider);
                                  },
                                  child: const Text('Later'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(child: appBody),
            ],
          );
        }
        return Scaffold(
          key: const ValueKey('mandatory-update-screen'),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 48)
                        .clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.system_update_rounded,
                          size: 56,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Update PromoMAPS to continue',
                          style: Theme.of(context).textTheme.headlineSmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          launchConfig.updateMessage.isNotEmpty
                              ? '${launchConfig.updateMessage} '
                                  '(Required: v${launchConfig.minAppVersion}, installed: v${AppConfig.appVersion}).'
                              : 'Version ${launchConfig.minAppVersion} or newer is '
                                  'required (installed: ${AppConfig.appVersion}). Tap below to '
                                  'open the PromoMAPS website and install directly over your current app — no uninstall needed.',
                          style: Theme.of(context).textTheme.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                        if (updateUrl != null) ...[
                          const SizedBox(height: 20),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 50),
                            child: FilledButton.icon(
                              onPressed: () =>
                                  _safeLaunchExternal(updateUrl),
                              icon: const Icon(Icons.download_rounded),
                              label: const Text('Update PromoMAPS now'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
