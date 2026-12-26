import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_theme.dart';
import '../../core/providers.dart';
import '../../data/models/promotion.dart';
import '../promotions/unit_price.dart';

const _groceryListStorageKey = 'smart_grocery_list_v1';

final RegExp _multiSpaceRegExp = RegExp(r'\s+');
final RegExp _partSplitRegExp = RegExp(r'[/,]');

class _CompiledGroceryMatcher {
  _CompiledGroceryMatcher(this.item, String rawLabel)
      : normalizedLabel = normalizeGroceryText(rawLabel) {
    parts = normalizedLabel
        .split(_partSplitRegExp)
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    matchedSynonymGroups = <List<String>>[
      for (final group in _synonymGroups)
        if (group.any(
          (term) =>
              normalizedLabel.contains(term) ||
              parts.any((part) => part == term || term.contains(part)),
        ))
          group,
    ];
  }

  final GroceryListItem item;
  final String normalizedLabel;
  late final List<String> parts;
  late final List<List<String>> matchedSynonymGroups;

  bool matchesNormalizedHaystack(String haystack) {
    if (normalizedLabel.isEmpty) return false;
    if (haystack.contains(normalizedLabel)) return true;
    for (final part in parts) {
      if (haystack.contains(part)) return true;
    }
    for (final group in matchedSynonymGroups) {
      if (group.any(haystack.contains)) return true;
    }
    return false;
  }
}

class _IndexedPromotion {
  _IndexedPromotion(this.promotion)
      : haystack = normalizeGroceryText(
          '${promotion.title} ${promotion.product ?? ''} ${promotion.brand ?? ''}',
        ),
        unitPrice = parseUnitPrice(promotion) {
    effectiveUnitValue =
        unitPrice?.unitPrice ?? promotion.promoPrice ?? double.infinity;
  }

  final Promotion promotion;
  final String haystack;
  final UnitPriceInfo? unitPrice;
  late final double effectiveUnitValue;
}

const List<String> quickStapleSuggestions = [
  'Lapte / Milk',
  'Unt / Butter',
  'Cafea / Coffee',
  'Ouă / Eggs',
  'Piept de pui / Chicken',
  'Cașcaval / Cheese',
  'Pâine / Bread',
  'Iaurt / Yogurt',
  'Ulei / Oil',
  'Făină / Flour',
  'Curcan / Turkey',
  'Carne de porc / Pork',
  'Șuncă / Ham',
  'Pește & Ton / Fish',
  'Burger / Grill',
  'Cartofi / Potatoes',
  'Ceapă / Onion',
  'Banane / Bananas',
  'Lămâi / Lemons',
  'Mango & Fructe / Fruit',
  'Sos Pesto / Pasta',
  'Cereale / Cereal',
  'Pizza / Frozen',
  'Ceai / Tea',
  'Apă / Water',
  'Bere / Beer',
  'Ciocolată / Chocolate',
  'Detergent rufe / Laundry',
  'Hârtie igienică / Paper',
  'Îngrijire / Personal care',
  'Hrană câini / Pet food',
  'Scule & Casă / DIY',
];

const List<List<String>> _synonymGroups = [
  ['lapte', 'milk', 'zuzu', 'napolact', 'pilos', 'olympus'],
  ['unt', 'butter', 'lurpak', 'president'],
  ['cafea', 'coffee', 'arabica', 'jacobs', 'lavazza', 'tchibo', 'doncafe', 'julius meinl'],
  ['oua', 'eggs', 'egg', 'ou'],
  ['pui', 'piept de pui', 'chicken', 'aripi', 'agricola'],
  ['cascaval', 'branza', 'cheese', 'cheddar', 'gouda', 'hochland', 'dalia', 'delaco', 'telemea'],
  ['paine', 'bread', 'sourdough', 'franzela', 'toast'],
  ['iaurt', 'yogurt', 'covalact', 'danone'],
  ['ulei', 'oil', 'masline', 'floarea soarelui', 'delphi'],
  ['faina', 'flour', 'raftul bunicii', 'malai', 'zahar'],
  ['curcan', 'turkey', 'penes'],
  ['porc', 'carne de porc', 'pork', 'spata', 'ceafa', 'cotlet'],
  ['sunca', 'ham', 'dulano', 'salam', 'mezeluri'],
  ['peste', 'fish', 'ton', 'tuna', 'pate', 'rio mare', 'somon'],
  ['burger', 'beyond', 'grill', 'mici', 'carnati'],
  ['cartofi', 'potatoes', 'potato'],
  ['ceapa', 'onion', 'usturoi'],
  ['banane', 'banana', 'bananas'],
  ['lamai', 'lamaie', 'lemon', 'lemons', 'portocale', 'citrus'],
  ['mango', 'fructe', 'fruit', 'dovleci', 'mere', 'mix fructe'],
  ['pesto', 'pasta', 'paste', 'barilla', 'sos', 'spaghete'],
  ['cereale', 'cereal', 'cheerios', 'nestle', 'cookies', 'musli'],
  ['pizza', 'frozen', 'vatra', 'k-classic'],
  ['ceai', 'tea', 'teekanne', 'chai'],
  ['apa', 'water', 'bucovina', 'borsec', 'suc'],
  ['bere', 'beer', 'perlenbacher', 'argus', 'carlsberg', 'heineken', 'ursus'],
  ['ciocolata', 'chocolate', 'praline', 'heidi', 'signature', 'dulciuri'],
  ['detergent', 'laundry', 'rufe', 'persil', 'ariel', 'savex', 'torre', 'k2r', 'balsam'],
  ['hartie', 'paper', 'hartie igienica', 'pariss', 'servetele', 'lavete', 'scotch brite'],
  ['ingrijire', 'personal care', 'rexona', 'gillette', 'sampon', 'sapun', 'deodorant'],
  ['caini', 'hrana', 'pet', 'pedigree', 'pisici'],
  ['scule', 'diy', 'casa', 'parkside', 'fierastrau', 'lipit', 'ghirlanda', 'cablu', 'statie meteo', 'smartwatch'],
];

class GroceryListItem {
  const GroceryListItem({
    required this.id,
    required this.label,
    this.quantity = 1,
    this.isWeeklyStaple = true,
    this.checked = false,
  });

  final String id;
  final String label;
  final int quantity;
  final bool isWeeklyStaple;
  final bool checked;

  GroceryListItem copyWith({
    String? label,
    int? quantity,
    bool? isWeeklyStaple,
    bool? checked,
  }) =>
      GroceryListItem(
        id: id,
        label: label ?? this.label,
        quantity: quantity ?? this.quantity,
        isWeeklyStaple: isWeeklyStaple ?? this.isWeeklyStaple,
        checked: checked ?? this.checked,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'quantity': quantity,
        'isWeeklyStaple': isWeeklyStaple,
        'checked': checked,
      };

  factory GroceryListItem.fromJson(Map<String, dynamic> json) =>
      GroceryListItem(
        id: json['id'] as String,
        label: json['label'] as String,
        quantity: (json['quantity'] as num?)?.toInt() ?? 1,
        isWeeklyStaple: (json['isWeeklyStaple'] as bool?) ?? true,
        checked: (json['checked'] as bool?) ?? false,
      );
}

String normalizeGroceryText(String raw) {
  const replacements = {
    'ă': 'a',
    'â': 'a',
    'î': 'i',
    'ș': 's',
    'ş': 's',
    'ț': 't',
    'ţ': 't',
  };
  final lower = raw.toLowerCase();
  final buffer = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    buffer.write(replacements[ch] ?? ch);
  }
  return buffer.toString().replaceAll(_multiSpaceRegExp, ' ').trim();
}

bool matchesGroceryItem(Promotion promotion, String itemLabel) {
  final normalizedLabel = normalizeGroceryText(itemLabel);
  if (normalizedLabel.isEmpty) return false;
  final haystack = normalizeGroceryText(
    '${promotion.title} ${promotion.product ?? ''} ${promotion.brand ?? ''}',
  );
  if (haystack.contains(normalizedLabel)) return true;

  final parts = normalizedLabel
      .split(_partSplitRegExp)
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  for (final part in parts) {
    if (haystack.contains(part)) return true;
  }

  for (final group in _synonymGroups) {
    final labelMatchesGroup = group.any(
      (term) =>
          normalizedLabel.contains(term) ||
          parts.any((part) => part == term || term.contains(part)),
    );
    if (labelMatchesGroup && group.any(haystack.contains)) {
      return true;
    }
  }
  return false;
}

double _effectiveUnitValue(Promotion promotion) =>
    parseUnitPrice(promotion)?.unitPrice ??
    promotion.promoPrice ??
    double.infinity;

double _savingsFor(Promotion promotion, int quantity) {
  final promo = promotion.promoPrice;
  final regular = promotion.regularPrice;
  if (promo == null || regular == null || regular <= promo) return 0;
  return (regular - promo) * quantity;
}

class StoreItemMatch {
  const StoreItemMatch({
    required this.item,
    required this.storeName,
    required this.promotion,
    this.unitPrice,
  });

  final GroceryListItem item;
  final String storeName;
  final Promotion promotion;
  final UnitPriceInfo? unitPrice;
}

class SingleStorePlan {
  const SingleStorePlan({
    required this.storeName,
    required this.matches,
    required this.totalItems,
    required this.totalPromoPrice,
    required this.totalRegularPrice,
    required this.totalSaved,
    required this.currency,
    required this.unitValueScore,
  });

  final String storeName;
  final List<StoreItemMatch> matches;
  final int totalItems;
  final double totalPromoPrice;
  final double totalRegularPrice;
  final double totalSaved;
  final String currency;
  final double unitValueScore;

  int get matchedCount => matches.length;
}

class TwoStorePlan {
  const TwoStorePlan({
    required this.firstStore,
    required this.secondStore,
    required this.matches,
    required this.totalItems,
    required this.totalPromoPrice,
    required this.totalSaved,
    required this.extraSavedVsOneStop,
    required this.extraItemsCovered,
    required this.currency,
    required this.unitValueScore,
  });

  final String firstStore;
  final String secondStore;
  final List<StoreItemMatch> matches;
  final int totalItems;
  final double totalPromoPrice;
  final double totalSaved;
  final double extraSavedVsOneStop;
  final int extraItemsCovered;
  final String currency;
  final double unitValueScore;

  int get matchedCount => matches.length;
}

class BasketComparison {
  const BasketComparison({
    required this.bestByItemId,
    this.bestOneStop,
    this.bestTwoStore,
  });

  final Map<String, StoreItemMatch> bestByItemId;
  final SingleStorePlan? bestOneStop;
  final TwoStorePlan? bestTwoStore;
}

abstract final class BasketOptimizer {
  static BasketComparison compare(
    List<GroceryListItem> items,
    List<Promotion> promotions,
  ) {
    final activeItems = items.where((item) => !item.checked).toList();
    final targetItems = activeItems.isNotEmpty ? activeItems : items;
    if (targetItems.isEmpty || promotions.isEmpty) {
      return const BasketComparison(bestByItemId: {});
    }

    final compiledItems = targetItems
        .map((item) => _CompiledGroceryMatcher(item, item.label))
        .toList(growable: false);

    // Group promotions by chain/store and deduplicate identical chain-wide
    // offers (same normalized title + promoPrice) while pre-computing each
    // promotion's normalized search haystack and unit price once.
    final byStore = <String, List<_IndexedPromotion>>{};
    final seenByStore = <String, Set<String>>{};
    for (final promotion in promotions) {
      final price = promotion.promoPrice;
      if (price == null) continue;
      final store = (promotion.chainName?.trim().isNotEmpty ?? false)
          ? promotion.chainName!.trim()
          : ((promotion.storeName?.trim().isNotEmpty ?? false)
              ? promotion.storeName!.trim()
              : 'Store');
      final dedupKey =
          '${promotion.title.trim().toLowerCase()}|${price.toStringAsFixed(2)}';
      final storeSeen = seenByStore.putIfAbsent(store, () => <String>{});
      if (!storeSeen.add(dedupKey)) continue;
      byStore.putIfAbsent(store, () => <_IndexedPromotion>[]).add(
            _IndexedPromotion(promotion),
          );
    }

    final bestPerStoreAndItem = <String, Map<String, StoreItemMatch>>{};
    final bestOverallByItem = <String, StoreItemMatch>{};
    final bestOverallUnitValue = <String, double>{};

    for (final entry in byStore.entries) {
      final storeName = entry.key;
      final storePromos = entry.value;
      final itemMap = <String, StoreItemMatch>{};
      for (final matcher in compiledItems) {
        _IndexedPromotion? best;
        for (final indexed in storePromos) {
          if (!matcher.matchesNormalizedHaystack(indexed.haystack)) continue;
          if (best == null ||
              indexed.effectiveUnitValue < best.effectiveUnitValue) {
            best = indexed;
          }
        }
        if (best == null) continue;
        final match = StoreItemMatch(
          item: matcher.item,
          storeName: storeName,
          promotion: best.promotion,
          unitPrice: best.unitPrice,
        );
        itemMap[matcher.item.id] = match;

        final prevBestVal = bestOverallUnitValue[matcher.item.id];
        if (prevBestVal == null || best.effectiveUnitValue < prevBestVal) {
          bestOverallUnitValue[matcher.item.id] = best.effectiveUnitValue;
          bestOverallByItem[matcher.item.id] = match;
        }
      }
      if (itemMap.isNotEmpty) {
        bestPerStoreAndItem[storeName] = itemMap;
      }
    }

    final singlePlans = <SingleStorePlan>[];
    for (final entry in bestPerStoreAndItem.entries) {
      final matches = entry.value.values.toList(growable: false);
      var promoTotal = 0.0;
      var regularTotal = 0.0;
      var savedTotal = 0.0;
      var unitScore = 0.0;
      var currency = 'RON';
      for (final match in matches) {
        final qty = match.item.quantity;
        final promo = match.promotion.promoPrice ?? 0;
        final regular = match.promotion.regularPrice ?? promo;
        promoTotal += promo * qty;
        regularTotal += regular * qty;
        savedTotal += _savingsFor(match.promotion, qty);
        unitScore += _effectiveUnitValue(match.promotion) * qty;
        currency = match.promotion.currency ?? currency;
      }
      singlePlans.add(
        SingleStorePlan(
          storeName: entry.key,
          matches: matches,
          totalItems: targetItems.length,
          totalPromoPrice: promoTotal,
          totalRegularPrice: regularTotal,
          totalSaved: savedTotal,
          currency: currency,
          unitValueScore: unitScore,
        ),
      );
    }

    singlePlans.sort((a, b) {
      final countCmp = b.matchedCount.compareTo(a.matchedCount);
      if (countCmp != 0) return countCmp;
      final unitCmp = a.unitValueScore.compareTo(b.unitValueScore);
      if (unitCmp != 0) return unitCmp;
      final savedCmp = b.totalSaved.compareTo(a.totalSaved);
      if (savedCmp != 0) return savedCmp;
      return a.totalPromoPrice.compareTo(b.totalPromoPrice);
    });

    final bestOneStop = singlePlans.isEmpty ? null : singlePlans.first;

    TwoStorePlan? bestTwoStore;
    final storeNames = bestPerStoreAndItem.keys.toList(growable: false);
    if (storeNames.length >= 2 && bestOneStop != null) {
      final twoPlans = <TwoStorePlan>[];
      for (var i = 0; i < storeNames.length; i++) {
        for (var j = i + 1; j < storeNames.length; j++) {
          final firstStore = storeNames[i];
          final secondStore = storeNames[j];
          final firstMap = bestPerStoreAndItem[firstStore]!;
          final secondMap = bestPerStoreAndItem[secondStore]!;
          final combined = <StoreItemMatch>[];
          var promoTotal = 0.0;
          var savedTotal = 0.0;
          var unitScore = 0.0;
          var currency = bestOneStop.currency;

          for (final item in targetItems) {
            final m1 = firstMap[item.id];
            final m2 = secondMap[item.id];
            if (m1 == null && m2 == null) continue;
            final chosen = m1 == null
                ? m2!
                : (m2 == null
                    ? m1
                    : (_effectiveUnitValue(m1.promotion) <=
                            _effectiveUnitValue(m2.promotion)
                        ? m1
                        : m2));
            combined.add(chosen);
            final qty = item.quantity;
            promoTotal += (chosen.promotion.promoPrice ?? 0) * qty;
            savedTotal += _savingsFor(chosen.promotion, qty);
            unitScore += _effectiveUnitValue(chosen.promotion) * qty;
            currency = chosen.promotion.currency ?? currency;
          }

          if (combined.isEmpty) continue;
          final usesBothStores =
              combined.map((m) => m.storeName).toSet().length == 2;
          if (!usesBothStores) continue;

          twoPlans.add(
            TwoStorePlan(
              firstStore: firstStore,
              secondStore: secondStore,
              matches: combined,
              totalItems: targetItems.length,
              totalPromoPrice: promoTotal,
              totalSaved: savedTotal,
              extraSavedVsOneStop: savedTotal - bestOneStop.totalSaved,
              extraItemsCovered: combined.length - bestOneStop.matchedCount,
              currency: currency,
              unitValueScore: unitScore,
            ),
          );
        }
      }

      twoPlans.sort((a, b) {
        final countCmp = b.matchedCount.compareTo(a.matchedCount);
        if (countCmp != 0) return countCmp;
        final unitCmp = a.unitValueScore.compareTo(b.unitValueScore);
        if (unitCmp != 0) return unitCmp;
        return b.totalSaved.compareTo(a.totalSaved);
      });
      if (twoPlans.isNotEmpty) {
        bestTwoStore = twoPlans.first;
      }
    }

    return BasketComparison(
      bestByItemId: bestOverallByItem,
      bestOneStop: bestOneStop,
      bestTwoStore: bestTwoStore,
    );
  }
}

class SmartBasketPanel extends ConsumerStatefulWidget {
  const SmartBasketPanel({
    required this.promotions,
    required this.onPromotionTap,
    super.key,
  });

  final List<Promotion> promotions;
  final ValueChanged<Promotion> onPromotionTap;

  @override
  ConsumerState<SmartBasketPanel> createState() => _SmartBasketPanelState();
}

class _SmartBasketPanelState extends ConsumerState<SmartBasketPanel> {
  final TextEditingController _controller = TextEditingController();
  List<GroceryListItem> _items = const [];
  bool _loading = true;
  bool _showAllSuggestions = false;
  int _itemsRevision = 0;
  int _cachedComparisonRevision = -1;
  List<Promotion>? _cachedComparisonPromotions;
  BasketComparison? _cachedComparison;

  BasketComparison get _comparison {
    final cached = _cachedComparison;
    if (cached != null &&
        _cachedComparisonRevision == _itemsRevision &&
        identical(_cachedComparisonPromotions, widget.promotions)) {
      return cached;
    }
    final computed = BasketOptimizer.compare(_items, widget.promotions);
    _cachedComparison = computed;
    _cachedComparisonRevision = _itemsRevision;
    _cachedComparisonPromotions = widget.promotions;
    return computed;
  }

  static const _defaultItems = [
    GroceryListItem(id: 'staple-lapte', label: 'Lapte / Milk'),
    GroceryListItem(id: 'staple-unt', label: 'Unt / Butter'),
    GroceryListItem(id: 'staple-cafea', label: 'Cafea / Coffee'),
    GroceryListItem(id: 'staple-oua', label: 'Ouă / Eggs'),
    GroceryListItem(id: 'staple-pui', label: 'Piept de pui / Chicken'),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_loadItems());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    try {
      final raw = await ref
          .read(appDatabaseProvider)
          .readPreference(_groceryListStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        if (!mounted) return;
        setState(() {
          _items = decoded
              .map((row) =>
                  GroceryListItem.fromJson(Map<String, dynamic>.from(row as Map)))
              .toList();
          _itemsRevision++;
          _loading = false;
        });
        return;
      }
    } on Exception {
      // Fall back to default weekly staples on first launch.
    }
    if (!mounted) return;
    setState(() {
      _items = [..._defaultItems];
      _itemsRevision++;
      _loading = false;
    });
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      await ref.read(appDatabaseProvider).writePreference(
            _groceryListStorageKey,
            jsonEncode(_items.map((item) => item.toJson()).toList()),
          );
    } on Exception {
      // Non-fatal persistence failure.
    }
  }

  void _addItem(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return;
    final normalized = normalizeGroceryText(trimmed);
    final existingIndex = _items.indexWhere(
      (item) => normalizeGroceryText(item.label) == normalized,
    );
    setState(() {
      if (existingIndex >= 0) {
        final existing = _items[existingIndex];
        final updated = [..._items];
        updated[existingIndex] = existing.copyWith(
          quantity: existing.quantity + 1,
          checked: false,
        );
        _items = updated;
      } else {
        _items = [
          GroceryListItem(
            id: 'item-${DateTime.now().microsecondsSinceEpoch}',
            label: trimmed,
            isWeeklyStaple: true,
          ),
          ..._items,
        ];
      }
      _itemsRevision++;
    });
    _controller.clear();
    unawaited(_persist());
  }

  void _toggleChecked(GroceryListItem item) {
    setState(() {
      _items = _items
          .map((e) => e.id == item.id ? e.copyWith(checked: !e.checked) : e)
          .toList();
      _itemsRevision++;
    });
    unawaited(_persist());
  }

  void _toggleStaple(GroceryListItem item) {
    setState(() {
      _items = _items
          .map((e) => e.id == item.id
              ? e.copyWith(isWeeklyStaple: !e.isWeeklyStaple)
              : e)
          .toList();
      _itemsRevision++;
    });
    unawaited(_persist());
  }

  void _removeItem(GroceryListItem item) {
    setState(() {
      _items = _items.where((e) => e.id != item.id).toList();
      _itemsRevision++;
    });
    unawaited(_persist());
  }

  void _resetTripKeepStaples() {
    setState(() {
      _items = _items
          .where((item) => item.isWeeklyStaple)
          .map((item) => item.copyWith(checked: false))
          .toList();
      _itemsRevision++;
    });
    unawaited(_persist());
  }

  @override
  Widget build(BuildContext context) {
    final comparison = _comparison;
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      elevation: 8,
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Smart Grocery Basket',
                              style: theme.textTheme.titleLarge),
                          Text(
                            'Comparing ${widget.promotions.length} nearby offers by unit price (RON/kg, RON/L)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                      TextButton.icon(
                        onPressed:
                            _items.isEmpty ? null : _resetTripKeepStaples,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Reset trip'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.done,
                    onSubmitted: _addItem,
                    decoration: InputDecoration(
                      hintText: 'Add grocery item (e.g. unt, lapte, coffee)',
                      prefixIcon: const Icon(Icons.add_shopping_cart),
                      suffixIcon: IconButton(
                        tooltip: 'Add item',
                        onPressed: () => _addItem(_controller.text),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  if (MediaQuery.of(context).viewInsets.bottom <= 80) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Quick add staples (${quickStapleSuggestions.length})',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.72),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            setState(() =>
                                _showAllSuggestions = !_showAllSuggestions);
                          },
                          icon: Icon(
                            _showAllSuggestions
                                ? Icons.expand_less
                                : Icons.grid_view_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _showAllSuggestions ? 'Hide catalog' : 'Browse all',
                          ),
                        ),
                      ],
                    ),
                    if (_showAllSuggestions)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final staple in quickStapleSuggestions)
                                ActionChip(
                                  avatar: const Icon(Icons.add, size: 16),
                                  label: Text(staple),
                                  onPressed: () => _addItem(staple),
                                ),
                            ],
                          ),
                        ),
                      )
                    else
                      SizedBox(
                        height: MediaQuery.textScalerOf(context)
                            .scale(44)
                            .clamp(44.0, 88.0),
                        child: ListView.separated(
                          addAutomaticKeepAlives: false,
                          scrollDirection: Axis.horizontal,
                          itemCount: quickStapleSuggestions.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final staple = quickStapleSuggestions[index];
                            return ActionChip(
                              avatar: const Icon(Icons.add, size: 16),
                              label: Text(staple),
                              onPressed: () => _addItem(staple),
                            );
                          },
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    if (comparison.bestOneStop case final oneStop?)
                      RepaintBoundary(child: _BestOneStopCard(plan: oneStop)),
                    if (comparison.bestTwoStore case final twoStore?) ...[
                      const SizedBox(height: 10),
                      RepaintBoundary(child: _BestTwoStoreCard(plan: twoStore)),
                    ],
                    if (comparison.bestOneStop == null && _items.isNotEmpty) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            'No matching promo offers in this radius yet. Widen search radius or pick Satu Mare / Baia Mare / Cluj-Napoca.',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Your grocery list (${_items.length})',
                      style: theme.textTheme.titleMedium,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!_loading)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                addAutomaticKeepAlives: false,
                itemCount: _items.length,
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final match = comparison.bestByItemId[item.id];
                  return RepaintBoundary(
                    child: _GroceryChecklistTile(
                      key: ValueKey('basket-${item.id}'),
                      item: item,
                      bestMatch: match,
                      onToggleChecked: () => _toggleChecked(item),
                      onToggleStaple: () => _toggleStaple(item),
                      onDelete: () => _removeItem(item),
                      onOfferTap: match == null
                          ? null
                          : () => widget.onPromotionTap(match.promotion),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _BestOneStopCard extends StatelessWidget {
  const _BestOneStopCard({required this.plan});
  final SingleStorePlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: AppTheme.accentSurface(context),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.storefront, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Best 1-Stop Store: ${plan.storeName}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  '${plan.matchedCount}/${plan.totalItems} items',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Basket: ${plan.currency} ${plan.totalPromoPrice.toStringAsFixed(2)}'
              ' · Saved ${plan.currency} ${plan.totalSaved.toStringAsFixed(2)} vs regular',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BestTwoStoreCard extends StatelessWidget {
  const _BestTwoStoreCard({required this.plan});
  final TwoStorePlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byStore = <String, List<String>>{};
    for (final match in plan.matches) {
      byStore.putIfAbsent(match.storeName, () => []).add(match.item.label);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.compare_arrows, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Best 2-Store Combo: ${plan.firstStore} + ${plan.secondStore}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  '${plan.matchedCount}/${plan.totalItems} items',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Total: ${plan.currency} ${plan.totalPromoPrice.toStringAsFixed(2)}'
              ' · Saved ${plan.currency} ${plan.totalSaved.toStringAsFixed(2)}'
              ' (${plan.extraItemsCovered > 0 ? '+${plan.extraItemsCovered} items, ' : ''}'
              '${plan.extraSavedVsOneStop >= 0 ? '+${plan.currency} ${plan.extraSavedVsOneStop.toStringAsFixed(2)} extra saved' : 'split trip'})',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            for (final entry in byStore.entries)
              Text(
                '• ${entry.key}: ${entry.value.join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}

class _GroceryChecklistTile extends StatelessWidget {
  const _GroceryChecklistTile({
    required this.item,
    required this.bestMatch,
    required this.onToggleChecked,
    required this.onToggleStaple,
    required this.onDelete,
    this.onOfferTap,
    super.key,
  });

  final GroceryListItem item;
  final StoreItemMatch? bestMatch;
  final VoidCallback onToggleChecked;
  final VoidCallback onToggleStaple;
  final VoidCallback onDelete;
  final VoidCallback? onOfferTap;

  @override
  Widget build(BuildContext context) {
    final match = bestMatch;
    final subtitle = match == null
        ? 'No active promo matched nearby'
        : '${match.storeName} · ${match.promotion.currency ?? 'RON'} '
            '${match.promotion.promoPrice?.toStringAsFixed(2) ?? '—'}'
            '${match.unitPrice == null ? '' : ' (${match.unitPrice!.formatted})'}';
    return Card(
      child: ListTile(
        leading: Checkbox(
          value: item.checked,
          onChanged: (_) => onToggleChecked(),
        ),
        title: Text(
          item.quantity > 1 ? '${item.label} ×${item.quantity}' : item.label,
          style: TextStyle(
            decoration: item.checked ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(subtitle),
        onTap: onOfferTap,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: item.isWeeklyStaple
                  ? 'Weekly staple (kept on reset)'
                  : 'One-off item',
              onPressed: onToggleStaple,
              icon: Icon(
                item.isWeeklyStaple ? Icons.push_pin : Icons.push_pin_outlined,
                size: 19,
              ),
            ),
            IconButton(
              tooltip: 'Remove ${item.label}',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline, size: 19),
            ),
          ],
        ),
      ),
    );
  }
}
