import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../core/auth_session.dart';
import '../../core/config.dart';
import '../../core/providers.dart';
import '../../core/security.dart';
import '../../data/models/promotion.dart';
import 'promotion_card.dart';
import 'promotion_category.dart';

class StoreScreen extends ConsumerStatefulWidget {
  const StoreScreen({
    this.promotion,
    this.storeId,
    this.onPromotionTap,
    super.key,
  });

  final Promotion? promotion;
  final String? storeId;
  final ValueChanged<Promotion>? onPromotionTap;

  @override
  ConsumerState<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends ConsumerState<StoreScreen> {
  bool _loading = true;
  bool _loadError = false;
  bool _isFavorite = false;
  bool _savingFavorite = false;
  bool _websiteVerified = false;
  bool _websiteLoadError = false;
  String? _storeWebsiteUrl;
  String? _sourceAttribution;
  PromotionCategory? _selectedCategory;
  List<Promotion> _promotions = const [];

  bool _isOpenNow(Map<String, dynamic>? hours) {
    if (hours == null || hours.isEmpty) return true;
    const weekdayNames = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
    final todayPrefix = weekdayNames[DateTime.now().weekday - 1];
    for (final entry in hours.entries) {
      if (entry.key.toLowerCase().startsWith(todayPrefix)) {
        final v = '${entry.value}'.toLowerCase();
        return !(v.contains('closed') || v.contains('închis'));
      }
    }
    return !hours.values.every((value) {
      final v = '$value'.toLowerCase();
      return v.contains('closed') || v.contains('închis');
    });
  }

  String? get _storeHost {
    final source = Uri.tryParse(
      _storeWebsiteUrl ?? widget.promotion?.sourceUrl ?? '',
    );
    final host = source?.host.replaceFirst(RegExp(r'^www\.'), '');
    return host == null || host.isEmpty ? null : host;
  }

  String? get _effectiveStoreId => widget.storeId ?? widget.promotion?.storeId;

  String get _storeTitle =>
      widget.promotion?.storeName ??
      (_promotions.isNotEmpty ? _promotions.first.storeName : null) ??
      widget.promotion?.chainName ??
      (_promotions.isNotEmpty ? _promotions.first.chainName : null) ??
      _storeHost ??
      'Store';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadStorePromotions());
      unawaited(_loadStoreWebsite());
    });
  }

  Future<void> _loadStoreWebsite() async {
    final storeId = _effectiveStoreId;
    if (storeId == null || !AppConfig.hasRemoteBackend) return;
    try {
      final row = await ref
          .read(supabaseProvider)
          .from('stores')
          .select(
            'website_url, website_verified_at, source_attribution, '
            'chains(website_url, website_verified_at)',
          )
          .eq('id', storeId)
          .maybeSingle();
      if (!mounted) return;
      final chain = row?['chains'];
      final chainRecord = chain is Map ? chain : const <String, dynamic>{};
      final storeUrl = row?['website_url'] as String?;
      final chainUrl = chainRecord['website_url'] as String?;
      final storeVerified = row?['website_verified_at'] != null;
      final chainVerified = chainRecord['website_verified_at'] != null;
      final candidate = storeUrl ?? chainUrl;
      final uri = Uri.tryParse(candidate ?? '');
      final safeUrl = uri != null &&
              uri.scheme == 'https' &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty
          ? uri.toString()
          : null;
      setState(() {
        _storeWebsiteUrl = safeUrl;
        _websiteVerified =
            storeUrl != null ? storeVerified : chainVerified;
        _sourceAttribution = row?['source_attribution'] as String?;
        _websiteLoadError = false;
      });
    } on Exception {
      if (mounted) setState(() => _websiteLoadError = true);
    }
  }

  Future<void> _loadStorePromotions() async {
    final promotion = widget.promotion;
    final storeId = _effectiveStoreId;
    try {
      List<Promotion> matched;
      if (storeId != null && storeId.isNotEmpty) {
        matched = await ref
            .read(promotionRepositoryProvider)
            .promotionsForStore(storeId);
      } else {
        final launchConfig = ref.read(launchConfigProvider);
        final latitude = promotion?.latitude ?? launchConfig.latitude;
        final longitude = promotion?.longitude ?? launchConfig.longitude;
        final promotions = await ref.read(promotionRepositoryProvider).inViewport(
          minLongitude: (longitude - 1).clamp(-180, 180).toDouble(),
          minLatitude: (latitude - 1).clamp(-90, 90).toDouble(),
          maxLongitude: (longitude + 1).clamp(-180, 180).toDouble(),
          maxLatitude: (latitude + 1).clamp(-90, 90).toDouble(),
          filters: {
            if (promotion?.chainId != null) 'chain_id': promotion!.chainId,
            'radius_meters': 100000,
          },
        );
        final host = _storeHost;
        matched = promotions.where((item) {
          if (promotion?.chainId != null) {
            return item.chainId == promotion!.chainId;
          }
          if (host == null) return item.id == promotion?.id;
          final source = Uri.tryParse(item.sourceUrl ?? '');
          return source?.host.replaceFirst(RegExp(r'^www\.'), '') == host;
        }).toList(growable: false);
      }
      if (!mounted) return;
      setState(() {
        _promotions = matched;
        _loading = false;
        _loadError = false;
      });
      await _loadFavorite();
    } on Exception {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-009] Store promotions could not be loaded.'),
          ),
        );
      }
    }
  }

  Future<void> _loadFavorite() async {
    final storeId = _effectiveStoreId;
    if (storeId == null) return;
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (user == null || user.isAnonymous || !user.isRemote) {
      final ownerKey = (user != null && !user.isAnonymous) ? user.id : 'device';
      final raw = await ref.read(appDatabaseProvider).readPreference(
            '${AuthSessionService.localSavedStoresPrefix}$ownerKey',
          );
      final ids = raw == null || raw.isEmpty
          ? <String>[]
          : (jsonDecode(raw) as List<dynamic>).map((e) => e.toString()).toList();
      if (mounted) {
        setState(() => _isFavorite = ids.contains(storeId));
      }
      return;
    }
    try {
      final row = await ref
          .read(supabaseProvider)
          .from('saved_stores')
          .select('store_id')
          .eq('user_id', user.id)
          .eq('store_id', storeId)
          .maybeSingle();
      if (mounted) setState(() => _isFavorite = row != null);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('[APP-019] Store favorite could not load.')),
        );
      }
    }
  }

  Future<void> _toggleFavorite() async {
    final storeId = _effectiveStoreId;
    if (storeId == null) return;
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (!mounted) return;
    setState(() => _savingFavorite = true);
    if (user == null || user.isAnonymous || !user.isRemote) {
      try {
        final db = ref.read(appDatabaseProvider);
        final ownerKey =
            (user != null && !user.isAnonymous) ? user.id : 'device';
        final key = '${AuthSessionService.localSavedStoresPrefix}$ownerKey';
        final raw = await db.readPreference(key);
        final ids = raw == null || raw.isEmpty
            ? <String>[]
            : (jsonDecode(raw) as List<dynamic>)
                .map((e) => e.toString())
                .toList();
        final nextFav = !_isFavorite;
        if (!nextFav) {
          ids.remove(storeId);
        } else if (!ids.contains(storeId)) {
          ids.add(storeId);
        }
        await db.writePreference(key, jsonEncode(ids));
        if (mounted) {
          setState(() {
            _isFavorite = nextFav;
            _savingFavorite = false;
          });
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  nextFav
                      ? 'Store added to favorites.'
                      : 'Store removed from favorites.',
                ),
                duration: const Duration(seconds: 2),
              ),
            );
        }
      } on Object {
        if (mounted) {
          setState(() => _savingFavorite = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('[APP-019] Could not update store favorite.')),
          );
        }
      }
      return;
    }
    try {
      final query = ref.read(supabaseProvider).from('saved_stores');
      final nextFav = !_isFavorite;
      if (!nextFav) {
        await query
            .delete()
            .eq('user_id', user.id)
            .eq('store_id', storeId);
      } else {
        await query.insert({
          'user_id': user.id,
          'store_id': storeId,
        });
      }
      if (mounted) {
        setState(() => _isFavorite = nextFav);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                nextFav
                    ? 'Store added to favorites.'
                    : 'Store removed from favorites.',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('[APP-019] Could not update store favorite.')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingFavorite = false);
    }
  }

  Future<void> _openExternalLink(String? value) async {
    final source = SafeUrl.parseExternalHttpsUri(value);
    if (source == null) {
      return;
    }
    try {
      final opened =
          await launchUrl(source, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-010] Could not open the store website.'),
          ),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('[APP-010] Could not open store source.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visiblePromotions = _selectedCategory == null
        ? _promotions
        : _promotions
            .where((p) => PromotionCategory.forPromotion(p) == _selectedCategory)
            .toList(growable: false);
    final showEmptyOrError = _loadError || visiblePromotions.isEmpty;
    final itemCount = 1 + (showEmptyOrError ? 1 : visiblePromotions.length);
    return Scaffold(
      appBar: AppBar(title: Text(_storeTitle)),
      body: _loading
          ? const PromotionLoadingList()
          : ListView.builder(
              addAutomaticKeepAlives: false,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: itemCount,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 22,
                                    backgroundColor:
                                        AppTheme.accentSurface(context),
                                    child: Text(
                                      _storeTitle.trim().isEmpty
                                          ? 'S'
                                          : _storeTitle
                                              .trim()[0]
                                              .toUpperCase(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _storeTitle,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge,
                                        ),
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppTheme.accentSurface(
                                              context,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            _isOpenNow(widget
                                                    .promotion?.openingHours)
                                                ? 'Open now'
                                                : 'Closed',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if ((widget.promotion?.storeAddress ??
                                      (_promotions.isNotEmpty
                                          ? _promotions.first.storeAddress
                                          : null)) !=
                                  null)
                                Text(
                                  widget.promotion?.storeAddress ??
                                      _promotions.first.storeAddress!,
                                ),
                              Text(
                                _storeHost == null
                                    ? 'Store information and active promotions.'
                                    : 'Flyer source and active offers from this store.',
                              ),
                              if (widget.promotion?.openingHours?.isNotEmpty ??
                                  false) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Opening hours\n${widget.promotion!.openingHours!.entries.map((entry) => '${entry.key}: ${entry.value}').join('\n')}',
                                ),
                              ],
                              if (_effectiveStoreId != null)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: _savingFavorite
                                        ? null
                                        : _toggleFavorite,
                                    icon: Icon(_isFavorite
                                        ? Icons.favorite
                                        : Icons.favorite_border),
                                    label: Text(_isFavorite
                                        ? 'Remove favorite'
                                        : 'Favorite store'),
                                  ),
                                ),
                              if (_storeWebsiteUrl != null)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () =>
                                        _openExternalLink(_storeWebsiteUrl),
                                    icon: const Icon(Icons.open_in_new),
                                    label: Text(
                                      _websiteVerified
                                          ? 'Official store website'
                                          : 'Website listed by OpenStreetMap',
                                    ),
                                  ),
                                ),
                              if (_websiteLoadError)
                                TextButton(
                                  onPressed: () =>
                                      unawaited(_loadStoreWebsite()),
                                  child: const Text(
                                    '[APP-026] Store website details could not be loaded. Retry',
                                  ),
                                ),
                              if (_sourceAttribution != null)
                                Text(
                                  _sourceAttribution!,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (widget.promotion?.sourceUrl != null)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () => _openExternalLink(
                                      widget.promotion?.sourceUrl,
                                    ),
                                    icon:
                                        const Icon(Icons.receipt_long_outlined),
                                    label: const Text('View offer source'),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text('Promotions',
                          style: Theme.of(context).textTheme.titleLarge),
                      if (_promotions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: const Text('All'),
                                  selected: _selectedCategory == null,
                                  onSelected: (_) => setState(
                                    () => _selectedCategory = null,
                                  ),
                                ),
                              ),
                              ...PromotionCategory.values.map(
                                (category) => Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(category.label),
                                    selected: _selectedCategory == category,
                                    onSelected: (selected) => setState(() {
                                      _selectedCategory =
                                          selected ? category : null;
                                    }),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                    ],
                  );
                }
                if (_loadError) {
                  return PromotionsEmptyState(
                    title: 'Store promotions unavailable',
                    message:
                        'Check your connection and try loading the offers again.',
                    action: TextButton.icon(
                      onPressed: () {
                        setState(() => _loading = true);
                        unawaited(_loadStorePromotions());
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  );
                }
                if (visiblePromotions.isEmpty) {
                  return const PromotionsEmptyState(
                    title: 'No other offers yet',
                    message:
                        'We’ll show this store’s promotions here when they’re available.',
                  );
                }
                final promotion = visiblePromotions[index - 1];
                return Padding(
                  key: ValueKey('store-promo-${promotion.id}'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: PromotionCard(
                    promotion: promotion,
                    onTap: () {
                      final onPromotionTap = widget.onPromotionTap;
                      if (onPromotionTap != null) {
                        onPromotionTap(promotion);
                      } else {
                        context.push(
                          '/promotion/${promotion.id}',
                          extra: promotion,
                        );
                      }
                    },
                  ),
                );
              },
            ),
    );
  }
}
