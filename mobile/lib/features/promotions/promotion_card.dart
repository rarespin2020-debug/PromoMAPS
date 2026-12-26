import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/design_components.dart';
import '../../core/design_tokens.dart';
import '../../core/security.dart';
import '../../data/models/promotion.dart';
import 'promotion_category.dart';
import 'unit_price.dart';

class PromotionCard extends StatelessWidget {
  const PromotionCard({
    required this.promotion,
    required this.onTap,
    this.trailing,
    this.distanceMeters,
    this.onShareTap,
    super.key,
  });

  final Promotion promotion;
  final VoidCallback onTap;
  final Widget? trailing;
  final double? distanceMeters;
  final VoidCallback? onShareTap;

  static String _formatDistance(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  /// Requests WebP thumbnails for image-resizing CDNs while preserving
  /// third-party retailer asset URLs that carry their own tokens/formats.
  static String cdnThumbnailUrl(
    String url, {
    int width = 160,
    int height = 160,
  }) {
    final uri = SafeUrl.parseExternalHttpsUri(url);
    if (uri == null) {
      return '';
    }
    final isSupabaseRender = uri.path.contains('/storage/v1/render/image/');
    final isExampleCdn = uri.host.endsWith('.example');
    if (!isSupabaseRender && !isExampleCdn) {
      return uri.toString();
    }
    final params = Map<String, String>.from(uri.queryParameters);
    params.putIfAbsent('format', () => 'webp');
    params.putIfAbsent('width', () => '$width');
    params.putIfAbsent('height', () => '$height');
    return uri.replace(queryParameters: params).toString();
  }

  Widget _thumbnailPlaceholder(
    BuildContext context,
    PromotionCategory category,
    ThemeData theme,
  ) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.accentSurface(context),
          borderRadius: DesignTokens.borderRadius12,
        ),
        child: SizedBox(
          width: 64,
          height: 64,
          child: Icon(
            category.icon,
            color: category.colorFor(theme.brightness),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final category = PromotionCategory.forPromotion(promotion);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final safeUri = SafeUrl.parseExternalHttpsUri(promotion.imageUrl);
    final imageUrl =
        safeUri != null ? cdnThumbnailUrl(promotion.imageUrl!, width: 160, height: 160) : '';
    final isFirstPartyVisual =
        safeUri != null && safeUri.host.toLowerCase() == 'promomaps.web.app';
    final unitInfo = parseUnitPrice(promotion);
    final muted = DesignTokens.mutedInk(brightness);
    final discountBadgeLabel = promotion.discountPercent != null &&
            promotion.discountPercent! > 0
        ? '-${promotion.discountPercent!.round()}%'
        : (promotion.discount?.isNotEmpty == true ? promotion.discount! : null);
    final validityInfo = promotion.validTo != null
        ? PromoCountdownBadge.formatValidity(promotion.validTo)
        : null;
    final storeText = promotion.storeName ?? promotion.chainName ?? '';
    final hasDistance = distanceMeters != null && distanceMeters!.isFinite;
    final subtitleParts = <String>[
      if (storeText.isNotEmpty) storeText,
      if (hasDistance) _formatDistance(distanceMeters!),
    ];
    final studioSurface = isFirstPartyVisual
        ? (brightness == Brightness.dark
            ? const Color(0xFFE3E1DD)
            : const Color(0xFFF4F2EE))
        : Colors.white;

    return RepaintBoundary(
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        child: Semantics(
          button: true,
          label: '${category.label} promotion: ${promotion.title}'
              '${promotion.discount == null ? '' : ', ${promotion.discount}'}',
          child: InkWell(
            onTap: () {
              DesignTokens.hapticSelect();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 66,
                    height: 66,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (imageUrl.isNotEmpty)
                          Container(
                            decoration: BoxDecoration(
                              color: studioSurface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.6),
                              ),
                            ),
                            padding: const EdgeInsets.all(3),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(11),
                              child: Image.network(
                                imageUrl,
                                key: ValueKey(
                                  'card-img-${promotion.id}-$imageUrl',
                                ),
                                width: 60,
                                height: 60,
                                cacheWidth: 120,
                                filterQuality: FilterQuality.low,
                                fit: BoxFit.contain,
                                loadingBuilder: (context, child, progress) =>
                                    progress == null
                                        ? child
                                        : _thumbnailPlaceholder(
                                            context,
                                            category,
                                            theme,
                                          ),
                                errorBuilder: (context, error, stackTrace) =>
                                    _thumbnailPlaceholder(
                                      context,
                                      category,
                                      theme,
                                    ),
                              ),
                            ),
                          )
                        else
                          _thumbnailPlaceholder(context, category, theme),
                        if (discountBadgeLabel != null)
                          Positioned(
                            left: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: DesignTokens.deal500,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                discountBadgeLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: DesignTokens.space12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          promotion.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (subtitleParts.isNotEmpty ||
                            (validityInfo?.isEndingSoon ?? false)) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              if (subtitleParts.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    subtitleParts.join(' · '),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: muted,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              if (validityInfo?.isEndingSoon ?? false) ...[
                                if (subtitleParts.isNotEmpty)
                                  Text(
                                    ' · ',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                Text(
                                  validityInfo!.text,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: DesignTokens.dealForeground(
                                      brightness,
                                    ),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                        if (promotion.promoPrice != null ||
                            (promotion.regularPrice != null &&
                                promotion.promoPrice != null)) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: DesignTokens.space8,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (promotion.promoPrice != null)
                                Text(
                                  '${promotion.currency ?? 'RON'} ${promotion.promoPrice!.toStringAsFixed(2)}',
                                  style: DesignTokens.priceStyle(
                                    theme.colorScheme.onSurface,
                                    fontSize: 15,
                                  ),
                                ),
                              if (promotion.regularPrice != null &&
                                  promotion.promoPrice != null &&
                                  promotion.regularPrice! >
                                      promotion.promoPrice!)
                                Text(
                                  '${promotion.currency ?? 'RON'} ${promotion.regularPrice!.toStringAsFixed(2)}',
                                  style:
                                      DesignTokens.captionStyle(muted).copyWith(
                                    decoration: TextDecoration.lineThrough,
                                  ),
                                ),
                              if (unitInfo != null)
                                Text(
                                  unitInfo.formatted,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: DesignTokens.space4),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PromotionLoadingList extends StatelessWidget {
  const PromotionLoadingList({this.count = 3, super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(DesignTokens.space16),
      itemCount: count,
      itemBuilder: (context, index) => const PromotionLoadingCard(),
    );
  }
}

class PromotionLoadingCard extends StatelessWidget {
  const PromotionLoadingCard({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading promotion',
        child: Padding(
          padding: const EdgeInsets.only(bottom: DesignTokens.space12),
          child: Container(
            height: 116,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: DesignTokens.borderRadius20,
            ),
          ),
        ),
      );
}

class PromotionsEmptyState extends StatelessWidget {
  const PromotionsEmptyState({
    required this.title,
    required this.message,
    this.action,
    super.key,
  });

  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: DesignTokens.space20,
            vertical: DesignTokens.space12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_offer_outlined,
                size: 36,
                color: Theme.of(context).colorScheme.primary,
                semanticLabel: 'No promotions',
              ),
              const SizedBox(height: DesignTokens.space8),
              Text(
                title,
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: DesignTokens.space4),
              Text(message, textAlign: TextAlign.center),
              if (action != null) ...[
                const SizedBox(height: DesignTokens.space8),
                action!,
              ],
            ],
          ),
        ),
      );
}
