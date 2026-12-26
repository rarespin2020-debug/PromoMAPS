import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/design_components.dart';
import '../../core/design_tokens.dart';
import '../../data/models/promotion.dart';
import '../../data/town_promotions_catalog.dart';
import '../promotions/promotion_card.dart';
import '../promotions/promotion_category.dart';
import '../promotions/unit_price.dart';

/// Interactive Design System & Component Catalog screen (`/catalog`).
/// Displays every token and component in every state, with live theme and
/// text-scale (100% / 150% / 200%) switches.
class WidgetCatalogScreen extends StatefulWidget {
  const WidgetCatalogScreen({super.key});

  @override
  State<WidgetCatalogScreen> createState() => _WidgetCatalogScreenState();
}

class _WidgetCatalogScreenState extends State<WidgetCatalogScreen> {
  Brightness? _overrideBrightness;
  double _textScale = 1.0;

  @override
  Widget build(BuildContext context) {
    final activeBrightness =
        _overrideBrightness ?? Theme.of(context).brightness;
    final theme = activeBrightness == Brightness.dark
        ? AppTheme.dark()
        : AppTheme.light();
    final now = DateTime.now().toUtc();
    final samplePromotion = Promotion(
      id: 'catalog-sample-1',
      title: 'Unt de masă Pilos 82% grăsime 250g',
      product: 'Unt 82% 250g',
      brand: 'Pilos',
      description: 'Unt românesc 82% grăsime, ambalaj de 250g.',
      discount: '-31%',
      promoPrice: 10.99,
      regularPrice: 15.99,
      currency: 'RON',
      discountPercent: 31.27,
      category: 'groceries',
      sourceType: 'flyer',
      sourceUrl: 'https://www.lidl.ro/cataloage',
      createdAt: now.subtract(const Duration(hours: 2)),
      lastVerifiedAt: now.subtract(const Duration(hours: 2)),
      validFrom: now.subtract(const Duration(days: 1)),
      validTo: now.add(const Duration(hours: 12)),
      latitude: 47.784892,
      longitude: 22.866692,
      chainName: 'Lidl',
      storeName: 'Lidl — Satu Mare (B-dul Lalelei 2)',
      storeAddress: 'Bulevardul Lalelei 2, Satu Mare 440157',
      scope: 'chain_wide',
      checkStoreAvailability: true,
    );

    return Theme(
      data: theme,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(_textScale),
        ),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Design system catalog'),
            actions: [
              IconButton(
                tooltip: activeBrightness == Brightness.dark
                    ? 'Switch to light theme'
                    : 'Switch to dark theme',
                onPressed: () => setState(() {
                  _overrideBrightness = activeBrightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark;
                }),
                icon: Icon(
                  activeBrightness == Brightness.dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
              ),
              PopupMenuButton<double>(
                tooltip: 'Text scale preview',
                initialValue: _textScale,
                onSelected: (scale) => setState(() => _textScale = scale),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 1.0, child: Text('Text 100%')),
                  PopupMenuItem(value: 1.5, child: Text('Text 150%')),
                  PopupMenuItem(value: 2.0, child: Text('Text 200% (AA)')),
                ],
                icon: const Icon(Icons.format_size_outlined),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(DesignTokens.space16),
            children: [
              const PromoBrandWordmark(showTagline: true),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '1. Auto-Actualisation & Trust Badge'),
              AutoActualisationBadge(
                activeCount: 68,
                report: AutoActualisationReport(
                  actualisedAt: now,
                  maxAgeDays: 7,
                  checkedCount: 70,
                  activeVerifiedCount: 68,
                  expiredPurgedCount: 1,
                  staleOver7dPurgedCount: 0,
                  fakeRejectedCount: 1,
                ),
                onTap: () {},
              ),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '2. Price Block & Countdown States'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(DesignTokens.space16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PromoPriceBlock(
                        promoPrice: 10.99,
                        regularPrice: 15.99,
                        currency: 'RON',
                        discountPercent: 31,
                        unitPrice: parseUnitPrice(samplePromotion),
                        large: true,
                      ),
                      const SizedBox(height: DesignTokens.space12),
                      PromoCountdownBadge(
                        validTo: now.add(const Duration(hours: 5)),
                        lastVerifiedAt: now.subtract(const Duration(hours: 2)),
                        sourceType: 'flyer',
                        now: now,
                      ),
                      const SizedBox(height: DesignTokens.space8),
                      PromoCountdownBadge(
                        validTo: now.add(const Duration(days: 4)),
                        lastVerifiedAt: now.subtract(const Duration(hours: 6)),
                        sourceType: 'website',
                        now: now,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '3. Category & Filter Chips (48 dp target)'),
              Wrap(
                spacing: DesignTokens.space8,
                runSpacing: DesignTokens.space8,
                children: [
                  PromoCategoryChip(
                    label: 'All',
                    selected: true,
                    onSelected: (_) {},
                  ),
                  PromoCategoryChip(
                    label: 'Groceries',
                    icon: PromotionCategory.groceries.icon,
                    selected: false,
                    onSelected: (_) {},
                  ),
                  PromoCategoryChip(
                    label: 'Ending soon',
                    icon: Icons.schedule_outlined,
                    selected: true,
                    isDealHighlight: true,
                    onSelected: (_) {},
                  ),
                  const PromoCategoryChip(
                    label: 'Disabled',
                    selected: false,
                    onSelected: null,
                  ),
                ],
              ),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '4. Store Pins & Cluster Pins'),
              Wrap(
                spacing: DesignTokens.space12,
                runSpacing: DesignTokens.space12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PromoStorePinWidget(
                    storeName: 'Lidl Satu Mare',
                    category: PromotionCategory.groceries,
                    activePromotionCount: 16,
                    distanceMeters: 350,
                    onTap: () {},
                  ),
                  PromoStorePinWidget(
                    storeName: 'Kaufland Careiului',
                    category: PromotionCategory.groceries,
                    activePromotionCount: 8,
                    hasDealEndingSoon: true,
                    selected: true,
                    distanceMeters: 600,
                    onTap: () {},
                  ),
                  const PromoStorePinWidget(
                    storeName: 'Penny Cloșca',
                    category: PromotionCategory.groceries,
                    activePromotionCount: 5,
                    dimmed: true,
                  ),
                  PromoClusterPinWidget(
                    promotionCount: 36,
                    storeCount: 13,
                    onTap: () {},
                  ),
                ],
              ),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '5. Deal Card & Loading Skeleton'),
              PromotionCard(
                promotion: samplePromotion,
                onTap: () {},
              ),
              const SizedBox(height: DesignTokens.space12),
              const PromotionLoadingCard(),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '6. Selected Store Compact Sheet Card'),
              PromoStoreCompactCard(
                storeName: 'Lidl — Satu Mare (B-dul Lalelei 2)',
                chainName: 'Lidl',
                storeAddress: 'Bulevardul Lalelei 2, Satu Mare 440157',
                distanceMeters: 420,
                deals: [samplePromotion],
                onExpandStore: () {},
                onDealTap: (_) {},
              ),
              const SizedBox(height: DesignTokens.space20),
              _sectionTitle(theme, '7. Empty, Uncovered & Error States'),
              Card(
                child: PromotionsEmptyState(
                  title: 'Nothing within 3 km',
                  message:
                      'Widen your search radius to see 36 verified deals around Satu Mare.',
                  action: FilledButton(
                    onPressed: () {},
                    child: const Text('Widen radius to 10 km'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String text) => Padding(
        padding: const EdgeInsets.only(bottom: DesignTokens.space12),
        child: Text(text, style: theme.textTheme.titleMedium),
      );
}
