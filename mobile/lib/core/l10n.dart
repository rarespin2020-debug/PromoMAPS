/// Minimal offline localization table for PromoMAPS (English + Romanian).
/// Defaults to English (`en`) and switches live when `appLanguageProvider` changes.
class AppStrings {
  const AppStrings._(this.code);

  final String code;

  static AppStrings of(String? languageCode) =>
      languageCode == 'ro' ? const AppStrings._('ro') : const AppStrings._('en');

  bool get isRo => code == 'ro';

  String get navExplore => isRo ? 'Hartă' : 'Explore';
  String get navSearch => isRo ? 'Căutare' : 'Search';
  String get navBasket => isRo ? 'Coș' : 'Basket';
  String get navSaved => isRo ? 'Salvate' : 'Saved';
  String get navSettings => isRo ? 'Setări' : 'Settings';

  String get worthALook => isRo ? 'Oferte aproape' : 'Worth a look';
  String get searchHint =>
      isRo ? 'Ce produs cauți azi?' : 'What are you looking for?';
  String get searchTitle => isRo ? 'Caută promoții' : 'Search promotions';
  String get myArea => isRo ? 'Zona mea' : 'My area';
  String get filtersTitle => isRo ? 'Filtre' : 'Filters';
  String get searchRange => isRo ? 'Rază de căutare' : 'Search range';
  String get showingSavedResults =>
      isRo ? 'Afișăm rezultatele salvate offline' : 'Showing saved results';

  String dealsAround(String area) =>
      isRo ? 'Oferte lângă $area' : 'Deals around $area';

  String dealsCount(int count) {
    if (isRo) return count == 1 ? '1 ofertă' : '$count oferte';
    return count == 1 ? '1 deal' : '$count deals';
  }

  String showDealsButton(int count) {
    if (isRo) return 'Arată $count ${count == 1 ? 'ofertă' : 'oferte'}';
    return 'Show $count ${count == 1 ? 'deal' : 'deals'}';
  }
}
