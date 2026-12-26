import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../data/models/promotion.dart';
import '../data/town_promotions_catalog.dart';
import '../features/promotions/promotion_category.dart';
import '../features/promotions/unit_price.dart';
import 'design_tokens.dart';

/// Original flat brand icon (map pin + percent tag) & wordmark, readable at 29 px.
class PromoBrandWordmark extends StatelessWidget {
  const PromoBrandWordmark({
    this.iconSize = 29,
    this.showTagline = false,
    super.key,
  });

  final double iconSize;
  final bool showTagline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;
    return Semantics(
      header: true,
      label: showTagline
          ? '${DesignTokens.brandName}. ${DesignTokens.brandPromise}'
          : DesignTokens.brandName,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: iconSize,
            height: iconSize,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(iconSize * 0.32),
              border: Border.all(
                color: isLight
                    ? DesignTokens.accent700
                    : DesignTokens.accent200,
                width: 1.2,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.place_outlined,
                  size: iconSize * 0.68,
                  color: theme.colorScheme.onPrimary,
                ),
                Positioned(
                  right: iconSize * 0.10,
                  bottom: iconSize * 0.10,
                  child: Container(
                    width: iconSize * 0.34,
                    height: iconSize * 0.34,
                    decoration: BoxDecoration(
                      color: DesignTokens.deal500,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.colorScheme.surface,
                        width: 1.2,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: DesignTokens.space8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DesignTokens.brandName,
                  style: DesignTokens.sectionStyle(theme.colorScheme.onSurface),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (showTagline)
                  Text(
                    DesignTokens.brandPromise,
                    style: DesignTokens.captionStyle(
                      DesignTokens.mutedInk(theme.brightness),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Warm coral badge used exclusively for discounts (`-27%` or `27% off`).
class PromoDiscountBadge extends StatelessWidget {
  const PromoDiscountBadge({
    required this.label,
    this.compact = false,
    super.key,
  });

  final String label;
  final bool compact;

  factory PromoDiscountBadge.fromPercent(
    double percent, {
    bool compact = false,
    Key? key,
  }) =>
      PromoDiscountBadge(
        key: key,
        label: '-${percent.round()}%',
        compact: compact,
      );

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DesignTokens.dealSurface(brightness),
        borderRadius: DesignTokens.borderRadius8,
        border: Border.all(color: DesignTokens.dealBorder(brightness)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? DesignTokens.space8 : DesignTokens.space12,
          vertical: compact ? DesignTokens.space4 : 6,
        ),
        child: Text(
          label,
          style: DesignTokens.labelStyle(
            DesignTokens.dealForeground(brightness),
          ),
        ),
      ),
    );
  }
}

/// Tabular-figure price block: bold promo price, struck-through regular price,
/// normalized unit price (`RON/kg`, `RON/L`), and warm discount badge.
class PromoPriceBlock extends StatelessWidget {
  const PromoPriceBlock({
    required this.promoPrice,
    required this.currency,
    this.regularPrice,
    this.discountPercent,
    this.discountLabel,
    this.unitPrice,
    this.large = false,
    super.key,
  });

  final double promoPrice;
  final String currency;
  final double? regularPrice;
  final double? discountPercent;
  final String? discountLabel;
  final UnitPriceInfo? unitPrice;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = DesignTokens.mutedInk(theme.brightness);
    final pct = discountPercent ??
        ((regularPrice != null && regularPrice! > promoPrice)
            ? ((regularPrice! - promoPrice) / regularPrice! * 100.0)
            : null);
    final badgeText = discountLabel ??
        (pct != null && pct > 0 ? '-${pct.round()}%' : null);

    return Wrap(
      spacing: DesignTokens.space8,
      runSpacing: DesignTokens.space4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (badgeText != null)
          PromoDiscountBadge(label: badgeText, compact: !large),
        Text(
          '$currency ${promoPrice.toStringAsFixed(2)}',
          style: DesignTokens.priceStyle(
            theme.colorScheme.onSurface,
            fontSize: large ? 24 : 16,
          ),
        ),
        if (regularPrice != null && regularPrice! > promoPrice)
          Text(
            '$currency ${regularPrice!.toStringAsFixed(2)}',
            style: DesignTokens.captionStyle(muted).copyWith(
              decoration: TextDecoration.lineThrough,
              fontSize: large ? 14 : 12,
            ),
          ),
        if (unitPrice != null)
          Text(
            '· ${unitPrice!.formatted}',
            style: DesignTokens.captionStyle(theme.colorScheme.primary)
                .copyWith(fontWeight: FontWeight.w700),
          ),
      ],
    );
  }
}

/// Validity & live countdown label (`Ends in 5 h` in warm color when < 24h,
/// `Ends Sat` in neutral slate otherwise) + last-verified attribution.
class PromoCountdownBadge extends StatelessWidget {
  const PromoCountdownBadge({
    required this.validTo,
    this.lastVerifiedAt,
    this.sourceType,
    this.now,
    super.key,
  });

  final DateTime? validTo;
  final DateTime? lastVerifiedAt;
  final String? sourceType;
  final DateTime? now;

  static const _weekdays = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static ({String text, bool isEndingSoon}) formatValidity(
    DateTime? validTo, {
    DateTime? now,
  }) {
    if (validTo == null) {
      return (text: 'Verified this week', isEndingSoon: false);
    }
    final current = (now ?? DateTime.now()).toUtc();
    final endUtc = validTo.toUtc();
    final hoursLeft = endUtc.difference(current).inHours;
    if (hoursLeft >= 0 && hoursLeft <= 24) {
      final safeHours = math.max(1, hoursLeft);
      return (text: 'Ends in $safeHours h', isEndingSoon: true);
    }
    final daysLeft = endUtc.difference(current).inDays;
    if (daysLeft >= 0 && daysLeft <= 6) {
      final weekday = _weekdays[(endUtc.weekday - 1).clamp(0, 6)];
      return (text: 'Ends $weekday', isEndingSoon: false);
    }
    return (
      text: 'Ends ${endUtc.day}/${endUtc.month}',
      isEndingSoon: false,
    );
  }

  static String formatVerifiedAgo(DateTime? verifiedAt, {DateTime? now}) {
    if (verifiedAt == null) return 'Verified today';
    final current = (now ?? DateTime.now()).toUtc();
    final diff = current.difference(verifiedAt.toUtc());
    if (diff.inMinutes < 60) {
      final mins = math.max(1, diff.inMinutes);
      return 'Last verified $mins min ago';
    }
    if (diff.inHours < 24) {
      return 'Last verified ${diff.inHours} h ago';
    }
    final days = diff.inDays.clamp(1, 7);
    return 'Last verified $days d ago';
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final validity = formatValidity(validTo, now: now);
    final verifiedText = formatVerifiedAgo(lastVerifiedAt, now: now);
    final sourceLabel = sourceType == null || sourceType!.isEmpty
        ? ''
        : ' · ${sourceType == 'flyer' ? 'Flyer' : 'Store page'}';

    final validityColor = validity.isEndingSoon
        ? DesignTokens.dealForeground(brightness)
        : DesignTokens.mutedInk(brightness);

    return Wrap(
      spacing: DesignTokens.space8,
      runSpacing: DesignTokens.space4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              validity.isEndingSoon
                  ? Icons.schedule_outlined
                  : Icons.event_available_outlined,
              size: 14,
              color: validityColor,
            ),
            const SizedBox(width: DesignTokens.space4),
            Flexible(
              child: Text(
                validity.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DesignTokens.captionStyle(validityColor).copyWith(
                  fontWeight:
                      validity.isEndingSoon ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        Text(
          '$verifiedText$sourceLabel',
          style: DesignTokens.captionStyle(DesignTokens.mutedInk(brightness)),
        ),
      ],
    );
  }
}

/// Store map pin: rounded category marker with icon, short chain code, active
/// deal count badge, warm coral ring when ending < 24h, and selected/dimmed states.
class PromoStorePinWidget extends StatelessWidget {
  const PromoStorePinWidget({
    required this.storeName,
    required this.category,
    required this.activePromotionCount,
    this.distanceMeters,
    this.hasDealEndingSoon = false,
    this.selected = false,
    this.dimmed = false,
    this.onTap,
    super.key,
  });

  final String storeName;
  final PromotionCategory category;
  final int activePromotionCount;
  final int? distanceMeters;
  final bool hasDealEndingSoon;
  final bool selected;
  final bool dimmed;
  final VoidCallback? onTap;

  String get _shortCode {
    final cleaned = storeName.trim();
    if (cleaned.isEmpty) return 'ST';
    final words = cleaned.split(RegExp(r'[\s—-]+'));
    if (words.isNotEmpty && words.first.length >= 2) {
      return words.first.substring(0, math.min(3, words.first.length)).toUpperCase();
    }
    return cleaned.substring(0, math.min(2, cleaned.length)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final baseColor = category.colorFor(brightness);
    final distanceLabel = distanceMeters == null
        ? ''
        : ', $distanceMeters meters away';
    final endingLabel = hasDealEndingSoon ? ', deal ending within 24 hours' : '';

    final alpha = dimmed && !selected ? 0.58 : 1.0;
    final fillColor =
        (selected ? theme.colorScheme.primary : baseColor).withValues(
      alpha: alpha,
    );
    final fgColor =
        (selected ? theme.colorScheme.onPrimary : Colors.white).withValues(
      alpha: alpha,
    );
    final borderColor =
        (hasDealEndingSoon ? DesignTokens.deal500 : Colors.white).withValues(
      alpha: alpha,
    );
    final badgeBg = (hasDealEndingSoon
            ? DesignTokens.deal500
            : Colors.black.withValues(alpha: 0.28))
        .withValues(alpha: hasDealEndingSoon ? alpha : 0.28 * alpha);

    return RepaintBoundary(
      child: Semantics(
        button: true,
        selected: selected,
        label:
            '$storeName, $activePromotionCount ${activePromotionCount == 1 ? 'deal' : 'deals'}$distanceLabel$endingLabel',
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  DesignTokens.hapticSelect();
                  onTap!();
                },
          borderRadius: DesignTokens.borderRadius20,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: DesignTokens.minTapTarget,
              minHeight: DesignTokens.minTapTarget,
            ),
            child: AnimatedScale(
              scale: selected ? 1.12 : 1.0,
              duration: DesignTokens.effectiveDuration(
                context,
                DesignTokens.motionFast,
              ),
              curve: DesignTokens.motionCurve,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: DesignTokens.space12,
                  vertical: DesignTokens.space8,
                ),
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: DesignTokens.borderRadius20,
                  border: Border.all(
                    color: borderColor,
                    width: selected || hasDealEndingSoon ? 2.5 : 1.5,
                  ),
                  boxShadow:
                      dimmed && !selected ? null : DesignTokens.elevation2(brightness),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      category.icon,
                      size: DesignTokens.iconSizeSmall,
                      color: fgColor,
                    ),
                    const SizedBox(width: DesignTokens.space4),
                    Text(
                      _shortCode,
                      style: DesignTokens.labelStyle(fgColor),
                    ),
                    const SizedBox(width: DesignTokens.space4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: DesignTokens.borderRadius8,
                      ),
                      child: Text(
                        '$activePromotionCount',
                        style: DesignTokens.captionStyle(
                          Colors.white.withValues(alpha: alpha),
                        ).copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cluster pin: single circle whose diameter scales gently with promotion count.
class PromoClusterPinWidget extends StatelessWidget {
  const PromoClusterPinWidget({
    required this.promotionCount,
    required this.storeCount,
    this.onTap,
    super.key,
  });

  final int promotionCount;
  final int storeCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = (48.0 + math.log(math.max(1, promotionCount)) * 6.0)
        .clamp(48.0, 72.0);
    return Semantics(
      button: true,
      label:
          'Cluster of $promotionCount deals across $storeCount stores. Tap to zoom in.',
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                DesignTokens.hapticSelect();
                onTap!();
              },
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.colorScheme.primary,
              border: Border.all(
                color: theme.colorScheme.surface,
                width: 3,
              ),
              boxShadow: DesignTokens.elevation2(theme.brightness),
            ),
            child: Center(
              child: Text(
                '$promotionCount',
                style: DesignTokens.priceStyle(
                  theme.colorScheme.onPrimary,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact store preview card shown in the bottom sheet when a store pin is selected.
class PromoStoreCompactCard extends StatelessWidget {
  const PromoStoreCompactCard({
    required this.storeName,
    required this.deals,
    this.chainName,
    this.storeAddress,
    this.distanceMeters,
    this.isOpenNow = true,
    this.onExpandStore,
    this.onDealTap,
    this.onClose,
    super.key,
  });

  final String storeName;
  final String? chainName;
  final String? storeAddress;
  final double? distanceMeters;
  final bool isOpenNow;
  final List<Promotion> deals;
  final VoidCallback? onExpandStore;
  final ValueChanged<Promotion>? onDealTap;
  final VoidCallback? onClose;

  String _formatDistance(double? meters) {
    if (meters == null) return '';
    if (meters < 1000) return '${meters.round()} m away';
    return '${(meters / 1000).toStringAsFixed(1)} km away';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final topDeals = deals.take(3).toList(growable: false);
    final distText = _formatDistance(distanceMeters);
    final initial = (chainName ?? storeName).trim().isEmpty
        ? 'S'
        : (chainName ?? storeName).trim()[0].toUpperCase();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DesignTokens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  child: Text(
                    initial,
                    style: DesignTokens.sectionStyle(
                      theme.colorScheme.onPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: DesignTokens.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        storeName,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: DesignTokens.space4),
                      Wrap(
                        spacing: DesignTokens.space8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: DesignTokens.space8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isOpenNow
                                  ? DesignTokens.successSurface(brightness)
                                  : DesignTokens.warningSurface(brightness),
                              borderRadius: DesignTokens.borderRadius8,
                            ),
                            child: Text(
                              isOpenNow ? 'Open now' : 'Closed',
                              style: DesignTokens.captionStyle(
                                isOpenNow
                                    ? DesignTokens.successForeground(brightness)
                                    : DesignTokens.warningForeground(brightness),
                              ).copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (distText.isNotEmpty)
                            Text(
                              distText,
                              style: theme.textTheme.bodySmall,
                            ),
                          Text(
                            '${deals.length} active ${deals.length == 1 ? 'deal' : 'deals'}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    tooltip: 'Close store preview',
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            if (topDeals.isNotEmpty) ...[
              const SizedBox(height: DesignTokens.space12),
              for (final deal in topDeals)
                InkWell(
                  onTap: onDealTap == null ? null : () => onDealTap!(deal),
                  borderRadius: DesignTokens.borderRadius12,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: DesignTokens.space8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            deal.title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: DesignTokens.space8),
                        if (deal.promoPrice != null)
                          PromoPriceBlock(
                            promoPrice: deal.promoPrice!,
                            currency: deal.currency ?? 'RON',
                            regularPrice: deal.regularPrice,
                            discountPercent: deal.discountPercent,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
            if (onExpandStore != null) ...[
              const SizedBox(height: DesignTokens.space8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onExpandStore,
                  icon: const Icon(Icons.storefront_outlined),
                  label: Text('See all ${deals.length} deals at this store'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Accessible 48 dp filter chip with category icon and state styling.
class PromoCategoryChip extends StatelessWidget {
  const PromoCategoryChip({
    required this.label,
    required this.selected,
    this.icon,
    this.isDealHighlight = false,
    this.onSelected,
    super.key,
  });

  final String label;
  final bool selected;
  final IconData? icon;
  final bool isDealHighlight;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final fg = selected
        ? (isDealHighlight
            ? DesignTokens.dealForeground(brightness)
            : theme.colorScheme.onPrimary)
        : (isDealHighlight
            ? DesignTokens.dealForeground(brightness)
            : theme.colorScheme.onSurface);
    final bg = selected
        ? (isDealHighlight
            ? DesignTokens.dealSurface(brightness)
            : theme.colorScheme.primary)
        : theme.colorScheme.surface;

    return Semantics(
      button: true,
      selected: selected,
      enabled: onSelected != null,
      label: '$label filter',
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: DesignTokens.minTapTarget,
        ),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: DesignTokens.borderRadius20,
            side: BorderSide(
              color: selected
                  ? (isDealHighlight
                      ? DesignTokens.dealForeground(brightness)
                      : theme.colorScheme.primary)
                  : theme.colorScheme.outlineVariant,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: InkWell(
            borderRadius: DesignTokens.borderRadius20,
            onTap: onSelected == null
                ? null
                : () {
                    DesignTokens.hapticSelect();
                    onSelected!(!selected);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignTokens.space16,
                vertical: DesignTokens.space8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: DesignTokens.iconSizeSmall, color: fg),
                    const SizedBox(width: DesignTokens.space8),
                  ],
                  Text(
                    label,
                    style: DesignTokens.labelStyle(fg),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live trust & auto-actualisation pill showing verified (<7d) status.
class AutoActualisationBadge extends StatelessWidget {
  const AutoActualisationBadge({
    required this.activeCount,
    this.report,
    this.onTap,
    super.key,
  });

  final int activeCount;
  final AutoActualisationReport? report;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final fg = DesignTokens.successForeground(brightness);
    final bg = DesignTokens.successSurface(brightness);
    final removed = report?.totalRemoved ?? 0;
    final label = removed > 0
        ? 'Verified <7d · $activeCount active · $removed expired/fake removed'
        : 'Verified <7d · $activeCount active · 0 expired';

    return Semantics(
      button: onTap != null,
      label: 'Auto-actualisation active: $label',
      child: InkWell(
        onTap: onTap,
        borderRadius: DesignTokens.borderRadius12,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: DesignTokens.borderRadius12,
              border: Border.all(color: fg.withValues(alpha: 0.35)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignTokens.space12,
                vertical: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_outlined, size: 16, color: fg),
                  const SizedBox(width: DesignTokens.space8),
                  Flexible(
                    child: Text(
                      label,
                      style: DesignTokens.captionStyle(fg).copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: DesignTokens.space4),
                    Icon(Icons.sync, size: 14, color: fg),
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

/// Apple Liquid Glass inspired frosted translucent surface for floating map
/// chrome, search pills, drawers, and navigation bars.
///
/// Avoid placing this inside scrolling list items so mid-range GPUs stay at
/// 60–120 fps.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.blurSigma = 20,
    this.strong = false,
    this.border,
    this.shadows,
    super.key,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final bool strong;
  final BoxBorder? border;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final topColor = isLight
        ? Colors.white.withValues(alpha: strong ? 0.92 : 0.82)
        : const Color(0xFF1C2738).withValues(alpha: strong ? 0.90 : 0.76);
    final bottomColor = isLight
        ? const Color(0xFFF8FAFC).withValues(alpha: strong ? 0.86 : 0.68)
        : const Color(0xFF0F1726).withValues(alpha: strong ? 0.86 : 0.64);
    final rimColor = isLight
        ? Colors.white.withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.20);
    final shadowColor = isLight
        ? Colors.black.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.42);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadows ??
            [
              BoxShadow(
                color: shadowColor,
                blurRadius: strong ? 22 : 16,
                offset: const Offset(0, 6),
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [topColor, bottomColor],
              ),
              border: border ??
                  Border.all(
                    color: rimColor,
                    width: 1.0,
                  ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
