import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth_session.dart';
import '../../core/config.dart';
import '../../core/feedback_prompt.dart';
import '../../core/navigation_uri.dart';
import '../../core/providers.dart';
import '../../core/security.dart';
import '../../data/models/promotion.dart';
import '../../data/repositories/analytics_repository.dart';
import 'promotion_card.dart';
import 'promotion_category.dart';
import 'unit_price.dart';

class PromotionDetailScreen extends ConsumerStatefulWidget {
  const PromotionDetailScreen({
    this.promotion,
    this.promotionId,
    this.onStoreTap,
    super.key,
  });

  final Promotion? promotion;
  final String? promotionId;
  final VoidCallback? onStoreTap;

  @override
  ConsumerState<PromotionDetailScreen> createState() =>
      _PromotionDetailScreenState();
}

class _PromotionDetailScreenState extends ConsumerState<PromotionDetailScreen> {
  bool? _saved;
  bool _togglingSaved = false;
  Promotion? _resolvedPromotion;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _resolvedPromotion = widget.promotion;
    if (_resolvedPromotion == null &&
        widget.promotionId != null &&
        widget.promotionId!.isNotEmpty) {
      _resolving = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadPromotionById());
    }
  }

  Future<void> _loadPromotionById() async {
    final id = widget.promotionId;
    if (id == null || id.isEmpty) {
      if (mounted) setState(() => _resolving = false);
      return;
    }
    final found =
        await ref.read(promotionRepositoryProvider).findPromotionById(id);
    if (!mounted) return;
    setState(() {
      _resolvedPromotion = found;
      _resolving = false;
    });
  }

  Future<void> _maybeShowPositiveFeedbackPrompt() async {
    try {
      final shouldShow =
          await FeedbackPromptTracker(ref.read(appDatabaseProvider))
              .recordPositiveActionAndShouldPrompt();
      if (!shouldShow || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Finding helpful deals? Share quick feedback.'),
          action: SnackBarAction(
            label: 'Feedback',
            onPressed: () {
              if (mounted) context.push('/feedback');
            },
          ),
        ),
      );
    } on Exception {
      // Non-critical prompt never interrupts primary flows.
    }
  }

  Future<void> _toggleSaved(Promotion promotion) async {
    if (_togglingSaved) return;
    _togglingSaved = true;
    final repository = ref.read(savedPromotionsRepositoryProvider);
    try {
      final saved = _saved ?? await repository.contains(promotion.id);
      if (saved) {
        await repository.remove(promotion.id);
      } else {
        await repository.save(promotion);
      }
      ref.invalidate(savedPromotionsProvider);
      if (mounted) setState(() => _saved = !saved);
      _showMessage(saved ? 'Removed from saved offers.' : 'Saved to your offers.');
      if (!saved) {
        unawaited(_maybeShowPositiveFeedbackPrompt());
      }
    } on Object {
      _showMessage('[APP-019] Could not update this saved offer.');
    } finally {
      _togglingSaved = false;
    }
  }

  Future<void> _openOfferLink(Uri uri) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        _showMessage('[APP-010] Could not open the offer page.');
      }
    } on Exception {
      _showMessage('[APP-010] Could not open the offer page.');
    }
  }

  Future<void> _navigate(Promotion promotion) async {
    final latitude = promotion.latitude;
    final longitude = promotion.longitude;
    if (latitude == null || longitude == null) return;
    final provider = await showModalBottomSheet<NavigationProvider>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Choose a navigation app')),
            ListTile(
              leading: const Icon(Icons.map_outlined),
              title: const Text('Google Maps'),
              onTap: () => Navigator.pop(context, NavigationProvider.googleMaps),
            ),
            ListTile(
              leading: const Icon(Icons.turn_right_outlined),
              title: const Text('Waze'),
              onTap: () => Navigator.pop(context, NavigationProvider.waze),
            ),
            ListTile(
              leading: const Icon(Icons.map_outlined),
              title: const Text('Apple Maps'),
              onTap: () => Navigator.pop(context, NavigationProvider.appleMaps),
            ),
          ],
        ),
      ),
    );
    if (provider == null || !mounted) return;
    final address = promotion.storeAddress;
    final mapsUri = switch (provider) {
      NavigationProvider.googleMaps =>
        googleMapsDirectionsUri(latitude, longitude),
      NavigationProvider.waze =>
        wazeDirectionsUri(latitude, longitude, address: address),
      NavigationProvider.appleMaps =>
        appleMapsDirectionsUri(latitude, longitude, address: address),
    };
    final geoUri = geoNavigationUri(
      latitude,
      longitude,
      address: address,
    );
    try {
      if (!await launchUrl(mapsUri, mode: LaunchMode.externalApplication) &&
          !await launchUrl(geoUri, mode: LaunchMode.externalApplication) &&
          mounted) {
        _showMessage('[APP-010] Could not open a navigation app.');
      }
    } on Exception {
      _showMessage('[APP-010] Could not open a navigation app.');
    }
  }

  Future<void> _share(Promotion promotion) async {
    try {
      final shareUrl = '${AppConfig.publicWebBaseUrl}/p/${promotion.id}';
      final parts = <String>[
        promotion.title,
        if (promotion.promoPrice != null)
          'Price: ${promotion.promoPrice!.toStringAsFixed(2)} ${promotion.currency ?? 'RON'}',
        if (promotion.discountPercent != null)
          'Discount: ${promotion.discountPercent!.round()}%',
        if (promotion.validTo != null) 'Valid until: ${_date(promotion.validTo!)}',
        if (promotion.storeName != null) 'Store: ${promotion.storeName}',
        shareUrl,
      ];
      await SharePlus.instance.share(
        ShareParams(text: parts.join('\n'), subject: promotion.title),
      );
    } on Exception {
      _showMessage('[APP-020] Could not share this promotion.');
    }
  }

  Future<void> _recordLocalReport({
    required String type,
    required String promotionId,
    required String reason,
    String? note,
  }) async {
    final db = ref.read(appDatabaseProvider);
    final raw = await db.readPreference(AuthSessionService.localReportsKey);
    final entries = raw == null || raw.isEmpty
        ? <Object?>[]
        : (jsonDecode(raw) as List<dynamic>).cast<Object?>().toList();
    entries.add({
      'type': type,
      'promotion_id': promotionId,
      'reason': reason,
      if (note != null && note.isNotEmpty) 'note': note,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await db.writePreference(
      AuthSessionService.localReportsKey,
      jsonEncode(entries),
    );
  }

  Future<void> _report(Promotion promotion) async {
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (user == null || user.isAnonymous) {
      if (mounted) await context.push('/account');
      return;
    }
    if (!mounted) return;
    final noteController = TextEditingController();
    final reason = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Report this promotion'),
                subtitle: Text('Reviewed by a moderator within 24 hours'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: noteController,
                  maxLength: 240,
                  decoration: const InputDecoration(
                    labelText: 'Optional note (shelf price, detail)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              for (final (value, label) in const [
                ('wrong_price', 'Price is incorrect'),
                ('expired', 'Promotion has expired'),
                ('wrong_store', 'Wrong store or location'),
                ('other', 'Other issue'),
              ])
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: Text(label),
                  onTap: () => Navigator.pop(context, value),
                ),
            ],
          ),
        ),
      ),
    );
    final noteText = noteController.text.trim();
    noteController.dispose();
    if (reason == null || !mounted) return;
    if (!user.isRemote) {
      await _recordLocalReport(
        type: 'report',
        promotionId: promotion.id,
        reason: reason,
        note: noteText.isEmpty ? null : noteText,
      );
      _showMessage('Thank you. Your report was saved to your account.');
      return;
    }
    try {
      await ref.read(supabaseProvider).rpc(
        'submit_promotion_report',
        params: {
          'p_promotion_id': promotion.id,
          'p_reason': reason,
          'p_note': noteText.isEmpty ? null : noteText,
        },
      );
      _showMessage('Thank you. The report was sent for 24h moderation review.');
    } on Exception catch (error) {
      final msg = error.toString();
      if (msg.contains('RATE-429')) {
        _showMessage('Daily report limit reached (max 10/day). Try again later.');
      } else {
        _showMessage('[APP-021] Could not submit the promotion report.');
      }
    }
  }

  Future<void> _appeal(Promotion promotion) async {
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (user == null || user.isAnonymous) {
      if (mounted) await context.push('/account');
      return;
    }
    if (!mounted) return;
    final noteController = TextEditingController();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Appeal or suggest correction'),
        content: TextField(
          controller: noteController,
          maxLines: 3,
          maxLength: 500,
          decoration: const InputDecoration(
            hintText: 'Explain the shelf price or validity correction...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Submit appeal'),
          ),
        ],
      ),
    );
    final note = noteController.text.trim();
    noteController.dispose();
    if (submitted != true || note.length < 5 || !mounted) return;
    if (!user.isRemote) {
      await _recordLocalReport(
        type: 'appeal',
        promotionId: promotion.id,
        reason: 'appeal',
        note: note,
      );
      _showMessage('Correction suggestion saved to your account.');
      return;
    }
    try {
      await ref.read(supabaseProvider).rpc(
        'submit_moderation_appeal',
        params: {
          'p_promotion_id': promotion.id,
          'p_note': note,
        },
      );
      _showMessage('Appeal logged for review within 24 hours.');
    } on Exception {
      _showMessage('[APP-022] Could not submit your correction appeal.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_resolving) {
      return Scaffold(
        appBar: AppBar(title: const Text('Promotion')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final promotion = _resolvedPromotion;
    if (promotion == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Promotion')),
        body:
            const Center(child: Text('This promotion is no longer available.')),
      );
    }
    final category = PromotionCategory.forPromotion(promotion);
    final categoryColor = category.colorFor(Theme.of(context).brightness);
    final savedAsync = ref.watch(savedPromotionsProvider);
    final bool isSaved = _saved ??
        savedAsync.maybeWhen(
          data: (items) => items.any((item) => item.id == promotion.id),
          orElse: () => false,
        );
    final safeImageUri = SafeUrl.parseExternalHttpsUri(promotion.imageUrl);
    final isFirstPartyVisual =
        safeImageUri != null &&
        safeImageUri.host.toLowerCase() == 'promomaps.web.app';
    final safeOfferUri =
        SafeUrl.parseExternalHttpsUri(promotion.effectiveOfferUrl);
    final safeSourceUri = SafeUrl.parseExternalHttpsUri(promotion.sourceUrl);
    final isAdmin =
        ref.watch(adminStatusProvider).valueOrNull?.isAdmin ?? false;
    final storeName = safeSourceUri?.host.replaceFirst(RegExp(r'^www\.'), '');
    final displayStore =
        promotion.storeName ?? promotion.chainName ?? storeName;
    final isRegularStock = promotion.sourceType == 'regular_stock';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(isRegularStock ? 'Item & nearest shop' : 'Promotion details'),
        actions: [
          if (!isRegularStock)
            IconButton(
              tooltip: isSaved ? 'Remove from saved' : 'Save promotion',
              onPressed: () => _toggleSaved(promotion),
              icon: Icon(isSaved ? Icons.bookmark : Icons.bookmark_border),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          if (safeImageUri != null)
            Container(
              height: 210,
              decoration: BoxDecoration(
                color: isFirstPartyVisual
                    ? (isDark
                        ? const Color(0xFFE3E1DD)
                        : const Color(0xFFF4F2EE))
                    : Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(23),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: RepaintBoundary(
                        child: Image.network(
                          PromotionCard.cdnThumbnailUrl(
                            safeImageUri.toString(),
                            width: 640,
                            height: 420,
                          ),
                          key: ValueKey(
                            'detail-img-${promotion.id}-$safeImageUri',
                          ),
                          cacheWidth: 640,
                          filterQuality: FilterQuality.low,
                          fit: BoxFit.contain,
                          loadingBuilder: (context, child, progress) =>
                              progress == null
                                  ? child
                                  : _imageFallback(context, category),
                          errorBuilder: (context, error, stackTrace) =>
                              _imageFallback(context, category),
                        ),
                      ),
                    ),
                    if (isFirstPartyVisual || safeOfferUri != null)
                      Positioned(
                        left: 12,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            isFirstPartyVisual
                                ? 'Imagine ilustrativă'
                                : 'Source: ${safeOfferUri!.host.replaceFirst('www.', '')}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else
            _imageFallback(context, category),
          const SizedBox(height: 20),
          Text(category.label.toUpperCase(),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: categoryColor,
                    fontWeight: FontWeight.w700,
                  )),
          const SizedBox(height: 6),
          Text(promotion.title,
              style: Theme.of(context).textTheme.headlineSmall),
          if (isRegularStock) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Chip(
                avatar: const Icon(Icons.storefront_outlined, size: 18),
                label: const Text('Not on sale · Regular store stock'),
                backgroundColor:
                    Theme.of(context).colorScheme.secondaryContainer,
              ),
            ),
          ],
          if (promotion.brand?.isNotEmpty ?? false) ...[
            const SizedBox(height: 4),
            Text('Brand: ${promotion.brand}'),
          ],
          if (promotion.promoPrice != null ||
              promotion.regularPrice != null) ...[
            const SizedBox(height: 12),
            Text(
              'Price: ${promotion.currency ?? ''} ${promotion.promoPrice ?? '—'}'
              '${promotion.regularPrice == null ? '' : '  ·  Regular ${promotion.currency ?? ''} ${promotion.regularPrice}'}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (parseUnitPrice(promotion) case final unitInfo?) ...[
              const SizedBox(height: 4),
              Text(
                'Unit price: ${unitInfo.formatted}',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Price as reported by ${displayStore ?? 'the store'}'
              '${promotion.lastVerifiedAt == null ? '' : ' (verified ${_date(promotion.lastVerifiedAt!)})'}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.72),
                  ),
            ),
          ],
          if (promotion.discountPercent != null)
            Text(
              '${promotion.discountPercent!.round()}% off',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            )
          else if (promotion.discount?.isNotEmpty ?? false) ...[
            const SizedBox(height: 10),
            Text(
              promotion.discount!,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
          ],
          if (promotion.product?.isNotEmpty ?? false) ...[
            const SizedBox(height: 8),
            Text(promotion.product!,
                style: Theme.of(context).textTheme.bodyLarge),
          ],
          if (promotion.description?.isNotEmpty ?? false) ...[
            const SizedBox(height: 20),
            Text(promotion.description!,
                style: Theme.of(context).textTheme.bodyLarge),
          ],
          if (promotion.validFrom != null || promotion.validTo != null) ...[
            const SizedBox(height: 20),
            _DetailRow(
              icon: Icons.calendar_today_outlined,
              label: _validity(promotion),
            ),
          ],
          if (displayStore != null) ...[
            const SizedBox(height: 16),
            _DetailRow(
              icon: Icons.storefront_outlined,
              label: displayStore,
            ),
          ],
          if (promotion.storeAddress != null)
            _DetailRow(
              icon: Icons.place_outlined,
              label: promotion.storeAddress!,
            ),
          _DetailRow(
            icon: Icons.source_outlined,
            label: 'Source: ${promotion.sourceType ?? 'flyer'}',
          ),
          if (promotion.channel != null)
            _DetailRow(
              icon: Icons.local_mall_outlined,
              label: 'Channel: ${_channelLabel(promotion.channel!)}',
            ),
          if (promotion.checkStoreAvailability)
            const _DetailRow(
              icon: Icons.info_outline,
              label: 'Check your store for availability',
            ),
          if (promotion.lastVerifiedAt != null)
            _DetailRow(
              icon: Icons.verified_outlined,
              label: 'Last verified ${_dateTime(promotion.lastVerifiedAt!)}',
            ),
          if (safeOfferUri != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 50,
              child: OutlinedButton.icon(
                onPressed: () => _openOfferLink(safeOfferUri),
                icon: const Icon(Icons.open_in_new_outlined),
                label: Text(
                  promotion.hasAffiliateLink
                      ? 'View offer on partner page'
                      : 'View offer on retailer page',
                ),
              ),
            ),
            if (promotion.hasAffiliateLink)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Partner link${promotion.affiliateNetwork?.isNotEmpty == true ? ' (${promotion.affiliateNetwork})' : ''} · PromoMAPS may earn a commission.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.68),
                      ),
                ),
              ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Informational only · PromoMAPS is independent and not affiliated with ${promotion.chainName ?? 'this retailer'}. Shelf price, stock, and loyalty-card rules in store prevail.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.65),
                  ),
            ),
          ),
          if (isAdmin) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Admin quick controls',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => context.push('/admin'),
                          icon: const Icon(Icons.link, size: 18),
                          label: const Text('Affiliate & visibility'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final nextHidden = !promotion.isHidden;
                            try {
                              await ref
                                  .read(adminRepositoryProvider)
                                  .setPromotionVisibility(
                                    promotionId: promotion.id,
                                    isHidden: nextHidden,
                                  );
                              if (!mounted) return;
                              setState(() {
                                _resolvedPromotion = Promotion(
                                  id: promotion.id,
                                  title: promotion.title,
                                  createdAt: promotion.createdAt,
                                  description: promotion.description,
                                  product: promotion.product,
                                  discount: promotion.discount,
                                  validFrom: promotion.validFrom,
                                  validTo: promotion.validTo,
                                  terms: promotion.terms,
                                  latitude: promotion.latitude,
                                  longitude: promotion.longitude,
                                  sourceUrl: promotion.sourceUrl,
                                  brand: promotion.brand,
                                  category: promotion.category,
                                  imageUrl: promotion.imageUrl,
                                  promoPrice: promotion.promoPrice,
                                  regularPrice: promotion.regularPrice,
                                  currency: promotion.currency,
                                  discountPercent: promotion.discountPercent,
                                  sourceType: promotion.sourceType,
                                  lastVerifiedAt: promotion.lastVerifiedAt,
                                  chainId: promotion.chainId,
                                  chainName: promotion.chainName,
                                  storeId: promotion.storeId,
                                  storeName: promotion.storeName,
                                  storeAddress: promotion.storeAddress,
                                  openingHours: promotion.openingHours,
                                  channel: promotion.channel,
                                  scope: promotion.scope,
                                  checkStoreAvailability:
                                      promotion.checkStoreAvailability,
                                  distanceMeters: promotion.distanceMeters,
                                  score: promotion.score,
                                  affiliateUrl: promotion.affiliateUrl,
                                  affiliateNetwork: promotion.affiliateNetwork,
                                  isFeatured: promotion.isFeatured,
                                  isHidden: nextHidden,
                                );
                              });
                              _showMessage(
                                nextHidden
                                    ? 'Promotion hidden from shoppers.'
                                    : 'Promotion restored to visible.',
                              );
                            } on Exception {
                              _showMessage(
                                '[ADMIN-002] Could not update promotion visibility.',
                              );
                            }
                          },
                          icon: Icon(
                            promotion.isHidden
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          label: Text(
                            promotion.isHidden ? 'Unhide deal' : 'Hide deal',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (promotion.terms?.isNotEmpty ?? false) ...[
            const SizedBox(height: 16),
            Text('Terms and conditions',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(promotion.terms!),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: OutlinedButton.icon(
              onPressed: widget.onStoreTap ??
                  () => context.push('/store', extra: promotion),
              icon: const Icon(Icons.storefront_outlined),
              label: Text(
                displayStore == null
                    ? 'Store details'
                    : 'More from $displayStore',
              ),
            ),
          ),
          if (promotion.latitude != null && promotion.longitude != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: () {
                  unawaited(
                    ref.read(analyticsRepositoryProvider).record(
                          AnalyticsEvent.navigateTap,
                        ),
                  );
                  unawaited(_navigate(promotion));
                  unawaited(_maybeShowPositiveFeedbackPrompt());
                },
                icon: const Icon(Icons.directions_outlined),
                label: const Text('Navigate'),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: OutlinedButton.icon(
              onPressed: () => _share(promotion),
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share promotion'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: OutlinedButton.icon(
              onPressed: () => _report(promotion),
              icon: const Icon(Icons.flag_outlined),
              label: const Text('Report wrong or expired'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: TextButton.icon(
              onPressed: () => _appeal(promotion),
              icon: const Icon(Icons.edit_note_outlined),
              label: const Text('Appeal or suggest correction'),
            ),
          ),
        ],
      ),
    );
  }
}

String _validity(Promotion promotion) {
  final start = promotion.validFrom;
  final end = promotion.validTo;
  if (start != null && end != null) {
    return 'Valid ${_date(start)} – ${_date(end)}';
  }
  if (start != null) return 'Valid from ${_date(start)}';
  return 'Valid until ${_date(end!)}';
}

Widget _imageFallback(BuildContext context, PromotionCategory category) =>
    Container(
      height: 170,
      decoration: BoxDecoration(
        color: category
            .colorFor(Theme.of(context).brightness)
            .withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Icon(
        category.icon,
        size: 72,
        color: category.colorFor(Theme.of(context).brightness),
        semanticLabel: category.label,
      ),
    );

String _date(DateTime date) => '${date.day}/${date.month}/${date.year}';

String _dateTime(DateTime date) =>
    '${_date(date)} ${date.hour.toString().padLeft(2, '0')}:'
    '${date.minute.toString().padLeft(2, '0')}';

String _channelLabel(String channel) => switch (channel) {
      'in_store' => 'In-store',
      'both' => 'In-store & online',
      'online' => 'Online only',
      _ => channel,
    };

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
        ],
      );
}
