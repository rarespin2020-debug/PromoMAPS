import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../features/promotions/promotion_category.dart';
import 'models/promotion.dart';
import 'repositories/promotion_repository.dart';

final RegExp _multiSpaceRegExp = RegExp(r'\s+');

/// Strips Romanian diacritics and punctuation so queries like "oua", "lamai",
/// "spata", or "paracetamol" match cleanly regardless of keyboard layout.
String normalizeSearchText(String raw) {
  const replacements = {
    'ă': 'a',
    'â': 'a',
    'î': 'i',
    'ș': 's',
    'ş': 's',
    'ț': 't',
    'ţ': 't',
    'é': 'e',
    'è': 'e',
    'á': 'a',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ö': 'o',
  };
  final lower = raw.toLowerCase();
  final buffer = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    final mapped = replacements[ch] ?? ch;
    final code = mapped.codeUnitAt(0);
    final isAlnum =
        (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || ch == ' ';
    buffer.write(isAlnum ? mapped : ' ');
  }
  return buffer.toString().replaceAll(_multiSpaceRegExp, ' ').trim();
}

const List<List<String>> _bilingualSynonymGroups = [
  ['lapte', 'milk', 'zuzu', 'napolact', 'olympus', 'pilos'],
  ['unt', 'butter', 'lurpak', 'president'],
  ['oua', 'eggs', 'egg', 'ou'],
  ['paine', 'bread', 'franzela', 'bagheta', 'toast'],
  ['cafea', 'coffee', 'jacobs', 'lavazza', 'doncafe', 'tchibo', 'julius meinl'],
  ['ceai', 'tea', 'teekanne', 'chai'],
  ['pui', 'chicken', 'piept de pui', 'aripi', 'agricola'],
  ['porc', 'pork', 'spata', 'ceafa', 'cotlet'],
  ['vita', 'beef', 'manzat'],
  ['curcan', 'turkey', 'penes'],
  ['sunca', 'ham', 'dulano'],
  ['peste', 'fish', 'somon', 'salmon', 'ton', 'tuna'],
  ['cascaval', 'branza', 'cheese', 'telemea', 'dalia', 'delaco', 'hochland'],
  ['iaurt', 'yogurt', 'covalact', 'danone'],
  ['smantana', 'sour cream'],
  ['ulei', 'oil', 'masline', 'olive oil', 'delphi'],
  ['faina', 'flour', 'raftul bunicii'],
  ['zahar', 'sugar'],
  ['orez', 'rice'],
  ['paste', 'pasta', 'spaghete', 'barilla', 'pesto'],
  ['cartofi', 'potatoes', 'potato'],
  ['rosii', 'tomatoes', 'tomato'],
  ['castraveti', 'cucumbers', 'cucumber'],
  ['ceapa', 'onion'],
  ['usturoi', 'garlic'],
  ['mere', 'apples', 'apple'],
  ['banane', 'bananas', 'banana'],
  ['lamai', 'lamaie', 'lemons', 'lemon'],
  ['portocale', 'oranges', 'orange'],
  ['apa', 'water', 'bucovina', 'borsec', 'dorna'],
  ['bere', 'beer', 'perlenbacher', 'argus', 'carlsberg', 'heineken', 'ursus'],
  ['vin', 'wine'],
  ['ciocolata', 'chocolate', 'milka', 'heidi', 'praline', 'nutella'],
  ['cereale', 'cereal', 'cheerios', 'nestle'],
  ['detergent', 'laundry', 'persil', 'ariel', 'savex', 'torre', 'fairy'],
  ['hartie igienica', 'toilet paper', 'pariss', 'zewa'],
  ['sampon', 'shampoo'],
  ['sapun', 'soap'],
  ['pasta de dinti', 'toothpaste', 'colgate', 'sensodyne'],
  ['scutece', 'diapers', 'pampers'],
  ['paracetamol', 'acetaminophen', 'painkiller'],
  ['ibuprofen', 'nurofen', 'advil'],
  ['aspirina', 'aspirin'],
  ['vitamina', 'vitamin', 'vitamine', 'vitamins'],
  ['plasturi', 'bandaid', 'band aids', 'bandaj', 'bandage'],
  ['incarcator', 'charger', 'cablu usb', 'usb c', 'lightning'],
  ['casti', 'headphones', 'earbuds', 'airpods'],
  ['baterii', 'batteries', 'battery', 'duracell'],
  ['tastatura', 'keyboard'],
  ['bormasina', 'drill', 'surubelnita', 'screwdriver', 'ciocan', 'hammer'],
  ['bec', 'bulb', 'led'],
  ['prelungitor', 'extension cord', 'power strip'],
  ['vopsea', 'paint', 'lavabila'],
  ['perna', 'pillow', 'pilota', 'duvet', 'lenjerie', 'bedding'],
  ['adidasi', 'sneakers', 'pantofi', 'shoes', 'bocanci', 'boots'],
  ['geaca', 'jacket', 'tricou', 'tshirt', 'blugi', 'jeans', 'haine', 'clothes'],
  ['bicicleta', 'bicycle', 'bike'],
  ['hrana pisici', 'cat food', 'nisip pisici', 'cat litter', 'whiskas'],
  ['hrana caini', 'dog food', 'pedigree', 'lesa', 'leash'],
  ['carte', 'book', 'caiet', 'notebook', 'pix', 'pen'],
];

/// Diacritic-insensitive + bilingual substring/synonym match used by both
/// active promotion search and regular item search.
bool matchesSearchQuery(String haystack, String query) {
  final normQuery = normalizeSearchText(query);
  if (normQuery.isEmpty) return true;
  final normHaystack = normalizeSearchText(haystack);
  if (normHaystack.contains(normQuery)) return true;

  // Check synonym group expansion for the full query or individual tokens.
  for (final group in _bilingualSynonymGroups) {
    if (group.any((syn) => syn == normQuery || normQuery.contains(syn))) {
      if (group.any((syn) => normHaystack.contains(syn))) {
        return true;
      }
    }
  }

  final tokens = normQuery.split(' ').where((t) => t.length >= 2).toList();
  if (tokens.length > 1) {
    return tokens.every((token) {
      if (normHaystack.contains(token)) return true;
      for (final group in _bilingualSynonymGroups) {
        if (group.contains(token) &&
            group.any((syn) => normHaystack.contains(syn))) {
          return true;
        }
      }
      return false;
    });
  }
  return false;
}

class VerifiedStore {
  const VerifiedStore({
    required this.id,
    required this.name,
    required this.chainName,
    required this.shopType,
    required this.address,
    required this.city,
    required this.latitude,
    required this.longitude,
    this.source = 'OpenStreetMap',
    this.openingHours,
  });

  final String id;
  final String name;
  final String chainName;
  final String shopType;
  final String address;
  final String city;
  final double latitude;
  final double longitude;
  final String source;
  final Map<String, dynamic>? openingHours;

  String get shopTypeLabel {
    switch (shopType) {
      case 'pharmacy':
        return 'Pharmacy';
      case 'electronics':
      case 'mobile_phone':
      case 'computer':
        return 'Electronics store';
      case 'doityourself':
      case 'hardware':
        return 'Home & DIY store';
      case 'furniture':
        return 'Home & furniture';
      case 'chemist':
      case 'cosmetics':
        return 'Drugstore & personal care';
      case 'pet':
        return 'Pet shop';
      case 'sports':
        return 'Sports store';
      case 'shoes':
        return 'Shoe store';
      case 'clothes':
        return 'Clothing store';
      case 'books':
      case 'stationery':
        return 'Bookstore & stationery';
      case 'bakery':
        return 'Bakery';
      default:
        return 'Supermarket';
    }
  }

  factory VerifiedStore.fromJson(Map<String, dynamic> json) => VerifiedStore(
        id: json['id'] as String,
        name: (json['name'] as String?) ?? 'Store',
        chainName: (json['chain_name'] as String?) ??
            (json['name'] as String?) ??
            'Store',
        shopType: (json['shop_type'] as String?) ?? 'supermarket',
        address: (json['address'] as String?) ?? '',
        city: (json['city'] as String?) ?? '',
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        source: (json['source'] as String?) ?? 'OpenStreetMap',
      );
}

class RegularCatalogItem {
  const RegularCatalogItem({
    required this.id,
    required this.name,
    required this.department,
    required this.category,
    required this.shopTypes,
    required this.keywords,
  });

  final String id;
  final String name;
  final String department;
  final PromotionCategory category;
  final List<String> shopTypes;
  final List<String> keywords;
}

class ItemStoreMatch {
  const ItemStoreMatch({
    required this.itemName,
    required this.searchedQuery,
    required this.department,
    required this.category,
    required this.store,
    required this.distanceMeters,
    required this.isNearest,
    required this.availabilityNote,
  });

  final String itemName;
  final String searchedQuery;
  final String department;
  final PromotionCategory category;
  final VerifiedStore store;
  final double distanceMeters;
  final bool isNearest;
  final String availabilityNote;

  /// Converts a regular-stock store match into a display-only map marker
  /// (never persisted as an active discounted promotion).
  Promotion toMapPromotion() {
    final normQ = normalizeSearchText(searchedQuery).replaceAll(' ', '-');
    return Promotion(
      id: 'regular:${store.id}:$normQ',
      title: itemName,
      product: searchedQuery.trim(),
      description: availabilityNote,
      createdAt: DateTime.now().toUtc(),
      latitude: store.latitude,
      longitude: store.longitude,
      category: category.value,
      sourceType: 'regular_stock',
      chainName: store.chainName,
      storeId: store.id,
      storeName: store.name,
      storeAddress: store.address,
      openingHours: store.openingHours,
      checkStoreAvailability: true,
      distanceMeters: distanceMeters,
    );
  }
}

class _LiveShopCacheEntry {
  _LiveShopCacheEntry(this.stores, this.storedAt);
  final List<VerifiedStore> stores;
  final DateTime storedAt;
}

class ItemStoreFinder {
  ItemStoreFinder({
    http.Client? httpClient,
    bool enableLiveOsmFallback = true,
  })  : _httpClient = httpClient ?? _sharedHttpClient,
        _enableLiveOsmFallback = enableLiveOsmFallback;

  static final http.Client _sharedHttpClient = http.Client();
  static List<VerifiedStore>? _bundledStoresCache;
  static final Map<String, _LiveShopCacheEntry> _liveOsmCache = {};
  static final Map<String, Future<List<VerifiedStore>>> _inflightOsm = {};
  static DateTime? _osmBackoffUntil;

  final http.Client _httpClient;
  final bool _enableLiveOsmFallback;

  /// 105+ regular everyday items (Romanian + English) so specific item
  /// searches find the nearest shop even when no discount is active.
  static const List<RegularCatalogItem> catalogItems = [
    // Dairy & Eggs
    RegularCatalogItem(
      id: 'reg-milk',
      name: 'Lapte / Milk',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['lapte', 'milk', 'zuzu', 'napolact', 'olympus', 'pilos', 'alpro', 'lapte ovaz', 'oat milk'],
    ),
    RegularCatalogItem(
      id: 'reg-butter',
      name: 'Unt 82% / Butter',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['unt', 'butter', 'lurpak', 'president', 'kerrigold', 'margarina', 'rama'],
    ),
    RegularCatalogItem(
      id: 'reg-eggs',
      name: 'Ouă / Eggs',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['oua', 'eggs', 'egg', 'ou', 'cofraj oua'],
    ),
    RegularCatalogItem(
      id: 'reg-yogurt',
      name: 'Iaurt / Yogurt',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['iaurt', 'yogurt', 'covalact', 'danone', 'activia', 'kefir', 'sana', 'ayran'],
    ),
    RegularCatalogItem(
      id: 'reg-sour-cream',
      name: 'Smântână / Sour cream',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['smantana', 'sour cream', 'frisca', 'heavy cream'],
    ),
    RegularCatalogItem(
      id: 'reg-cheese',
      name: 'Cașcaval & Brânză / Cheese',
      department: 'Dairy & Eggs',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['cascaval', 'branza', 'cheese', 'telemea', 'feta', 'mozzarella', 'parmezan', 'cheddar', 'gouda', 'hochland', 'delaco', 'philadelphia', 'mascarpone', 'ricotta'],
    ),
    // Bakery & Grains
    RegularCatalogItem(
      id: 'reg-bread',
      name: 'Pâine / Bread',
      department: 'Bakery',
      category: PromotionCategory.groceries,
      shopTypes: ['bakery', 'supermarket', 'convenience'],
      keywords: ['paine', 'bread', 'franzela', 'bagheta', 'baguette', 'toast', 'chifle', 'covrigi', 'croissant', 'cozonac'],
    ),
    RegularCatalogItem(
      id: 'reg-flour',
      name: 'Făină & Mălai / Flour',
      department: 'Baking & Pantry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['faina', 'flour', 'malai', 'cornmeal', 'gris', 'drojdie', 'yeast', 'praf de copt', 'baking powder'],
    ),
    RegularCatalogItem(
      id: 'reg-rice',
      name: 'Orez / Rice',
      department: 'Grains & Pantry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['orez', 'rice', 'basmati', 'quinoa', 'couscous', 'bulgur'],
    ),
    RegularCatalogItem(
      id: 'reg-pasta',
      name: 'Paste & Spaghete / Pasta',
      department: 'Grains & Pantry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['paste', 'pasta', 'spaghete', 'spaghetti', 'penne', 'fusilli', 'barilla', 'macaroane', 'taitei', 'noodles', 'pesto'],
    ),
    RegularCatalogItem(
      id: 'reg-cereal',
      name: 'Cereale & Ovăz / Cereal & Oats',
      department: 'Breakfast',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['cereale', 'cereal', 'ovaz', 'oats', 'musli', 'granola', 'cheerios', 'cornflakes', 'nestle'],
    ),
    // Meat, Deli & Fish
    RegularCatalogItem(
      id: 'reg-chicken',
      name: 'Carne de pui / Chicken',
      department: 'Meat & Poultry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket'],
      keywords: ['pui', 'chicken', 'piept de pui', 'pulpe pui', 'aripi pui', 'agricola'],
    ),
    RegularCatalogItem(
      id: 'reg-pork',
      name: 'Carne de porc / Pork',
      department: 'Meat & Poultry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket'],
      keywords: ['porc', 'pork', 'spata', 'ceafa', 'cotlet', 'carne tocata', 'mici', 'mititei', 'costita'],
    ),
    RegularCatalogItem(
      id: 'reg-beef',
      name: 'Carne de vită / Beef',
      department: 'Meat & Poultry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket'],
      keywords: ['vita', 'beef', 'manzat', 'steak', 'antricot', 'burger'],
    ),
    RegularCatalogItem(
      id: 'reg-turkey',
      name: 'Carne de curcan / Turkey',
      department: 'Meat & Poultry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket'],
      keywords: ['curcan', 'turkey', 'penes'],
    ),
    RegularCatalogItem(
      id: 'reg-deli',
      name: 'Mezeluri, Șuncă & Salam / Deli',
      department: 'Deli',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['sunca', 'ham', 'salam', 'salami', 'carnati', 'sausages', 'crenvursti', 'bacon', 'kaizer', 'pastrama', 'mezeluri'],
    ),
    RegularCatalogItem(
      id: 'reg-fish',
      name: 'Pește, Somon & Ton / Fish & Seafood',
      department: 'Fish & Seafood',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket'],
      keywords: ['peste', 'fish', 'somon', 'salmon', 'ton', 'tuna', 'macrou', 'pastrav', 'creveti', 'shrimp', 'rio mare', 'icre'],
    ),
    // Fruit & Vegetables
    RegularCatalogItem(
      id: 'reg-tomatoes',
      name: 'Roșii / Tomatoes',
      department: 'Fresh Produce',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['rosii', 'tomatoes', 'tomato', 'cherry'],
    ),
    RegularCatalogItem(
      id: 'reg-cucumbers',
      name: 'Castraveți & Ardei / Vegetables',
      department: 'Fresh Produce',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['castraveti', 'cucumber', 'ardei', 'peppers', 'morcovi', 'carrots', 'salata', 'lettuce', 'varza', 'broccoli', 'dovlecel', 'ciuperci', 'mushrooms', 'spanac', 'legume'],
    ),
    RegularCatalogItem(
      id: 'reg-potatoes',
      name: 'Cartofi, Ceapă & Usturoi / Root Veg',
      department: 'Fresh Produce',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['cartofi', 'potatoes', 'potato', 'ceapa', 'onion', 'usturoi', 'garlic'],
    ),
    RegularCatalogItem(
      id: 'reg-fruits',
      name: 'Fructe proaspete / Fresh Fruit',
      department: 'Fresh Produce',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['banane', 'bananas', 'mere', 'apples', 'portocale', 'oranges', 'lamai', 'lemons', 'avocado', 'mango', 'capsuni', 'strawberries', 'struguri', 'grapes', 'pere', 'kiwi', 'pepene', 'fructe', 'fruit'],
    ),
    // Pantry & Spreads
    RegularCatalogItem(
      id: 'reg-oil',
      name: 'Ulei / Cooking Oil',
      department: 'Pantry & Cooking',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['ulei', 'oil', 'ulei de masline', 'olive oil', 'floarea soarelui', 'otet', 'vinegar'],
    ),
    RegularCatalogItem(
      id: 'reg-sugar-salt',
      name: 'Zahăr, Sare & Condimente / Spices',
      department: 'Pantry & Cooking',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['zahar', 'sugar', 'sare', 'salt', 'piper', 'pepper', 'boia', 'condimente', 'spices', 'scortisoara', 'vegeta'],
    ),
    RegularCatalogItem(
      id: 'reg-sauces',
      name: 'Ketchup, Muștar, Maioneză & Sosuri',
      department: 'Pantry & Condiments',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['ketchup', 'mustar', 'mustard', 'maioneza', 'mayonnaise', 'bulion', 'sos rosii', 'tomato sauce', 'sos soia', 'soy sauce', 'tabasco'],
    ),
    RegularCatalogItem(
      id: 'reg-spreads',
      name: 'Nutella, Miere & Gem / Spreads',
      department: 'Breakfast & Spreads',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['nutella', 'crema ciocolata', 'miere', 'honey', 'gem', 'jam', 'dulceata', 'unt de arahide', 'peanut butter', 'finotti'],
    ),
    RegularCatalogItem(
      id: 'reg-canned',
      name: 'Conserve, Fasole & Porumb / Canned',
      department: 'Pantry',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['fasole', 'beans', 'porumb', 'corn', 'mazare', 'peas', 'naut', 'chickpeas', 'masline', 'olives', 'muraturi', 'pate', 'conserve'],
    ),
    // Drinks & Snacks
    RegularCatalogItem(
      id: 'reg-water',
      name: 'Apă plată & minerală / Water',
      department: 'Beverages',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['apa', 'water', 'borsec', 'bucovina', 'dorna', 'aqua carpatica', 'apa minerala', 'apa plata'],
    ),
    RegularCatalogItem(
      id: 'reg-coffee',
      name: 'Cafea / Coffee',
      department: 'Coffee & Tea',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['cafea', 'coffee', 'jacobs', 'lavazza', 'doncafe', 'tchibo', 'nescafe', 'espresso', 'capsule cafea', 'nespresso', 'dolce gusto'],
    ),
    RegularCatalogItem(
      id: 'reg-tea',
      name: 'Ceai / Tea',
      department: 'Coffee & Tea',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['ceai', 'tea', 'lipton', 'teekanne', 'matcha', 'musetel', 'menta'],
    ),
    RegularCatalogItem(
      id: 'reg-soda',
      name: 'Sucuri & Băuturi răcoritoare / Soft Drinks',
      department: 'Beverages',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['cola', 'coca cola', 'pepsi', 'fanta', 'sprite', 'suc', 'juice', 'red bull', 'monster', 'energizant', 'energy drink', 'ice tea', 'fuze tea', 'schweppes'],
    ),
    RegularCatalogItem(
      id: 'reg-beer-wine',
      name: 'Bere & Vin / Beer & Wine',
      department: 'Drinks',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['bere', 'beer', 'ursus', 'timisoreana', 'heineken', 'carlsberg', 'perlenbacher', 'stella', 'vin', 'wine', 'prosecco', 'sampanie'],
    ),
    RegularCatalogItem(
      id: 'reg-snacks',
      name: 'Ciocolată, Biscuiți & Chipsuri / Snacks',
      department: 'Snacks & Sweets',
      category: PromotionCategory.groceries,
      shopTypes: ['supermarket', 'convenience'],
      keywords: ['ciocolata', 'chocolate', 'milka', 'heidi', 'lindt', 'kinder', 'snickers', 'oreo', 'biscuiti', 'biscuits', 'chips', 'chipsuri', 'lays', 'pringles', 'alune', 'nuci', 'inghetata', 'ice cream', 'pizza', 'napolitane'],
    ),
    // Household & Cleaning
    RegularCatalogItem(
      id: 'reg-laundry',
      name: 'Detergent & Balsam rufe / Laundry',
      department: 'Household & Cleaning',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['supermarket', 'chemist'],
      keywords: ['detergent', 'laundry', 'persil', 'ariel', 'tide', 'savex', 'lenor', 'silan', 'balsam rufe', 'fabric softener', 'vanish'],
    ),
    RegularCatalogItem(
      id: 'reg-dish-clean',
      name: 'Detergent vase & Curățenie / Cleaning',
      department: 'Household & Cleaning',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['supermarket', 'chemist'],
      keywords: ['fairy', 'finish', 'somat', 'detergent vase', 'dish soap', 'domestos', 'cif', 'ajax', 'clor', 'bureti', 'lavete', 'mop', 'matura', 'saci menajeri', 'trash bags', 'folie aluminiu', 'hartie de copt'],
    ),
    RegularCatalogItem(
      id: 'reg-paper',
      name: 'Hârtie igienică & Șervețele / Paper Goods',
      department: 'Household',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['supermarket', 'chemist'],
      keywords: ['hartie igienica', 'toilet paper', 'zewa', 'pariss', 'prosoape hartie', 'paper towels', 'servetele', 'tissues'],
    ),
    // Personal Care & Baby
    RegularCatalogItem(
      id: 'reg-oral-care',
      name: 'Pastă & Periuță de dinți / Oral Care',
      department: 'Personal Care',
      category: PromotionCategory.pharmacy,
      shopTypes: ['chemist', 'supermarket', 'pharmacy'],
      keywords: ['pasta de dinti', 'toothpaste', 'colgate', 'sensodyne', 'oral b', 'periuta', 'toothbrush', 'apa de gura', 'mouthwash', 'ata dentara'],
    ),
    RegularCatalogItem(
      id: 'reg-hair-body',
      name: 'Șampon, Gel de duș & Deodorant / Body Care',
      department: 'Personal Care',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['chemist', 'supermarket', 'pharmacy'],
      keywords: ['sampon', 'shampoo', 'balsam par', 'gel de dus', 'shower gel', 'sapun', 'soap', 'deodorant', 'rexona', 'nivea', 'dove', 'head shoulders', 'gillette', 'aparat de ras', 'razor', 'spuma de ras', 'parfum', 'crema', 'lotiune', 'crema solara', 'sunscreen', 'spf'],
    ),
    RegularCatalogItem(
      id: 'reg-baby',
      name: 'Scutece & Produse Bebeluși / Baby Care',
      department: 'Baby Care',
      category: PromotionCategory.pharmacy,
      shopTypes: ['supermarket', 'chemist', 'pharmacy'],
      keywords: ['scutece', 'diapers', 'pampers', 'huggies', 'servetele umede', 'baby wipes', 'lapte praf', 'baby formula', 'biberon', 'suzeta'],
    ),
    // Pharmacy & Health
    RegularCatalogItem(
      id: 'reg-painkillers',
      name: 'Paracetamol, Ibuprofen & Analgezice / Pain Relief',
      department: 'Pharmacy · OTC',
      category: PromotionCategory.pharmacy,
      shopTypes: ['pharmacy'],
      keywords: ['paracetamol', 'ibuprofen', 'nurofen', 'aspirina', 'aspirin', 'algocalmin', 'ketonal', 'panadol', 'coldrex', 'theraflu', 'fervex', 'raceala', 'gripa', 'febra', 'durere de cap', 'painkiller'],
    ),
    RegularCatalogItem(
      id: 'reg-vitamins',
      name: 'Vitamine & Suplimente / Vitamins',
      department: 'Pharmacy · Wellness',
      category: PromotionCategory.pharmacy,
      shopTypes: ['pharmacy', 'chemist', 'supermarket'],
      keywords: ['vitamina', 'vitamine', 'vitamin', 'vitamins', 'vitamina c', 'vitamina d', 'magneziu', 'magnesium', 'zinc', 'omega 3', 'probiotic', 'suplimente', 'electroliti'],
    ),
    RegularCatalogItem(
      id: 'reg-first-aid',
      name: 'Plasturi, Bandaj & Termometru / First Aid',
      department: 'Pharmacy · First Aid',
      category: PromotionCategory.pharmacy,
      shopTypes: ['pharmacy', 'chemist'],
      keywords: ['plasturi', 'bandaid', 'bandaj', 'bandage', 'tifon', 'spirt', 'betadina', 'termometru', 'thermometer', 'tensiometru', 'dezinfectant maini', 'hand sanitizer', 'ser fiziologic', 'spray nazal', 'nasal spray', 'strepsils', 'pastile de gat', 'sirop de tuse', 'cough syrup', 'antihistaminic', 'claritine', 'alergie', 'picaturi ochi', 'eye drops', 'farmacie', 'medicament'],
    ),
    // Electronics & Appliances
    RegularCatalogItem(
      id: 'reg-cables-chargers',
      name: 'Cablu USB-C & Încărcător / Chargers & Cables',
      department: 'Electronics · Accessories',
      category: PromotionCategory.electronics,
      shopTypes: ['electronics', 'supermarket'],
      keywords: ['cablu', 'usb', 'usb c', 'lightning', 'hdmi', 'incarcator', 'charger', 'iphone charger', 'adaptor', 'power bank', 'baterie externa'],
    ),
    RegularCatalogItem(
      id: 'reg-batteries',
      name: 'Baterii AA / AAA / Batteries',
      department: 'Electronics · Power',
      category: PromotionCategory.electronics,
      shopTypes: ['electronics', 'supermarket', 'doityourself'],
      keywords: ['baterii', 'batteries', 'battery', 'duracell', 'varta', 'acumulatori', 'cr2032'],
    ),
    RegularCatalogItem(
      id: 'reg-audio',
      name: 'Căști & Boxe Bluetooth / Audio',
      department: 'Electronics · Audio',
      category: PromotionCategory.electronics,
      shopTypes: ['electronics'],
      keywords: ['casti', 'headphones', 'earbuds', 'airpods', 'jbl', 'sony', 'boxa', 'speaker', 'microfon'],
    ),
    RegularCatalogItem(
      id: 'reg-computing',
      name: 'Laptop, Mouse, Tastatură & Stick USB / Computing',
      department: 'Electronics · Computing',
      category: PromotionCategory.electronics,
      shopTypes: ['electronics'],
      keywords: ['laptop', 'mouse', 'tastatura', 'keyboard', 'monitor', 'imprimanta', 'printer', 'toner', 'cartus', 'stick usb', 'flash drive', 'ssd', 'hard disk', 'router', 'wifi', 'tableta', 'tablet', 'ipad', 'telefon', 'smartphone', 'iphone', 'samsung', 'smartwatch'],
    ),
    RegularCatalogItem(
      id: 'reg-appliances',
      name: 'Electrocasnice (Air Fryer, Aspirator, TV) / Appliances',
      department: 'Electronics & Appliances',
      category: PromotionCategory.electronics,
      shopTypes: ['electronics', 'supermarket'],
      keywords: ['air fryer', 'friteuza', 'aspirator', 'vacuum', 'televizor', 'tv', 'cuptor microunde', 'microwave', 'blender', 'mixer', 'prajitor', 'toaster', 'fierbator', 'kettle', 'fier de calcat', 'iron', 'uscator par', 'hair dryer', 'espressor', 'frigider', 'masina de spalat', 'ventilator', 'aeroterma'],
    ),
    // Home, Furniture & DIY
    RegularCatalogItem(
      id: 'reg-tools',
      name: 'Bormașină, Șurubelniță & Scule / Power & Hand Tools',
      department: 'Home & DIY',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['doityourself', 'hardware', 'supermarket'],
      keywords: ['bormasina', 'drill', 'surubelnita', 'screwdriver', 'ciocan', 'hammer', 'cleste', 'pliers', 'cheie', 'wrench', 'fierastrau', 'saw', 'flex', 'polizor', 'ruleta', 'nivela', 'scule', 'tools', 'parkside', 'bosch', 'makita', 'suruburi', 'screws', 'cuie', 'dibluri', 'wd 40', 'wd40'],
    ),
    RegularCatalogItem(
      id: 'reg-lighting-electrical',
      name: 'Bec LED & Prelungitor / Lighting & Electrical',
      department: 'Home & DIY',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['doityourself', 'electronics', 'supermarket'],
      keywords: ['bec', 'bec led', 'bulb', 'light bulb', 'prelungitor', 'extension cord', 'priza', 'intrerupator', 'lanterna', 'flashlight', 'banda led', 'lampa'],
    ),
    RegularCatalogItem(
      id: 'reg-paint-adhesives',
      name: 'Vopsea, Adeziv & Bandă adezivă / Paint & Fixings',
      department: 'Home & DIY',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['doityourself', 'hardware'],
      keywords: ['vopsea', 'paint', 'lavabila', 'pensula', 'trafalet', 'silicon', 'spuma poliuretanica', 'lipici', 'superglue', 'adeziv', 'glue', 'banda adeziva', 'duct tape', 'scotch', 'smirghel', 'lacat', 'padlock'],
    ),
    RegularCatalogItem(
      id: 'reg-home-furniture',
      name: 'Perne, Pilote, Prosoape & Mobilier / Home & Bedding',
      department: 'Home & Furniture',
      category: PromotionCategory.homeAndDiy,
      shopTypes: ['furniture', 'doityourself', 'supermarket'],
      keywords: ['perna', 'pillow', 'pilota', 'duvet', 'saltea', 'mattress', 'lenjerie', 'bedding', 'cearsaf', 'patura', 'blanket', 'prosop', 'towel', 'perdea', 'curtain', 'covor', 'rug', 'scaun', 'chair', 'masa', 'table', 'birou', 'desk', 'dulap', 'lumanari', 'candles', 'tigaie', 'pan', 'oala', 'pot', 'cutit', 'farfurii', 'pahare', 'caserola'],
    ),
    // Clothing, Shoes & Sports
    RegularCatalogItem(
      id: 'reg-shoes',
      name: 'Adidași, Pantofi & Bocanci / Footwear',
      department: 'Footwear',
      category: PromotionCategory.clothing,
      shopTypes: ['shoes', 'sports', 'clothes'],
      keywords: ['adidasi', 'sneakers', 'pantofi', 'shoes', 'bocanci', 'boots', 'papuci', 'slippers', 'sandale', 'ghete', 'nike', 'adidas', 'puma'],
    ),
    RegularCatalogItem(
      id: 'reg-clothing',
      name: 'Îmbrăcăminte (Tricou, Blugi, Geacă, Șosete)',
      department: 'Clothing',
      category: PromotionCategory.clothing,
      shopTypes: ['clothes', 'sports', 'supermarket'],
      keywords: ['tricou', 'tshirt', 'blugi', 'jeans', 'pantaloni', 'pants', 'geaca', 'jacket', 'hanorac', 'hoodie', 'pulover', 'sweater', 'sosete', 'socks', 'lenjerie intima', 'pijama', 'umbrela', 'umbrella', 'caciula', 'manusi', 'haine', 'clothing'],
    ),
    RegularCatalogItem(
      id: 'reg-sports',
      name: 'Echipament Sportiv, Bicicletă & Camping / Sports',
      department: 'Sports & Outdoors',
      category: PromotionCategory.clothing,
      shopTypes: ['sports'],
      keywords: ['bicicleta', 'bicycle', 'bike', 'minge', 'ball', 'fotbal', 'football', 'gantere', 'dumbbells', 'saltea yoga', 'yoga mat', 'rucsac', 'backpack', 'cort', 'tent', 'sac de dormit', 'trotineta', 'scooter', 'role', 'skates', 'racheta tenis', 'costum de baie', 'swimsuit'],
    ),
    // Pet Supplies
    RegularCatalogItem(
      id: 'reg-pets',
      name: 'Hrană & Accesorii Animale / Pet Supplies',
      department: 'Pet Shop',
      category: PromotionCategory.other,
      shopTypes: ['pet', 'supermarket'],
      keywords: ['hrana caini', 'dog food', 'pedigree', 'hrana pisici', 'cat food', 'whiskas', 'felix', 'royal canin', 'nisip pisici', 'cat litter', 'lesa', 'leash', 'zgarda', 'collar', 'litiera', 'acvariu', 'animale', 'pet'],
    ),
    // Books & Stationery
    RegularCatalogItem(
      id: 'reg-stationery',
      name: 'Cărți, Caiete & Rechizite / Books & Stationery',
      department: 'Books & Stationery',
      category: PromotionCategory.other,
      shopTypes: ['books', 'stationery', 'supermarket'],
      keywords: ['carte', 'carti', 'book', 'books', 'caiet', 'notebook', 'pix', 'pen', 'creion', 'pencil', 'hartie a4', 'printer paper', 'ghiozdan', 'school bag', 'dosar', 'marker', 'lipici hartie', 'joc de societate', 'board game', 'lego', 'jucarii', 'toys'],
    ),
  ];

  Future<List<VerifiedStore>> loadBundledStores() async {
    if (_bundledStoresCache != null) return _bundledStoresCache!;
    try {
      final raw = await rootBundle.loadString('assets/verified_stores.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['stores'] as List<dynamic>? ?? const []);
      _bundledStoresCache = list
          .map((e) => VerifiedStore.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false);
    } on Object {
      _bundledStoresCache = const [];
    }
    return _bundledStoresCache!;
  }

  /// Extracts any verified store coordinates from cached/loaded promotions so
  /// user-local or newly synced stores are always searchable for regular items.
  static List<VerifiedStore> extractStoresFromPromotions(
    List<Promotion> promotions,
  ) {
    final byId = <String, VerifiedStore>{};
    for (final p in promotions) {
      if (p.latitude == null || p.longitude == null) continue;
      if (p.sourceType == 'regular_stock') continue;
      final id = p.storeId ??
          'promo-store-${p.latitude!.toStringAsFixed(4)}-${p.longitude!.toStringAsFixed(4)}';
      if (byId.containsKey(id)) continue;
      byId[id] = VerifiedStore(
        id: id,
        name: p.storeName ?? p.chainName ?? 'Supermarket',
        chainName: p.chainName ?? p.storeName ?? 'Supermarket',
        shopType: _inferShopTypeFromChain(p.chainName ?? p.storeName ?? ''),
        address: p.storeAddress ?? '',
        city: '',
        latitude: p.latitude!,
        longitude: p.longitude!,
        openingHours: p.openingHours,
      );
    }
    return byId.values.toList(growable: false);
  }

  static String _inferShopTypeFromChain(String name) {
    final lower = normalizeSearchText(name);
    if (lower.contains('catena') ||
        lower.contains('dr max') ||
        lower.contains('sensiblu') ||
        lower.contains('help net') ||
        lower.contains('dona') ||
        lower.contains('farmaci')) {
      return 'pharmacy';
    }
    if (lower.contains('altex') ||
        lower.contains('flanco') ||
        lower.contains('media galaxy') ||
        lower.contains('emag')) {
      return 'electronics';
    }
    if (lower.contains('dedeman') ||
        lower.contains('leroy') ||
        lower.contains('hornbach') ||
        lower.contains('brico')) {
      return 'doityourself';
    }
    if (lower.contains('jysk') || lower.contains('ikea') || lower.contains('mobexpert')) {
      return 'furniture';
    }
    if (lower.contains('dm ') || lower == 'dm' || lower.contains('drogerie')) {
      return 'chemist';
    }
    if (lower.contains('decathlon') || lower.contains('intersport') || lower.contains('hervis')) {
      return 'sports';
    }
    if (lower.contains('deichmann') || lower.contains('ccc')) {
      return 'shoes';
    }
    if (lower.contains('pepco') ||
        lower.contains('zara') ||
        lower.contains('sinsay') ||
        lower.contains('hm')) {
      return 'clothes';
    }
    if (lower.contains('animax') || lower.contains('maxi pet')) {
      return 'pet';
    }
    if (lower.contains('carturesti')) {
      return 'books';
    }
    return 'supermarket';
  }

  /// Resolves the best regular catalog item or classifies any custom item
  /// query into its expected department and retail shop types.
  static ({
    String itemName,
    String department,
    PromotionCategory category,
    List<String> shopTypes,
    bool matchedCatalog,
  }) resolveItemIntent(String rawQuery) {
    final trimmed = rawQuery.trim();
    final norm = normalizeSearchText(trimmed);

    // 1. Check exact / keyword match against our 105+ curated items.
    RegularCatalogItem? bestItem;
    var bestScore = 0;
    final queryTokens = norm.split(' ').where((t) => t.length >= 2).toList();

    for (final item in catalogItems) {
      var score = 0;
      final normName = normalizeSearchText(item.name);
      if (normName == norm) {
        score = 100;
      } else if (item.keywords.any((k) => k == norm)) {
        score = 95;
      } else if (item.keywords.any((k) => k.length >= 3 && norm.contains(k))) {
        score = 80;
      } else if (norm.length >= 3 &&
          (normName.contains(norm) ||
              item.keywords.any((k) => k.contains(norm)))) {
        score = 70;
      } else if (queryTokens.isNotEmpty) {
        final matchedCount = queryTokens.where((token) {
          return normName.contains(token) ||
              item.keywords.any((k) => k.contains(token) || token.contains(k));
        }).length;
        if (matchedCount > 0) {
          score = 40 + (matchedCount * 15);
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestItem = item;
      }
    }

    if (bestItem != null && bestScore >= 55) {
      final displayName = bestScore >= 90
          ? bestItem.name
          : '${_capitalizeFirst(trimmed)} (${bestItem.department})';
      return (
        itemName: displayName,
        department: bestItem.department,
        category: bestItem.category,
        shopTypes: bestItem.shopTypes,
        matchedCatalog: true,
      );
    }

    // 2. Smart heuristic classification for ANY arbitrary specific item.
    if (RegExp(
      r'\b(pastil|sirop|comprimate|medicament|farmaci|crema|unguent|picaturi|spray|vitamin|antibiotic|insulin|bandaj|plastur|febra|tuse|durere|alergi|capsule|pharmacy|medicine|pill|syrup|ointment|supplement)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Pharmacy & Health',
        category: PromotionCategory.pharmacy,
        shopTypes: const ['pharmacy', 'chemist'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(usb|hdmi|cablu|incarcator|telefon|phone|laptop|pc|monitor|tv|casti|boxa|mouse|tastatura|imprimanta|router|baterie|camera|consola|playstation|xbox|nintendo|ssd|ram|gpu|procesor|charger|cable|adapter|gadget|electronic|speaker|earphone|fridge|oven|mixer|fryer)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Electronics & Tech',
        category: PromotionCategory.electronics,
        shopTypes: const ['electronics', 'supermarket'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(bormasina|surub|ciocan|cleste|vopsea|lac|adeziv|lipici|silicon|bec|priza|cablu electric|teava|robinet|scule|unelte|gradina|pamant flori|ghiveci|lemn|ciment|gresie|faianta|drill|hammer|screw|nail|paint|glue|wrench|pipe|tool|garden|hardware)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Home & DIY',
        category: PromotionCategory.homeAndDiy,
        shopTypes: const ['doityourself', 'hardware', 'supermarket'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(perna|pilota|saltea|scaun|masa|dulap|raft|canapea|birou|covor|perdea|lenjerie|prosop|oglinda|mobila|furniture|chair|table|desk|sofa|mattress|curtain|bedding)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Home & Furniture',
        category: PromotionCategory.homeAndDiy,
        shopTypes: const ['furniture', 'doityourself', 'supermarket'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(adidasi|pantofi|bocanci|ghete|sandale|papuci|cizme|shoes|sneakers|boots|sandals)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Footwear',
        category: PromotionCategory.clothing,
        shopTypes: const ['shoes', 'sports', 'clothes'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(bicicleta|minge|gantere|haltere|cort|rucsac|trotineta|ski|role|yoga|fitness|sport|bike|bicycle|ball|tent|camping|dumbbell|racket)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Sports & Outdoors',
        category: PromotionCategory.clothing,
        shopTypes: const ['sports', 'clothes'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(tricou|blugi|pantaloni|geaca|palton|rochie|fusta|camasa|pulover|hanorac|sosete|haine|shirt|jeans|jacket|dress|coat|hoodie|socks|clothes)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Clothing',
        category: PromotionCategory.clothing,
        shopTypes: const ['clothes', 'sports'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(caine|caini|pisica|pisici|hamster|papagal|acvariu|litiera|lesa|zgarda|dog|cat|pet|puppy|kitten|litter|leash)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Pet Shop',
        category: PromotionCategory.other,
        shopTypes: const ['pet', 'supermarket'],
        matchedCatalog: false,
      );
    }
    if (RegExp(
      r'\b(carte|carti|roman|caiet|pix|creion|stilou|rechizite|book|notebook|pen|pencil|stationery)\b',
    ).hasMatch(norm)) {
      return (
        itemName: _capitalizeFirst(trimmed),
        department: 'Books & Stationery',
        category: PromotionCategory.other,
        shopTypes: const ['books', 'stationery', 'supermarket'],
        matchedCatalog: false,
      );
    }

    // Default everyday retail items -> nearest supermarket / hypermarket.
    return (
      itemName: _capitalizeFirst(trimmed),
      department: 'Supermarket & Everyday Goods',
      category: PromotionCategory.groceries,
      shopTypes: const ['supermarket', 'convenience', 'department_store'],
      matchedCatalog: false,
    );
  }

  /// Finds the nearest verified shops carrying a searched item even if it is
  /// not currently on sale. Uses bundled + cached stores first, and optionally
  /// queries OpenStreetMap Photon with 500m privacy-snapped coordinates when
  /// the user is outside pre-bundled coverage areas.
  Future<List<ItemStoreMatch>> findNearestShopsForItem({
    required String query,
    required double centerLatitude,
    required double centerLongitude,
    List<Promotion> extraPromotions = const [],
    Set<String> excludeStoreIds = const {},
    int maxDistanceMeters = 50000,
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return const [];
    final normQuery = normalizeSearchText(trimmed);
    if (normQuery.length < 2) return const [];

    final intent = resolveItemIntent(trimmed);
    final bundled = await loadBundledStores();
    final extracted = extractStoresFromPromotions(extraPromotions);

    final allStoresById = <String, VerifiedStore>{};
    for (final store in [...bundled, ...extracted]) {
      allStoresById[store.id] = store;
    }

    // Check if we already have at least one matching shop type within 15 km
    // so common queries in covered cities never hit third-party Photon APIs.
    final primaryType = intent.shopTypes.first;
    final hasNearbyPrimary = allStoresById.values.any((store) {
      if (!_shopMatchesTypes(store.shopType, intent.shopTypes)) return false;
      return _distanceMeters(
            store.latitude,
            store.longitude,
            centerLatitude,
            centerLongitude,
          ) <=
          15000;
    });

    if (!hasNearbyPrimary && _enableLiveOsmFallback) {
      final liveStores = await _fetchLiveOsmShops(
        shopType: primaryType,
        centerLatitude: centerLatitude,
        centerLongitude: centerLongitude,
      );
      for (final store in liveStores) {
        allStoresById.putIfAbsent(store.id, () => store);
      }
    }

    // Score and filter stores: either matching required shop types OR directly
    // matching a store/chain name in the query.
    final candidates = <({
      VerifiedStore store,
      double distanceMeters,
      int priorityRank,
    })>[];

    final dedupedLocations = <String>{};
    for (final store in allStoresById.values) {
      if (excludeStoreIds.contains(store.id)) continue;
      final dist = _distanceMeters(
        store.latitude,
        store.longitude,
        centerLatitude,
        centerLongitude,
      );
      if (dist > maxDistanceMeters) continue;

      final normStore =
          normalizeSearchText('${store.name} ${store.chainName}');
      final directStoreMention = normStore.contains(normQuery) ||
          (store.chainName.length >= 3 &&
              normQuery.contains(normalizeSearchText(store.chainName)));

      var rank = -1;
      if (directStoreMention) {
        rank = 0;
      } else {
        final typeIndex = _matchingShopTypeIndex(store.shopType, intent.shopTypes);
        if (typeIndex >= 0) {
          rank = typeIndex + 1;
        }
      }
      if (rank < 0) continue;

      // Avoid duplicate pins for the exact same store at the exact same spot.
      final locKey =
          '${normalizeSearchText(store.chainName)}:${(store.latitude * 2000).round()}:${(store.longitude * 2000).round()}';
      if (!dedupedLocations.add(locKey)) continue;

      candidates.add((store: store, distanceMeters: dist, priorityRank: rank));
    }

    // If strict shopType yielded nothing nearby (e.g. chemist/bakery not mapped
    // in a small town), fall back to nearest hypermarkets/supermarkets which
    // generally carry everyday items.
    if (candidates.isEmpty) {
      for (final store in allStoresById.values) {
        if (excludeStoreIds.contains(store.id)) continue;
        if (store.shopType != 'supermarket' &&
            store.shopType != 'department_store') {
          continue;
        }
        final dist = _distanceMeters(
          store.latitude,
          store.longitude,
          centerLatitude,
          centerLongitude,
        );
        if (dist > maxDistanceMeters) continue;
        candidates.add((store: store, distanceMeters: dist, priorityRank: 10));
      }
    }

    // Sort by primary category match first (unless a much closer primary store
    // exists), then strictly by nearest distance!
    candidates.sort((a, b) {
      // Keep direct store mentions and primary shop-type matches ahead of
      // distant/fallback types, then sort strictly nearest-first.
      final aPrimary = a.priorityRank <= 1;
      final bPrimary = b.priorityRank <= 1;
      if (aPrimary != bPrimary) return aPrimary ? -1 : 1;
      return a.distanceMeters.compareTo(b.distanceMeters);
    });

    final top = candidates.take(limit).toList(growable: false);
    return [
      for (var i = 0; i < top.length; i++)
        ItemStoreMatch(
          itemName: intent.itemName,
          searchedQuery: trimmed,
          department: intent.department,
          category: intent.category,
          store: top[i].store,
          distanceMeters: top[i].distanceMeters,
          isNearest: i == 0,
          availabilityNote:
              'Not currently on sale · Regular stock at ${top[i].store.chainName} (${top[i].store.shopTypeLabel}). Check shelf price in store.',
        ),
    ];
  }

  /// Queries OpenStreetMap Photon using privacy-snapped (~500m) coordinates so
  /// exact device GPS never leaves the phone. Includes single-flight coalescing,
  /// a 60-minute cell cache, and a 5-minute 429/5xx circuit breaker for scale.
  Future<List<VerifiedStore>> _fetchLiveOsmShops({
    required String shopType,
    required double centerLatitude,
    required double centerLongitude,
  }) async {
    final now = DateTime.now();
    final backoffUntil = _osmBackoffUntil;
    if (backoffUntil != null && now.isBefore(backoffUntil)) {
      return const [];
    }
    final snapped =
        PromotionRepository.snapToPrivacyGrid(centerLatitude, centerLongitude);
    final cellKey =
        '${PromotionRepository.geohashCell(snapped.latitude, snapped.longitude, precision: 5)}:$shopType';
    final cached = _liveOsmCache[cellKey];
    if (cached != null &&
        now.difference(cached.storedAt) < const Duration(minutes: 60)) {
      return cached.stores;
    }

    final inflight = _inflightOsm[cellKey];
    if (inflight != null) {
      return inflight;
    }

    final task = _executeLiveOsmFetch(
      cellKey: cellKey,
      shopType: shopType,
      snappedLat: snapped.latitude,
      snappedLng: snapped.longitude,
    );
    _inflightOsm[cellKey] = task;
    try {
      return await task;
    } finally {
      _inflightOsm.remove(cellKey);
    }
  }

  Future<List<VerifiedStore>> _executeLiveOsmFetch({
    required String cellKey,
    required String shopType,
    required double snappedLat,
    required double snappedLng,
  }) async {
    final osmTag = shopType == 'pharmacy'
        ? 'amenity:pharmacy'
        : 'shop:$shopType';
    final searchTerm = _osmSearchTermForShopType(shopType);
    try {
      final uri = Uri.https('photon.komoot.io', '/api/', {
        'q': searchTerm,
        'lat': snappedLat.toStringAsFixed(4),
        'lon': snappedLng.toStringAsFixed(4),
        'osm_tag': osmTag,
        'limit': '6',
      });
      final response = await _httpClient.get(
        uri,
        headers: const {
          'Accept': 'application/json',
          'User-Agent':
              'PromoMAPS/1.0 (+https://promomaps.web.app/support.html)',
        },
      ).timeout(const Duration(seconds: 3));
      if (response.statusCode == 429 || response.statusCode >= 500) {
        _osmBackoffUntil = DateTime.now().add(const Duration(minutes: 5));
        return const [];
      }
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return const [];
      final features = decoded['features'] as List<dynamic>? ?? const [];
      final parsed = <VerifiedStore>[];
      for (final rawFeat in features) {
        if (rawFeat is! Map) continue;
        final props = rawFeat['properties'] as Map? ?? const {};
        final geom = rawFeat['geometry'] as Map? ?? const {};
        final coords = geom['coordinates'] as List<dynamic>? ?? const [];
        if (coords.length != 2) continue;
        final lon = (coords[0] as num?)?.toDouble();
        final lat = (coords[1] as num?)?.toDouble();
        if (lat == null || lon == null) continue;
        final name = (props['name'] as String?)?.trim() ?? '';
        if (name.isEmpty) continue;
        final street = (props['street'] as String?)?.trim() ?? '';
        final house = (props['housenumber'] as String?)?.trim() ?? '';
        final city = (props['city'] as String?)?.trim() ?? '';
        final addrParts = <String>[
          if (street.isNotEmpty) '$street $house'.trim(),
          if (city.isNotEmpty) city,
        ];
        final osmId = 'osm-${props['osm_type'] ?? 'n'}${props['osm_id'] ?? parsed.length}';
        parsed.add(
          VerifiedStore(
            id: osmId.toLowerCase(),
            name: name,
            chainName: name,
            shopType: shopType,
            address: addrParts.join(', '),
            city: city,
            latitude: lat,
            longitude: lon,
            source: 'OpenStreetMap',
          ),
        );
      }
      if (_liveOsmCache.length >= 60) {
        _liveOsmCache.remove(_liveOsmCache.keys.first);
      }
      _liveOsmCache[cellKey] = _LiveShopCacheEntry(parsed, DateTime.now());
      return parsed;
    } on Object {
      return const [];
    }
  }

  static String _osmSearchTermForShopType(String shopType) {
    switch (shopType) {
      case 'pharmacy':
        return 'farmacie';
      case 'electronics':
        return 'electronics';
      case 'doityourself':
      case 'hardware':
        return 'bricolaj';
      case 'furniture':
        return 'mobila';
      case 'chemist':
        return 'drogerie';
      case 'pet':
        return 'pet shop';
      case 'sports':
        return 'sport';
      case 'shoes':
        return 'incaltaminte';
      case 'clothes':
        return 'haine';
      case 'books':
      case 'stationery':
        return 'librarie';
      case 'bakery':
        return 'brutarie';
      default:
        return 'supermarket';
    }
  }

  static bool _shopMatchesTypes(String shopType, List<String> targets) =>
      _matchingShopTypeIndex(shopType, targets) >= 0;

  static int _matchingShopTypeIndex(String shopType, List<String> targets) {
    for (var i = 0; i < targets.length; i++) {
      final t = targets[i];
      if (shopType == t) return i;
      if (t == 'doityourself' && shopType == 'hardware') return i;
      if (t == 'hardware' && shopType == 'doityourself') return i;
      if (t == 'electronics' &&
          (shopType == 'mobile_phone' || shopType == 'computer')) {
        return i;
      }
      if (t == 'chemist' && shopType == 'cosmetics') return i;
      if (t == 'supermarket' && shopType == 'convenience') return i;
    }
    return -1;
  }

  static String _capitalizeFirst(String text) {
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }

  static double _distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadius = 6371000.0;
    final p1 = lat1 * math.pi / 180;
    final p2 = lat2 * math.pi / 180;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lon2 - lon1) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(p1) * math.cos(p2) * math.pow(math.sin(dLng / 2), 2);
    return earthRadius * 2 * math.asin(math.sqrt(a));
  }
}
