import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../core/config.dart';
import '../../core/design_components.dart';
import '../../core/design_tokens.dart';
import '../../core/l10n.dart';
import '../../core/navigation_uri.dart';
import '../../core/providers.dart';
import '../../core/security.dart';
import '../../data/item_store_finder.dart';
import '../../data/models/promotion.dart';
import '../../data/repositories/analytics_repository.dart';
import '../../data/repositories/promotion_repository.dart';
import '../../data/town_promotions_catalog.dart';
import '../basket/smart_basket_panel.dart';
import '../feedback/feedback_screen.dart';
import '../promotions/promotion_card.dart';
import '../promotions/promotion_category.dart';
import '../promotions/promotion_sheet.dart';
import '../promotions/unit_price.dart';
import '../settings/settings_screen.dart';
import '../watchlist/watchlist_screen.dart';
import 'map_adapter.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with WidgetsBindingObserver {
  late MapCoordinate _center;
  late MapViewport _viewport;
  MapCoordinate? _userLocation;
  String? _customAreaName;
  bool _followUserLocation = true;
  DateTime? _lastProgrammaticMoveAt;
  StreamSubscription<MapCoordinate>? _locationSubscription;
  List<Promotion> _promotions = const [];
  List<ItemStoreMatch> _regularItemMatches = const [];
  Promotion? _focusedRegularPin;
  bool _loading = true;
  bool _locating = false;
  String _query = '';
  String? _selectedPromotionId;
  List<Promotion> _pinnedClusterPromotions = const [];
  int _pinnedClusterIndex = 0;
  bool _ignoreNextViewportChange = false;
  Set<PromotionCategory> _categories = {};
  String? _chainId;
  bool _endingWithin48Hours = false;
  double _minimumDiscount = 0;
  int _radiusMeters = 3000;
  int _radiusUsedMeters = 3000;
  bool _strictRadius = true;
  bool _widened = false;
  bool _coverage = true;
  bool _fromCache = false;
  BestPriceResult? _bestPrice;
  AutoActualisationReport? _actualisationReport;
  int _requestId = 0;
  Timer? _viewportDebounce;
  Timer? _autoActualiseTimer;
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  DateTime? _lastFilterEvent;
  int _tabIndex = 0;
  PromotionSort _sort = PromotionSort.distance;
  final ValueNotifier<double> _sheetFraction = ValueNotifier<double>(0.13);
  bool _searchOverlayOpen = false;
  final TextEditingController _topSearchController = TextEditingController();
  final FocusNode _topSearchFocus = FocusNode();

  static const _quickCityPresets = [
    (name: 'Satu Mare', lat: 47.785258, lng: 22.872799),
    (name: 'Bucharest', lat: 44.426800, lng: 26.102500),
    (name: 'Cluj-Napoca', lat: 46.769922, lng: 23.629467),
    (name: 'Timișoara', lat: 45.748900, lng: 21.208700),
    (name: 'Iași', lat: 47.158500, lng: 27.601400),
    (name: 'Brașov', lat: 45.642700, lng: 25.588700),
    (name: 'Constanța', lat: 44.159800, lng: 28.634800),
    (name: 'Oradea', lat: 47.046500, lng: 21.918900),
  ];

  // Memoized visible-promotions + distance cache so UI rebuilds (e.g. tab switch,
  // pin preview, saved updates) don't recompute O(N log N) Haversine trigonometry.
  List<Promotion>? _cachedSourcePromotions;
  MapCoordinate? _cachedDistanceCenter;
  int? _cachedMaxAllowedMeters;
  PromotionSort? _cachedSort;
  List<Promotion> _cachedVisiblePromotions = const [];
  Map<String, double> _cachedDistances = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final launchConfig = ref.read(launchConfigProvider);
    _center = MapCoordinate(
      launchConfig.latitude,
      launchConfig.longitude,
    );
    _viewport = MapViewport(
      minLongitude: _center.longitude - 0.1,
      minLatitude: _center.latitude - 0.08,
      maxLongitude: _center.longitude + 0.1,
      maxLatitude: _center.latitude + 0.08,
    );
    _autoActualiseTimer = Timer.periodic(
      const Duration(minutes: 15),
      (_) {
        if (_appLifecycleState == AppLifecycleState.resumed) {
          unawaited(_runAutoActualisation(manual: false));
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ref.read(analyticsRepositoryProvider).record(AnalyticsEvent.mapOpen),
      );
      unawaited(_loadLastActualisationReport());
      unawaited(_restoreSelectedArea());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(remoteLaunchConfigProvider);
      unawaited(_runAutoActualisation(manual: false));
      if (_followUserLocation) {
        unawaited(
          _syncDeviceLocation(requestPermissionIfNeeded: false, silent: true),
        );
      }
    }
  }

  Future<void> _loadLastActualisationReport() async {
    final report = await ref
        .read(promotionRepositoryProvider)
        .lastAutoActualisationReport();
    if (mounted && report != null) {
      setState(() => _actualisationReport = report);
    }
  }

  Future<void> _runAutoActualisation({required bool manual}) async {
    try {
      final report = await ref
          .read(promotionRepositoryProvider)
          .autoActualise(maxAgeDays: 7, forceRemoteSync: manual);
      if (!mounted) return;
      setState(() => _actualisationReport = report);
      final requestId = ++_requestId;
      await _loadPromotions(_viewport, requestId);
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Live sync complete: ${report.activeVerifiedCount} active deals, '
              '${report.totalRemoved} ended/removed without updating the app.',
            ),
          ),
        );
      }
    } on Exception {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not reach live catalog; using cached deals.'),
          ),
        );
      }
    }
  }

  Future<void> _restoreSelectedArea() async {
    var shouldFollowDevice = true;
    try {
      final database = ref.read(appDatabaseProvider);
      final latitude = double.tryParse(
        await database.readPreference('map_latitude') ?? '',
      );
      final longitude = double.tryParse(
        await database.readPreference('map_longitude') ?? '',
      );
      final savedLabel = await database.readPreference('map_area_label');
      final isDevicePref = await database.readPreference('map_location_is_device');
      shouldFollowDevice = isDevicePref != 'false';
      _followUserLocation = shouldFollowDevice;

      if (latitude != null &&
          longitude != null &&
          latitude.isFinite &&
          longitude.isFinite &&
          latitude >= -90 &&
          latitude <= 90 &&
          longitude >= -180 &&
          longitude <= 180) {
        _center = MapCoordinate(latitude, longitude);
        if (shouldFollowDevice) {
          _userLocation = _center;
          _customAreaName = 'My area';
        } else if (savedLabel != null && savedLabel.trim().isNotEmpty) {
          _customAreaName = savedLabel.trim();
        }
        _viewport = _viewportAround(_center);
        if (mounted) setState(() {});
        await _moveMapTo(_center, radiusMeters: _radiusMeters);
      } else if (shouldFollowDevice) {
        _customAreaName = 'My area';
        if (mounted) setState(() {});
      }
    } on Exception catch (error) {
      debugPrint(
        'APP-013: selected map area could not be restored (${error.runtimeType})',
      );
    } finally {
      _scheduleViewportLoad();
    }

    if (shouldFollowDevice) {
      await _syncDeviceLocation(
        requestPermissionIfNeeded: true,
        silent: true,
      );
    }
    unawaited(_startLocationTracking());
  }

  Future<void> _moveMapTo(MapCoordinate coordinate, {int? radiusMeters}) async {
    _lastProgrammaticMoveAt = DateTime.now();
    await ref
        .read(mapAdapterProvider)
        .moveTo(coordinate, radiusMeters: radiusMeters ?? _radiusMeters);
  }

  Future<bool> _syncDeviceLocation({
    required bool requestPermissionIfNeeded,
    required bool silent,
  }) async {
    final locationService = ref.read(deviceLocationServiceProvider);
    if (!await locationService.isServiceEnabled()) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              '[APP-017] Turn on device location or pick an area.',
            ),
            action: SnackBarAction(
              label: 'Choose area',
              onPressed: _showAreaPickerSheet,
            ),
          ),
        );
      }
      return false;
    }
    var permission = await locationService.checkPermission();
    if (permission == LocationPermission.denied && requestPermissionIfNeeded) {
      permission = await locationService.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              '[APP-017] Location permission is off. Pick an area or enable permission.',
            ),
            action: SnackBarAction(
              label: 'Choose area',
              onPressed: _showAreaPickerSheet,
            ),
          ),
        );
      }
      return false;
    }

    final coordinate = await locationService.getCurrentLocation();
    if (coordinate == null) {
      if (!silent) {
        throw const _LocationFailure(
          'Could not get a GPS fix indoors. Try choosing your city manually.',
        );
      }
      return false;
    }
    await _applyAreaSelection(
      coordinate,
      areaLabel: 'My area',
      isDevice: true,
    );
    return true;
  }

  Future<void> _startLocationTracking() async {
    final locationService = ref.read(deviceLocationServiceProvider);
    if (!await locationService.isServiceEnabled()) return;
    final permission = await locationService.checkPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return;
    }
    await _locationSubscription?.cancel();
    _locationSubscription = locationService
        .watchLocation(distanceFilterMeters: 50)
        .listen(_onLiveLocationChanged);
  }

  Future<void> _onLiveLocationChanged(MapCoordinate coordinate) async {
    if (!mounted) return;
    final movedFromCenter = _distanceBetween(_center, coordinate);
    if (_userLocation == null ||
        _distanceBetween(_userLocation!, coordinate) >= 15) {
      setState(() => _userLocation = coordinate);
    }
    if (!_followUserLocation || movedFromCenter < 75) {
      return;
    }
    _center = coordinate;
    _viewport = _viewportAround(coordinate);
    setState(() {
      _customAreaName = 'My area';
      _userLocation = coordinate;
    });
    final database = ref.read(appDatabaseProvider);
    unawaited(database.writePreference('map_latitude', '${coordinate.latitude}'));
    unawaited(
      database.writePreference('map_longitude', '${coordinate.longitude}'),
    );
    unawaited(database.writePreference('map_location_is_device', 'true'));
    unawaited(database.writePreference('map_area_label', 'My area'));
    await _moveMapTo(coordinate, radiusMeters: _radiusMeters);
    _viewportDebounce?.cancel();
    await _loadPromotions(_viewport, ++_requestId);
  }

  MapViewport _viewportAround(MapCoordinate center) => MapViewport(
        minLongitude: math.max(-180, center.longitude - 0.1),
        minLatitude: math.max(-90, center.latitude - 0.08),
        maxLongitude: math.min(180, center.longitude + 0.1),
        maxLatitude: math.min(90, center.latitude + 0.08),
      );

  Future<void> _applyAreaSelection(
    MapCoordinate center, {
    required String areaLabel,
    required bool isDevice,
  }) async {
    final database = ref.read(appDatabaseProvider);
    await database.writePreference('map_latitude', '${center.latitude}');
    await database.writePreference('map_longitude', '${center.longitude}');
    await database.writePreference(
      'map_location_is_device',
      isDevice ? 'true' : 'false',
    );
    await database.writePreference('map_area_label', areaLabel);
    _center = center;
    _viewport = _viewportAround(center);
    _followUserLocation = isDevice;
    if (mounted) {
      setState(() {
        _customAreaName = areaLabel;
        if (isDevice) {
          _userLocation = center;
        }
      });
    }
    await _moveMapTo(center, radiusMeters: _radiusMeters);
    _viewportDebounce?.cancel();
    final requestId = ++_requestId;
    await _loadPromotions(_viewport, requestId);
  }

  Future<void> _showCurrentLocation() async {
    setState(() => _locating = true);
    try {
      final updated = await _syncDeviceLocation(
        requestPermissionIfNeeded: true,
        silent: false,
      );
      if (updated) {
        await _startLocationTracking();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Centered on My area and auto-updating as you move.'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } on Exception catch (error) {
      if (error is _LocationFailure) {
        _showLocationError(error.message);
        return;
      }
      _showLocationError(
          'Location could not be read. Check permission or tap Deals around to pick a city.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _showAreaPickerSheet() async {
    const presets = [
      (name: 'Bucharest', lat: 44.426800, lng: 26.102500),
      (name: 'Cluj-Napoca', lat: 46.769922, lng: 23.629467),
      (name: 'Timișoara', lat: 45.748900, lng: 21.208700),
      (name: 'Iași', lat: 47.158500, lng: 27.601400),
      (name: 'Constanța', lat: 44.159800, lng: 28.634800),
      (name: 'Craiova', lat: 44.330200, lng: 23.794900),
      (name: 'Brașov', lat: 45.642700, lng: 25.588700),
      (name: 'Galați', lat: 45.435300, lng: 28.008000),
      (name: 'Ploiești', lat: 44.946200, lng: 26.025400),
      (name: 'Oradea', lat: 47.046500, lng: 21.918900),
      (name: 'Satu Mare', lat: 47.785258, lng: 22.872799),
      (name: 'Baia Mare', lat: 47.650509, lng: 23.556877),
      (name: 'Sibiu', lat: 45.798300, lng: 24.125600),
      (name: 'Arad', lat: 46.186600, lng: 21.312300),
      (name: 'Pitești', lat: 44.856500, lng: 24.869200),
      (name: 'Bacău', lat: 46.567000, lng: 26.914600),
      (name: 'Târgu Mureș', lat: 46.545600, lng: 24.562500),
      (name: 'Brăila', lat: 45.269200, lng: 27.957500),
      (name: 'Suceava', lat: 47.651400, lng: 26.255600),
      (name: 'Alba Iulia', lat: 46.068900, lng: 23.571100),
      (name: 'Alexandria', lat: 43.968600, lng: 25.333300),
      (name: 'Bistrița', lat: 47.132500, lng: 24.500100),
      (name: 'Botoșani', lat: 47.748600, lng: 26.669400),
      (name: 'Buzău', lat: 45.150000, lng: 26.833300),
      (name: 'Călărași', lat: 44.205100, lng: 27.313600),
      (name: 'Deva', lat: 45.883500, lng: 22.900900),
      (name: 'Drobeta-Turnu Severin', lat: 44.636900, lng: 22.659700),
      (name: 'Focșani', lat: 45.696700, lng: 27.183300),
      (name: 'Giurgiu', lat: 43.903700, lng: 25.969900),
      (name: 'Miercurea Ciuc', lat: 46.359600, lng: 25.801700),
      (name: 'Piatra Neamț', lat: 46.927500, lng: 26.370800),
      (name: 'Popești-Leordeni', lat: 44.380600, lng: 26.166900),
      (name: 'Râmnicu Vâlcea', lat: 45.099700, lng: 24.369300),
      (name: 'Reșița', lat: 45.297000, lng: 21.886500),
      (name: 'Sfântu Gheorghe', lat: 45.863600, lng: 25.787500),
      (name: 'Slatina', lat: 44.429800, lng: 24.364300),
      (name: 'Slobozia', lat: 44.563900, lng: 27.366100),
      (name: 'Târgoviște', lat: 44.925400, lng: 25.456700),
      (name: 'Târgu Jiu', lat: 45.037800, lng: 23.274700),
      (name: 'Tulcea', lat: 45.171600, lng: 28.791400),
      (name: 'Vaslui', lat: 46.640700, lng: 27.727600),
      (name: 'Zalău', lat: 47.186000, lng: 23.057000),
    ];
    final selected = await showModalBottomSheet<({String name, double lat, double lng, bool useGps})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Choose your area',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(
                      context,
                      (name: 'your location', lat: 0.0, lng: 0.0, useGps: true),
                    ),
                    icon: const Icon(Icons.my_location),
                    label: const Text('Use my current GPS location'),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Or jump to any Romanian county city (42)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: presets
                          .map(
                            (city) => SizedBox(
                              height: 48,
                              child: OutlinedButton.icon(
                                onPressed: () => Navigator.pop(
                                  context,
                                  (
                                    name: city.name,
                                    lat: city.lat,
                                    lng: city.lng,
                                    useGps: false,
                                  ),
                                ),
                                icon: const Icon(Icons.location_city_outlined, size: 18),
                                label: Text(city.name),
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected.useGps) {
      await _showCurrentLocation();
    } else {
      setState(() => _locating = true);
      try {
        await _applyAreaSelection(
          MapCoordinate(selected.lat, selected.lng),
          areaLabel: selected.name,
          isDevice: false,
        );
      } finally {
        if (mounted) setState(() => _locating = false);
      }
    }
  }

  void _showLocationError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('[APP-017] $message')),
    );
  }

  void _scheduleViewportLoad() {
    _viewportDebounce?.cancel();
    final requestId = ++_requestId;
    _viewportDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_loadPromotions(_viewport, requestId));
    });
  }

  Future<void> _loadPromotions(MapViewport viewport, int requestId) async {
    if (mounted) setState(() => _loading = true);
    final repo = ref.read(promotionRepositoryProvider);
    final center = _center;
    final filters = <String, Object?>{
      'query': _query.trim(),
      'categories': _categories.map((category) => category.value).toList(),
      'chain_id': _chainId ?? '',
      'ending_within_48h': _endingWithin48Hours,
      'min_discount_pct': _minimumDiscount,
      'radius_meters': _radiusMeters,
    };
    try {
      final resultFuture = repo.searchNear(
        centerLatitude: center.latitude,
        centerLongitude: center.longitude,
        radiusMeters: _radiusMeters,
        minLongitude: viewport.minLongitude,
        minLatitude: viewport.minLatitude,
        maxLongitude: viewport.maxLongitude,
        maxLatitude: viewport.maxLatitude,
        filters: filters,
        widenWhenEmpty: !_strictRadius,
        onStalePreview: (stale) {
          if (!mounted || requestId != _requestId || !_loading) return;
          setState(() {
            _promotions = stale.promotions;
            _fromCache = stale.fromCache;
          });
        },
      );
      final bestPriceFuture = _query.trim().isEmpty
          ? Future<BestPriceResult?>.value(null)
          : repo.bestPriceNear(
              product: _query.trim(),
              latitude: center.latitude,
              longitude: center.longitude,
              radiusMeters: _radiusMeters,
            );
      final result = await resultFuture;
      final bestPrice = await bestPriceFuture;
      final trimmedQuery = _query.trim();
      List<ItemStoreMatch> regularMatches = const [];
      if (trimmedQuery.length >= 2) {
        final cachedRows =
            await ref.read(appDatabaseProvider).readCachedPromotions();
        final cachedPromos =
            cachedRows.map(Promotion.fromCache).toList(growable: false);
        final activeSaleStoreIds = result.promotions
            .map((p) => p.storeId)
            .whereType<String>()
            .toSet();
        regularMatches =
            await ref.read(itemStoreFinderProvider).findNearestShopsForItem(
                  query: trimmedQuery,
                  centerLatitude: center.latitude,
                  centerLongitude: center.longitude,
                  extraPromotions: [...result.promotions, ...cachedPromos],
                  excludeStoreIds: activeSaleStoreIds,
                );
      }
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _center = center;
        _viewport = viewport;
        _promotions = result.promotions;
        _regularItemMatches = regularMatches;
        if (trimmedQuery.length < 2) {
          _focusedRegularPin = null;
        }
        _coverage = result.coverage;
        _widened = result.widened;
        _radiusUsedMeters = result.radiusUsedMeters;
        _fromCache = result.fromCache;
        _bestPrice = bestPrice;
        _loading = false;
      });
    } on Exception {
      if (!mounted || requestId != _requestId) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('[APP-009] Promotions could not be loaded. Try again.'),
        ),
      );
    }
  }

  Future<void> _notifyUncoveredArea() async {
    await ref.read(promotionRepositoryProvider).notifyDemandArea(
          latitude: _center.latitude,
          longitude: _center.longitude,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Noted! We recorded interest for this area to prioritize coverage.',
        ),
      ),
    );
  }

  List<Promotion> get _visiblePromotions {
    final maxAllowedMeters = _strictRadius ? _radiusMeters : _radiusUsedMeters;
    if (identical(_cachedSourcePromotions, _promotions) &&
        _cachedDistanceCenter == _center &&
        _cachedMaxAllowedMeters == maxAllowedMeters &&
        _cachedSort == _sort) {
      return _cachedVisiblePromotions;
    }

    final distances = <String, double>{};
    final promotions = <Promotion>[];
    for (final promotion in _promotions) {
      final d = _computeDistance(promotion);
      distances['${promotion.id}|${promotion.storeId ?? ''}'] = d;
      if (!d.isFinite || d <= maxAllowedMeters + 50) {
        promotions.add(promotion);
      }
    }
    promotions.sort((first, second) {
      switch (_sort) {
        case PromotionSort.distance:
          final da =
              distances['${first.id}|${first.storeId ?? ''}'] ?? double.infinity;
          final db = distances['${second.id}|${second.storeId ?? ''}'] ??
              double.infinity;
          return da.compareTo(db);
        case PromotionSort.discount:
          return (second.discountPercent ?? 0)
              .compareTo(first.discountPercent ?? 0);
        case PromotionSort.endDate:
          return (first.validTo ?? DateTime.utc(9999))
              .compareTo(second.validTo ?? DateTime.utc(9999));
      }
    });
    _cachedSourcePromotions = _promotions;
    _cachedDistanceCenter = _center;
    _cachedMaxAllowedMeters = maxAllowedMeters;
    _cachedSort = _sort;
    _cachedDistances = distances;
    _cachedVisiblePromotions = List<Promotion>.unmodifiable(promotions);
    return _cachedVisiblePromotions;
  }

  double _computeDistance(Promotion promotion) {
    final latitude = promotion.latitude;
    final longitude = promotion.longitude;
    if (latitude == null || longitude == null) return double.infinity;
    return _distanceBetween(_center, MapCoordinate(latitude, longitude));
  }

  double _distance(Promotion promotion) {
    if (_cachedDistanceCenter == _center) {
      final cached =
          _cachedDistances['${promotion.id}|${promotion.storeId ?? ''}'];
      if (cached != null) return cached;
    }
    return _computeDistance(promotion);
  }

  double _distanceBetween(MapCoordinate a, MapCoordinate b) {
    const earthRadius = 6371000.0;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLng = (b.longitude - a.longitude) * math.pi / 180;
    final haversine = math.pow(math.sin(deltaLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(deltaLng / 2), 2);
    return earthRadius * 2 * math.asin(math.sqrt(haversine));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationSubscription?.cancel();
    _viewportDebounce?.cancel();
    _autoActualiseTimer?.cancel();
    _sheetFraction.dispose();
    _topSearchController.dispose();
    _topSearchFocus.dispose();
    super.dispose();
  }

  void _openSearchOverlay() {
    if (_topSearchController.text != _query) {
      _topSearchController.text = _query;
    }
    setState(() {
      _searchOverlayOpen = true;
      _selectedPromotionId = null;
      _pinnedClusterPromotions = const [];
      _pinnedClusterIndex = 0;
    });
    _topSearchFocus.requestFocus();
  }

  void _closeSearchOverlay() {
    if (!_searchOverlayOpen) return;
    _topSearchFocus.unfocus();
    setState(() => _searchOverlayOpen = false);
  }

  Future<void> _selectQuickCity(String name, double lat, double lng) async {
    _closeSearchOverlay();
    setState(() => _locating = true);
    try {
      await _applyAreaSelection(
        MapCoordinate(lat, lng),
        areaLabel: name,
        isDevice: false,
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _recordFilterUse() async {
    final now = DateTime.now();
    if ((_query.trim().isEmpty &&
            _categories.isEmpty &&
            _chainId == null &&
            !_endingWithin48Hours &&
            _minimumDiscount == 0) ||
        (_lastFilterEvent != null &&
            now.difference(_lastFilterEvent!) < const Duration(seconds: 2))) {
      return;
    }
    _lastFilterEvent = now;
    await ref
        .read(analyticsRepositoryProvider)
        .record(AnalyticsEvent.filterUse);
  }

  void _openPromotion(Promotion promotion) {
    unawaited(
      ref
          .read(analyticsRepositoryProvider)
          .record(AnalyticsEvent.promotionView),
    );
    setState(() => _selectedPromotionId = promotion.id);
    unawaited(showPromotionSheet(context, promotion));
  }

  void _selectMapPromotion(Promotion promotion) {
    unawaited(
      ref
          .read(analyticsRepositoryProvider)
          .record(AnalyticsEvent.promotionView),
    );
    final visible = _visiblePromotions;
    final cluster = <Promotion>[promotion];
    for (final candidate in visible) {
      if (candidate.id == promotion.id &&
          candidate.storeId == promotion.storeId) {
        continue;
      }
      final sameStore =
          promotion.storeId != null && candidate.storeId == promotion.storeId;
      final nearSameDot = promotion.latitude != null &&
          promotion.longitude != null &&
          candidate.latitude != null &&
          candidate.longitude != null &&
          _distanceBetween(
                MapCoordinate(promotion.latitude!, promotion.longitude!),
                MapCoordinate(candidate.latitude!, candidate.longitude!),
              ) <=
              160;
      if (sameStore || nearSameDot) {
        cluster.add(candidate);
      }
    }
    setState(() {
      _selectedPromotionId = promotion.id;
      _pinnedClusterPromotions = cluster;
      _pinnedClusterIndex = 0;
    });
    final lat = promotion.latitude;
    final lng = promotion.longitude;
    if (lat != null && lng != null) {
      final latSpan = (_viewport.maxLatitude - _viewport.minLatitude).abs();
      final shiftSouth = latSpan > 0.002 ? latSpan * 0.16 : 0.004;
      _ignoreNextViewportChange = true;
      _lastProgrammaticMoveAt = DateTime.now();
      unawaited(
        ref.read(mapAdapterProvider).moveTo(
              MapCoordinate((lat - shiftSouth).clamp(-89.9, 89.9), lng),
            ),
      );
    }
  }

  void _focusRegularItemOnMap(ItemStoreMatch match) {
    FocusScope.of(context).unfocus();
    final pin = match.toMapPromotion();
    setState(() {
      _tabIndex = 0;
      _focusedRegularPin = pin;
      _selectedPromotionId = pin.id;
      _pinnedClusterPromotions = [pin];
      _pinnedClusterIndex = 0;
    });
    final lat = pin.latitude;
    final lng = pin.longitude;
    if (lat != null && lng != null) {
      final latSpan = (_viewport.maxLatitude - _viewport.minLatitude).abs();
      final shiftSouth = latSpan > 0.002 ? latSpan * 0.16 : 0.004;
      _ignoreNextViewportChange = true;
      _lastProgrammaticMoveAt = DateTime.now();
      unawaited(
        ref.read(mapAdapterProvider).moveTo(
              MapCoordinate((lat - shiftSouth).clamp(-89.9, 89.9), lng),
              radiusMeters: 2500,
            ),
      );
    }
  }

  void _dismissPinPreview() {
    setState(() {
      _selectedPromotionId = null;
      _focusedRegularPin = null;
      _pinnedClusterPromotions = const [];
      _pinnedClusterIndex = 0;
    });
  }

  Future<void> _navigateToPromotion(Promotion promotion) async {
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
    final geoUri = geoNavigationUri(latitude, longitude, address: address);
    try {
      if (!await launchUrl(mapsUri, mode: LaunchMode.externalApplication) &&
          !await launchUrl(geoUri, mode: LaunchMode.externalApplication) &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-010] Could not open a navigation app.'),
          ),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-010] Could not open a navigation app.'),
          ),
        );
      }
    }
  }

  Future<void> _openOsmAttribution() async {
    try {
      final opened = await launchUrl(
        Uri.https('www.openstreetmap.org', '/copyright'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-010] Could not open the attribution page.'),
          ),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-010] Could not open the attribution page.'),
          ),
        );
      }
    }
  }

  int get _maxSearchRadiusMeters =>
      ref.read(launchConfigProvider).maxSearchRadiusKm * 1000;

  void _setRadius(int radiusMeters, {bool animateMap = true}) {
    final clamped = radiusMeters.clamp(500, _maxSearchRadiusMeters);
    HapticFeedback.selectionClick();
    _viewportDebounce?.cancel();
    setState(() {
      _strictRadius = true;
      _radiusMeters = clamped;
      _radiusUsedMeters = clamped;
      _widened = false;
    });
    final requestId = ++_requestId;
    unawaited(_loadPromotions(_viewport, requestId));
    if (animateMap && _tabIndex == 0) {
      unawaited(_moveMapTo(_center, radiusMeters: clamped));
    }
  }

  Future<void> _showRangeMeterSheet() async {
    final distanceUnit = ref.read(distanceUnitProvider).maybeWhen(
          data: (value) => value,
          orElse: () => 'km',
        );
    final filters = <String, Object?>{
      'query': _query.trim(),
      'categories': _categories.map((category) => category.value).toList(),
      'chain_id': _chainId ?? '',
      'ending_within_48h': _endingWithin48Hours,
      'min_discount_pct': _minimumDiscount,
    };
    List<Promotion> previewCandidates;
    try {
      previewCandidates = await ref
          .read(promotionRepositoryProvider)
          .cachedMatchingForRangePreview(filters);
    } on Exception {
      previewCandidates = _promotions;
    }
    if (!mounted) return;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _RangeMeterSheet(
        initialRadiusMeters: _radiusMeters,
        maxSearchRadiusKm: ref.read(launchConfigProvider).maxSearchRadiusKm,
        distanceUnit: distanceUnit,
        center: _center,
        previewCandidates: previewCandidates,
      ),
    );
    if (selected != null && mounted) {
      _setRadius(selected);
    }
  }

  void _expandOrClearFilters() {
    if (_radiusMeters < _maxSearchRadiusMeters) {
      _setRadius(_nextRadius(_radiusMeters, _maxSearchRadiusMeters));
      return;
    }
    setState(() {
      _query = '';
      _categories = {};
      _chainId = null;
      _endingWithin48Hours = false;
      _minimumDiscount = 0;
    });
    _scheduleViewportLoad();
  }

  void _toggleCategory(PromotionCategory category) {
    setState(() {
      if (!_categories.add(category)) _categories.remove(category);
    });
    _scheduleViewportLoad();
    unawaited(_recordFilterUse());
  }

  Future<void> _showFilters() async {
    final repo = ref.read(promotionRepositoryProvider);
    List<Map<String, dynamic>> chains;
    List<Promotion> previewCandidates;
    try {
      chains = await repo.chains();
      previewCandidates = await repo.cachedMatchingForRangePreview({
        'query': _query.trim(),
      });
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('[APP-016] Store chains could not load.')),
      );
      return;
    }
    if (!mounted) return;
    final distanceUnit = ref.read(distanceUnitProvider).maybeWhen(
          data: (value) => value,
          orElse: () => 'km',
        );
    final strings = AppStrings.of(ref.read(appLanguageProvider).valueOrNull);
    final result = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _PromotionFilterSheet(
        chains: chains,
        categories: _categories,
        chainId: _chainId,
        endingWithin48Hours: _endingWithin48Hours,
        minimumDiscount: _minimumDiscount,
        radiusMeters: _radiusMeters,
        maxSearchRadiusKm: ref.read(launchConfigProvider).maxSearchRadiusKm,
        distanceUnit: distanceUnit,
        center: _center,
        previewCandidates: previewCandidates.isEmpty
            ? _promotions
            : previewCandidates,
        strings: strings,
      ),
    );
    if (result == null || !mounted) return;
    final selectedRadius = result['radius_meters'] as int?;
    final radiusChanged = selectedRadius != null &&
        selectedRadius.clamp(500, _maxSearchRadiusMeters) != _radiusMeters;
    setState(() {
      _categories = result['categories']! as Set<PromotionCategory>;
      _chainId = result['chain_id'] as String?;
      _endingWithin48Hours = result['ending_within_48h']! as bool;
      _minimumDiscount = result['min_discount_pct']! as double;
      if (selectedRadius != null) {
        _radiusMeters = selectedRadius.clamp(500, _maxSearchRadiusMeters);
        _radiusUsedMeters = _radiusMeters;
        _strictRadius = true;
        _widened = false;
      }
    });
    _viewportDebounce?.cancel();
    unawaited(_loadPromotions(_viewport, ++_requestId));
    if (radiusChanged && _tabIndex == 0) {
      unawaited(
        ref
            .read(mapAdapterProvider)
            .moveTo(_center, radiusMeters: _radiusMeters),
      );
    }
    unawaited(_recordFilterUse());
  }

  Future<void> _toggleSaved(Promotion promotion) async {
    try {
      final repository = ref.read(savedPromotionsRepositoryProvider);
      final alreadySaved = await repository.contains(promotion.id);
      if (alreadySaved) {
        await repository.remove(promotion.id);
      } else {
        await repository.save(promotion);
      }
      ref.invalidate(savedPromotionsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                alreadySaved
                    ? 'Removed from saved offers.'
                    : 'Saved to your offers.',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('[APP-019] Could not update saved offers.')),
        );
      }
    }
  }

  Future<void> _sharePromotion(Promotion promotion) async {
    try {
      final shareUrl = '${AppConfig.publicWebBaseUrl}/p/${promotion.id}';
      final parts = <String>[
        promotion.title,
        if (promotion.promoPrice != null)
          'Price: ${promotion.promoPrice!.toStringAsFixed(2)} ${promotion.currency ?? 'RON'}',
        if (promotion.discountPercent != null)
          'Discount: ${promotion.discountPercent!.round()}%',
        if (promotion.storeName != null) 'Store: ${promotion.storeName}',
        shareUrl,
      ];
      await SharePlus.instance.share(
        ShareParams(text: parts.join('\n'), subject: promotion.title),
      );
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('[APP-020] Could not share this promotion.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visiblePromotions;
    final activeFilterCount = (_categories.isEmpty ? 0 : 1) +
        (_chainId == null ? 0 : 1) +
        (_endingWithin48Hours ? 1 : 0) +
        (_minimumDiscount > 0 ? 1 : 0);
    final distanceUnit = ref.watch(distanceUnitProvider).maybeWhen(
          data: (value) => value,
          orElse: () => 'km',
        );
    final strings = AppStrings.of(ref.watch(appLanguageProvider).valueOrNull);
    final savedIds = ref.watch(savedPromotionsProvider).maybeWhen(
          data: (items) => items.map((item) => item.id).toSet(),
          orElse: () => const <String>{},
        );
    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;
    final overlayStyle = (isLight
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light)
        .copyWith(
      statusBarColor: theme.colorScheme.surface,
      statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
      statusBarBrightness: isLight ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        extendBody: false,
        backgroundColor: theme.colorScheme.surface,
        body: ColoredBox(
          color: theme.colorScheme.surface,
          child: SafeArea(
            top: true,
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hasSelectedPinPreview = _tabIndex == 0 &&
                    _selectedPromotionId != null &&
                    _pinnedClusterPromotions.isNotEmpty;
                final safeClusterIndex = hasSelectedPinPreview
                    ? _pinnedClusterIndex.clamp(
                        0,
                        _pinnedClusterPromotions.length - 1,
                      )
                    : 0;
                final regularMapPins = _regularItemMatches.isEmpty
                    ? const <Promotion>[]
                    : _regularItemMatches
                        .map((m) => m.toMapPromotion())
                        .toList(growable: false);
                final bool needsExtraMapPins =
                    (visible.isEmpty &&
                            _query.trim().isNotEmpty &&
                            regularMapPins.isNotEmpty) ||
                        (_focusedRegularPin != null &&
                            !visible.any((p) => p.id == _focusedRegularPin!.id) &&
                            !(visible.isEmpty &&
                                regularMapPins.any(
                                  (p) => p.id == _focusedRegularPin!.id,
                                )));
                final mapPromotions = needsExtraMapPins
                    ? <Promotion>[
                        ...visible,
                        if (visible.isEmpty && _query.trim().isNotEmpty)
                          ...regularMapPins,
                        if (_focusedRegularPin != null &&
                            !visible.any((p) => p.id == _focusedRegularPin!.id) &&
                            !(visible.isEmpty &&
                                regularMapPins.any(
                                  (p) => p.id == _focusedRegularPin!.id,
                                )))
                          _focusedRegularPin!,
                      ]
                    : visible;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: ref.watch(mapAdapterProvider).build(
                            initialCenter: _center,
                            promotions: mapPromotions,
                            selectedPromotionId: _selectedPromotionId,
                            userLocation: _userLocation,
                            rangeCenter: _center,
                            radiusMeters: _radiusMeters,
                            onViewportChanged: (viewport) {
                              _viewport = viewport;
                              if (_ignoreNextViewportChange) {
                                _ignoreNextViewportChange = false;
                                return;
                              }
                              final recentlyMoved =
                                  _lastProgrammaticMoveAt != null &&
                                      DateTime.now().difference(
                                            _lastProgrammaticMoveAt!,
                                          ) <
                                          const Duration(milliseconds: 1500);
                              if (recentlyMoved && _followUserLocation) {
                                _scheduleViewportLoad();
                                return;
                              }
                              if (_followUserLocation &&
                                  _userLocation != null &&
                                  _distanceBetween(
                                        viewport.center,
                                        _userLocation!,
                                      ) >
                                      350) {
                                setState(() {
                                  _followUserLocation = false;
                                  if (_customAreaName == 'My area') {
                                    _customAreaName = null;
                                  }
                                });
                              }
                              _center = viewport.center;
                              _scheduleViewportLoad();
                            },
                            onPromotionTap: _selectMapPromotion,
                          ),
                    ),
                    if (_tabIndex != 0)
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(color: Color(0x330D1915)),
                        ),
                      ),
                    if (_tabIndex == 0 && _searchOverlayOpen)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _closeSearchOverlay,
                          child: ColoredBox(
                            color: isLight
                                ? Colors.black.withValues(alpha: 0.16)
                                : Colors.black.withValues(alpha: 0.42),
                          ),
                        ),
                      ),
                    if (_tabIndex == 0 &&
                        hasSelectedPinPreview &&
                        !_searchOverlayOpen)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 12,
                        child: RepaintBoundary(
                          child: _MapPinPreviewCard(
                            key: const ValueKey('map-pin-preview-card'),
                            promotions: _pinnedClusterPromotions,
                            currentIndex: safeClusterIndex,
                            distanceMeters: _distance(
                              _pinnedClusterPromotions[safeClusterIndex],
                            ),
                            isSaved: savedIds.contains(
                              _pinnedClusterPromotions[safeClusterIndex].id,
                            ),
                            onIndexChanged: (nextIndex) => setState(() {
                              _pinnedClusterIndex = nextIndex;
                              _selectedPromotionId =
                                  _pinnedClusterPromotions[nextIndex].id;
                            }),
                            onClose: _dismissPinPreview,
                            onOpenDetails: _openPromotion,
                            onNavigate: (p) =>
                                unawaited(_navigateToPromotion(p)),
                            onSave: _toggleSaved,
                          ),
                        ),
                      )
                    else if (_tabIndex == 0 && !_searchOverlayOpen)
                      NotificationListener<DraggableScrollableNotification>(
                        onNotification: (notification) {
                          if ((notification.extent - _sheetFraction.value)
                                  .abs() >
                              0.01) {
                            _sheetFraction.value = notification.extent;
                          }
                          return false;
                        },
                        child: RepaintBoundary(
                          child: _NearbySheet(
                            promotions: visible,
                            query: _query,
                            regularItemMatches: _regularItemMatches,
                            loading: _loading,
                            radiusMeters: _radiusMeters,
                            radiusUsedMeters: _radiusUsedMeters,
                            widened: _widened,
                            coverage: _coverage,
                            fromCache: _fromCache,
                            hasActiveFilters: activeFilterCount > 0 ||
                                _query.trim().isNotEmpty,
                            distanceUnit: distanceUnit,
                            distanceOf: _distance,
                            strings: strings,
                            savedIds: savedIds,
                            actualisationReport: _actualisationReport,
                            onAutoActualiseTap: () =>
                                unawaited(_runAutoActualisation(manual: true)),
                            onPromotionTap: _openPromotion,
                            onShowRegularOnMap: _focusRegularItemOnMap,
                            onNavigateRegular: (m) => unawaited(
                              _navigateToPromotion(m.toMapPromotion()),
                            ),
                            onSaveTap: _toggleSaved,
                            onShareTap: (p) => unawaited(_sharePromotion(p)),
                            canExpandRadius:
                                _radiusMeters < _maxSearchRadiusMeters,
                            onEmptyAction: _expandOrClearFilters,
                            onNotifyUncoveredTap: _notifyUncoveredArea,
                            sort: _sort,
                            onSortChanged: (sort) =>
                                setState(() => _sort = sort),
                          ),
                        ),
                      )
                    else if (_tabIndex != 0)
                      Positioned.fill(
                        top: 0,
                        child: _tabPanel(visible, strings, savedIds),
                      ),
                    if (_tabIndex == 0 && !_searchOverlayOpen)
                      ValueListenableBuilder<double>(
                        valueListenable: _sheetFraction,
                        builder: (context, sheetFraction, child) {
                          final showControls =
                              hasSelectedPinPreview || sheetFraction < 0.56;
                          if (!showControls) {
                            return const SizedBox.shrink();
                          }
                          final sheetBottomOffset = hasSelectedPinPreview
                              ? 276.0
                              : (constraints.maxHeight * sheetFraction) + 12;
                          return Positioned(
                            left: 16,
                            right: 16,
                            bottom: sheetBottomOffset.clamp(
                              16.0,
                              math.max(16.0, constraints.maxHeight - 160),
                            ),
                            child: child!,
                          );
                        },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Flexible(
                              child: Semantics(
                                button: true,
                                label: 'Map data attribution and licences',
                                child: LiquidGlassSurface(
                                  borderRadius: BorderRadius.circular(14),
                                  blurSigma: 14,
                                  child: InkWell(
                                    onTap: () => context.push('/about'),
                                    onLongPress: _openOsmAttribution,
                                    borderRadius: BorderRadius.circular(14),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      child: Text(
                                        '© OpenStreetMap',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: RepaintBoundary(
                                child: _NearbyLocationButton(
                                  loading: _locating,
                                  active: _followUserLocation &&
                                      _userLocation != null,
                                  onPressed:
                                      _locating ? null : _showCurrentLocation,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_tabIndex == 0)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: RepaintBoundary(
                          child: _MapHeader(
                            locationLabel: _customAreaName ??
                                ref.read(launchConfigProvider).city,
                            query: _query,
                            resultCount: visible.length,
                            loading: _loading,
                            activeFilterCount: activeFilterCount,
                            radiusMeters: _radiusMeters,
                            distanceUnit: distanceUnit,
                            categories: _categories,
                            strings: strings,
                            expanded: _searchOverlayOpen,
                            maxTrayHeight:
                                math.max(180.0, constraints.maxHeight - 96),
                            controller: _topSearchController,
                            focusNode: _topSearchFocus,
                            quickCities: _quickCityPresets,
                            isMyAreaActive: _followUserLocation,
                            onExpandTap: _openSearchOverlay,
                            onCollapseTap: _closeSearchOverlay,
                            onQueryChanged: (value) {
                              setState(() {
                                _query = value;
                                if (value.trim().length < 2) {
                                  _regularItemMatches = const [];
                                }
                              });
                              unawaited(_recordFilterUse());
                              _scheduleViewportLoad();
                            },
                            onSearchSubmitted: () {
                              _closeSearchOverlay();
                              if (_query.trim().isNotEmpty) {
                                setState(() => _tabIndex = 1);
                              }
                            },
                            onClearQuery: () {
                              _topSearchController.clear();
                              setState(() {
                                _query = '';
                                _regularItemMatches = const [];
                              });
                              _scheduleViewportLoad();
                            },
                            onUseMyAreaTap: () {
                              _closeSearchOverlay();
                              unawaited(_showCurrentLocation());
                            },
                            onQuickCityTap: (name, lat, lng) =>
                                unawaited(_selectQuickCity(name, lat, lng)),
                            onAllCitiesTap: () {
                              _closeSearchOverlay();
                              unawaited(_showAreaPickerSheet());
                            },
                            onRadiusTap: () {
                              _closeSearchOverlay();
                              unawaited(_showRangeMeterSheet());
                            },
                            onCategoryTap: _toggleCategory,
                            onFiltersTap: () {
                              _closeSearchOverlay();
                              unawaited(_showFilters());
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        bottomNavigationBar: _PromoNavigationDock(
          selectedIndex: _tabIndex,
          strings: strings,
          onSelected: (index) {
            final switchedToExplore = index == 0 && _tabIndex != 0;
            _topSearchFocus.unfocus();
            setState(() {
              _tabIndex = index;
              _searchOverlayOpen = false;
            });
            if (index == 1) unawaited(_recordFilterUse());
            if (switchedToExplore && _strictRadius) {
              unawaited(
                ref
                    .read(mapAdapterProvider)
                    .moveTo(_center, radiusMeters: _radiusMeters),
              );
            }
          },
        ),
      ),
    );
  }

  Widget _tabPanel(
    List<Promotion> visible,
    AppStrings strings,
    Set<String> savedIds,
  ) {
    switch (_tabIndex) {
      case 1:
        return _SearchPanel(
          query: _query,
          promotions: visible,
          regularItemMatches: _regularItemMatches,
          loading: _loading,
          categories: _categories,
          radiusMeters: _radiusMeters,
          maxSearchRadiusKm: ref.read(launchConfigProvider).maxSearchRadiusKm,
          radiusUsedMeters: _radiusUsedMeters,
          widened: _widened,
          coverage: _coverage,
          bestPrice: _bestPrice,
          distanceUnit: ref.watch(distanceUnitProvider).maybeWhen(
                data: (value) => value,
                orElse: () => 'km',
              ),
          distanceOf: _distance,
          strings: strings,
          savedIds: savedIds,
          center: _center,
          userLocation: _userLocation,
          selectedPromotionId: _selectedPromotionId,
          onQueryChanged: (value) {
            setState(() {
              _query = value;
              if (value.trim().length < 2) {
                _regularItemMatches = const [];
                _focusedRegularPin = null;
              }
            });
            _scheduleViewportLoad();
          },
          onSearchSubmitted: (_) {
            _scheduleViewportLoad();
            unawaited(_recordFilterUse());
          },
          onCategoryTap: _toggleCategory,
          onRadiusChanged: _setRadius,
          onPromotionTap: _openPromotion,
          onShowRegularOnMap: _focusRegularItemOnMap,
          onNavigateRegular: (m) =>
              unawaited(_navigateToPromotion(m.toMapPromotion())),
          onSaveTap: _toggleSaved,
          onShareTap: (p) => unawaited(_sharePromotion(p)),
          canExpandRadius: _radiusMeters < _maxSearchRadiusMeters,
          onEmptyAction: _expandOrClearFilters,
          onNotifyUncoveredTap: _notifyUncoveredArea,
          onShowOnMap: () {
            FocusScope.of(context).unfocus();
            setState(() => _tabIndex = 0);
          },
          sort: _sort,
          onSortChanged: (sort) => setState(() => _sort = sort),
        );
      case 2:
        return SmartBasketPanel(
          promotions: visible,
          onPromotionTap: _openPromotion,
        );
      case 3:
        return _SavedPanel(
          onPromotionTap: _openPromotion,
          onShareTap: (p) => unawaited(_sharePromotion(p)),
          distanceOf: _distance,
          strings: strings,
        );
      case 4:
        return SettingsPanel(
          onWatchlistTap: () =>
              unawaited(_showOverlaySheet(context, const WatchlistScreen())),
          onFeedbackTap: () =>
              unawaited(_showOverlaySheet(context, const FeedbackScreen())),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

Future<void> _showOverlaySheet(BuildContext context, Widget child) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.92,
        child: child,
      ),
    );

const List<int> _kRangeStopsMeters = [
  500,
  1000,
  1500,
  2000,
  3000,
  5000,
  7500,
  10000,
  15000,
  25000,
  35000,
  50000,
];

List<int> _rangeStopsForMax(int maxSearchRadiusKm) {
  final maxMeters = math.max(500, maxSearchRadiusKm * 1000);
  final stops =
      _kRangeStopsMeters.where((step) => step <= maxMeters).toList();
  if (stops.isEmpty || stops.last != maxMeters) {
    stops.add(maxMeters);
  }
  return stops;
}

int _nearestStopIndex(int radiusMeters, List<int> stops) {
  var bestIndex = 0;
  var bestDiff = (stops[0] - radiusMeters).abs();
  for (var i = 1; i < stops.length; i++) {
    final diff = (stops[i] - radiusMeters).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      bestIndex = i;
    }
  }
  return bestIndex;
}

int _nextRadius(int current, int maxRadiusMeters) {
  for (final step in _kRangeStopsMeters) {
    if (step > current && step <= maxRadiusMeters) {
      return step;
    }
  }
  return maxRadiusMeters;
}

String _radiusLabel(int meters, String unit) {
  if (unit == 'mi') return '${(meters / 1609.344).toStringAsFixed(1)} mi';
  if (meters < 1000) return '$meters m';
  if (meters % 1000 == 0) return '${meters ~/ 1000} km';
  return '${(meters / 1000).toStringAsFixed(1)} km';
}

enum PromotionSort {
  distance('Distance'),
  discount('Discount'),
  endDate('End date');

  const PromotionSort(this.label);
  final String label;
}

class _LocationFailure implements Exception {
  const _LocationFailure(this.message);
  final String message;
}

class _SortControl extends StatelessWidget {
  const _SortControl({required this.value, required this.onChanged});
  final PromotionSort value;
  final ValueChanged<PromotionSort> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButton<PromotionSort>(
        value: value,
        isDense: true,
        underline: const SizedBox.shrink(),
        items: PromotionSort.values
            .map((sort) =>
                DropdownMenuItem(value: sort, child: Text(sort.label)))
            .toList(growable: false),
        onChanged: (sort) {
          if (sort != null) onChanged(sort);
        },
      );
}

class _PromoNavigationDock extends StatelessWidget {
  const _PromoNavigationDock({
    required this.selectedIndex,
    required this.strings,
    required this.onSelected,
  });

  final int selectedIndex;
  final AppStrings strings;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final destinations = [
      (label: strings.navExplore, icon: Icons.explore_outlined, selected: Icons.explore),
      (label: strings.navSearch, icon: Icons.manage_search, selected: Icons.manage_search),
      (
        label: strings.navBasket,
        icon: Icons.shopping_basket_outlined,
        selected: Icons.shopping_basket,
      ),
      (label: strings.navSaved, icon: Icons.bookmark_border, selected: Icons.bookmark),
      (label: strings.navSettings, icon: Icons.tune, selected: Icons.tune),
    ];
    final scheme = Theme.of(context).colorScheme;
    final isLight = Theme.of(context).brightness == Brightness.light;
    return LiquidGlassSurface(
      borderRadius: BorderRadius.zero,
      blurSigma: 20,
      strong: true,
      shadows: const [],
      border: Border(
        top: BorderSide(
          color: isLight
              ? scheme.outlineVariant
              : Colors.white.withValues(alpha: 0.16),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Padding(
            // Extra +10 px bottom lift so iPhone users tap comfortably above the home bar.
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 16),
            child: SizedBox(
              height: 60,
              child: Row(
                children: List.generate(destinations.length, (index) {
                  final destination = destinations[index];
                  final selected = selectedIndex == index;
                  return Expanded(
                    child: Semantics(
                      button: true,
                      selected: selected,
                      label: destination.label,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => onSelected(index),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? (isLight
                                    ? scheme.primary.withValues(alpha: 0.14)
                                    : scheme.primary.withValues(alpha: 0.22))
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(18),
                            border: selected
                                ? Border.all(
                                    color: scheme.primary
                                        .withValues(alpha: isLight ? 0.35 : 0.5),
                                  )
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                selected
                                    ? destination.selected
                                    : destination.icon,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: 0.68),
                                size: 22,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                destination.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: selected
                                          ? scheme.primary
                                          : scheme.onSurface
                                              .withValues(alpha: 0.72),
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NearbyLocationButton extends StatelessWidget {
  const _NearbyLocationButton({
    required this.loading,
    required this.active,
    required this.onPressed,
  });

  final bool loading;
  final bool active;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'My area',
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(20),
        blurSigma: 18,
        border: Border.all(
          color: active
              ? scheme.primary
              : scheme.primary.withValues(alpha: 0.38),
          width: active ? 1.8 : 1.2,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loading)
                      SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: scheme.primary,
                        ),
                      )
                    else
                      Icon(
                        active
                            ? Icons.my_location_rounded
                            : Icons.near_me_outlined,
                        color: scheme.primary,
                        size: 20,
                      ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'My area',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? scheme.primary : scheme.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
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

class _MapHeader extends StatelessWidget {
  const _MapHeader({
    required this.locationLabel,
    required this.query,
    required this.resultCount,
    required this.loading,
    required this.activeFilterCount,
    required this.radiusMeters,
    required this.distanceUnit,
    required this.categories,
    required this.strings,
    required this.expanded,
    required this.maxTrayHeight,
    required this.controller,
    required this.focusNode,
    required this.quickCities,
    required this.isMyAreaActive,
    required this.onExpandTap,
    required this.onCollapseTap,
    required this.onQueryChanged,
    required this.onSearchSubmitted,
    required this.onClearQuery,
    required this.onUseMyAreaTap,
    required this.onQuickCityTap,
    required this.onAllCitiesTap,
    required this.onRadiusTap,
    required this.onCategoryTap,
    required this.onFiltersTap,
  });

  final String locationLabel;
  final String query;
  final int resultCount;
  final bool loading;
  final int activeFilterCount;
  final int radiusMeters;
  final String distanceUnit;
  final Set<PromotionCategory> categories;
  final AppStrings strings;
  final bool expanded;
  final double maxTrayHeight;
  final TextEditingController controller;
  final FocusNode focusNode;
  final List<({String name, double lat, double lng})> quickCities;
  final bool isMyAreaActive;
  final VoidCallback onExpandTap;
  final VoidCallback onCollapseTap;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onSearchSubmitted;
  final VoidCallback onClearQuery;
  final VoidCallback onUseMyAreaTap;
  final void Function(String name, double lat, double lng) onQuickCityTap;
  final VoidCallback onAllCitiesTap;
  final VoidCallback onRadiusTap;
  final ValueChanged<PromotionCategory> onCategoryTap;
  final VoidCallback onFiltersTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LiquidGlassSurface(
            key: const ValueKey('map-top-search-bar'),
            borderRadius: BorderRadius.circular(26),
            blurSigma: 22,
            child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: expanded ? 'Close search menu' : 'Search',
                      onPressed: expanded ? onCollapseTap : onExpandTap,
                      icon: Icon(
                        expanded
                            ? Icons.arrow_back_rounded
                            : Icons.search_rounded,
                        color: scheme.primary,
                      ),
                    ),
                    Expanded(
                      child: expanded
                          ? TextField(
                              controller: controller,
                              focusNode: focusNode,
                              textInputAction: TextInputAction.search,
                              onChanged: onQueryChanged,
                              onSubmitted: (_) => onSearchSubmitted(),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                hintText:
                                    '${strings.searchHint} · $locationLabel',
                              ),
                            )
                          : InkWell(
                              onTap: onExpandTap,
                              borderRadius: BorderRadius.circular(22),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                child: Text(
                                  query.trim().isNotEmpty
                                      ? query.trim()
                                      : '${strings.searchHint} · $locationLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: query.trim().isNotEmpty
                                        ? scheme.onSurface
                                        : scheme.onSurface
                                            .withValues(alpha: 0.72),
                                    fontWeight: query.trim().isNotEmpty
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    if (activeFilterCount > 0 && !expanded)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '$activeFilterCount',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    if (query.trim().isNotEmpty || expanded)
                      IconButton(
                        tooltip: query.trim().isNotEmpty
                            ? 'Clear search'
                            : 'Close search menu',
                        visualDensity: VisualDensity.compact,
                        onPressed: query.trim().isNotEmpty
                            ? onClearQuery
                            : onCollapseTap,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: loading
                            ? SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.primary,
                                ),
                              )
                            : Text(
                                '$resultCount',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxTrayHeight),
              child: LiquidGlassSurface(
                key: const ValueKey('map-search-overlay-tray'),
                borderRadius: BorderRadius.circular(24),
                blurSigma: 24,
                strong: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'CITIES',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurface.withValues(alpha: 0.65),
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.9,
                              ),
                            ),
                            Text(
                              locationLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              avatar: Icon(
                                Icons.my_location_rounded,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: const Text('My area'),
                              selected: isMyAreaActive,
                              onSelected: (_) => onUseMyAreaTap(),
                            ),
                            for (final city in quickCities)
                              ChoiceChip(
                                label: Text(city.name),
                                selected: !isMyAreaActive &&
                                    locationLabel == city.name,
                                onSelected: (_) => onQuickCityTap(
                                  city.name,
                                  city.lat,
                                  city.lng,
                                ),
                              ),
                            ActionChip(
                              avatar: Icon(
                                Icons.location_city_outlined,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: const Text('All 42 cities'),
                              onPressed: onAllCitiesTap,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.5),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'CATEGORIES',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.65),
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.9,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: PromotionCategory.values
                              .map(
                                (category) => _CategoryChip(
                                  category: category,
                                  selected: categories.contains(category),
                                  onTap: () => onCategoryTap(category),
                                ),
                              )
                              .toList(growable: false),
                        ),
                        const SizedBox(height: 12),
                        Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.5),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _RadiusButton(
                              radiusMeters: radiusMeters,
                              distanceUnit: distanceUnit,
                              onTap: onRadiusTap,
                            ),
                            OutlinedButton.icon(
                              onPressed: onFiltersTap,
                              icon: const Icon(Icons.tune_rounded, size: 18),
                              label: Text(
                                activeFilterCount > 0
                                    ? 'Filters ($activeFilterCount)'
                                    : 'More filters',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RadiusButton extends StatelessWidget {
  const _RadiusButton({
    required this.radiusMeters,
    required this.distanceUnit,
    required this.onTap,
  });

  final int radiusMeters;
  final String distanceUnit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = _radiusLabel(radiusMeters, distanceUnit);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Search range $label. Tap to adjust.',
      child: Tooltip(
        message: 'Adjust search range',
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(17),
          elevation: 2,
          shadowColor: const Color(0xFF3B8CB8).withValues(alpha: 0.12),
          child: InkWell(
            key: const ValueKey('map-range-meter-button'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(17),
            child: Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.radar_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: scheme.onSurface.withValues(alpha: 0.65),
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

class _RangeMeterSlider extends StatelessWidget {
  const _RangeMeterSlider({
    required this.radiusMeters,
    required this.maxSearchRadiusKm,
    required this.distanceUnit,
    required this.onChanged,
  });

  final int radiusMeters;
  final int maxSearchRadiusKm;
  final String distanceUnit;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final stops = _rangeStopsForMax(maxSearchRadiusKm);
    final index = _nearestStopIndex(radiusMeters, stops);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Slider(
          key: const ValueKey('range-meter-slider'),
          value: index.toDouble(),
          min: 0,
          max: math.max(1, stops.length - 1).toDouble(),
          divisions: math.max(1, stops.length - 1),
          label: _radiusLabel(stops[index], distanceUnit),
          onChanged: (value) => onChanged(stops[value.round().clamp(0, stops.length - 1)]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _radiusLabel(stops.first, distanceUnit),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text(
                _radiusLabel(stops[stops.length ~/ 2], distanceUnit),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text(
                _radiusLabel(stops.last, distanceUnit),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RangeMeterSheet extends StatefulWidget {
  const _RangeMeterSheet({
    required this.initialRadiusMeters,
    required this.maxSearchRadiusKm,
    required this.distanceUnit,
    required this.center,
    required this.previewCandidates,
  });

  final int initialRadiusMeters;
  final int maxSearchRadiusKm;
  final String distanceUnit;
  final MapCoordinate center;
  final List<Promotion> previewCandidates;

  @override
  State<_RangeMeterSheet> createState() => _RangeMeterSheetState();
}

class _RangeMeterSheetState extends State<_RangeMeterSheet> {
  late int _selectedMeters = widget.initialRadiusMeters;

  static const List<int> _presetStops = [
    500,
    1000,
    2000,
    3000,
    5000,
    10000,
    25000,
    50000,
  ];

  double _distanceMeters(double lat, double lng) {
    const earthRadius = 6371000.0;
    final lat1 = widget.center.latitude * math.pi / 180;
    final lat2 = lat * math.pi / 180;
    final dLat = (lat - widget.center.latitude) * math.pi / 180;
    final dLng = (lng - widget.center.longitude) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
    return earthRadius * 2 * math.asin(math.sqrt(a));
  }

  ({int dealCount, int storeCount}) _previewIn(int meters) {
    final stores = <String>{};
    var count = 0;
    for (final promotion in widget.previewCandidates) {
      final lat = promotion.latitude;
      final lng = promotion.longitude;
      if (lat == null || lng == null) continue;
      if (_distanceMeters(lat, lng) <= meters) {
        count++;
        stores.add(
          promotion.storeId ?? promotion.storeName ?? '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}',
        );
      }
    }
    return (dealCount: count, storeCount: stores.length);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxMeters = math.max(500, widget.maxSearchRadiusKm * 1000);
    final presets = _presetStops.where((s) => s <= maxMeters).toList();
    if (presets.isEmpty || presets.last != maxMeters) {
      presets.add(maxMeters);
    }
    final stats = _previewIn(_selectedMeters);
    final label = _radiusLabel(_selectedMeters, widget.distanceUnit);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.radar_rounded, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Search range',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.accentSurface(context),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${stats.dealCount} ${stats.dealCount == 1 ? 'deal' : 'deals'} '
              'across ${stats.storeCount} ${stats.storeCount == 1 ? 'store' : 'stores'} '
              'within $label',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.72),
                  ),
            ),
            const SizedBox(height: 12),
            _RangeMeterSlider(
              radiusMeters: _selectedMeters,
              maxSearchRadiusKm: widget.maxSearchRadiusKm,
              distanceUnit: widget.distanceUnit,
              onChanged: (value) => setState(() => _selectedMeters = value),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: presets.map((preset) {
                final selected = _selectedMeters == preset;
                final chipLabel = _radiusLabel(preset, widget.distanceUnit);
                return ChoiceChip(
                  label: Text(chipLabel),
                  selected: selected,
                  onSelected: (_) => Navigator.pop(context, preset),
                );
              }).toList(growable: false),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, _selectedMeters),
                child: Text('Show ${stats.dealCount} deals within $label'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final PromotionCategory category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: category.label,
      child: Material(
        color: selected ? AppTheme.accentSurface(context) : scheme.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  category.icon,
                  size: 17,
                  color: selected
                      ? scheme.primary
                      : scheme.onSurface.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 6),
                Text(
                  category.label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected ? scheme.primary : scheme.onSurface,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NearbySheet extends StatelessWidget {
  const _NearbySheet({
    required this.promotions,
    required this.query,
    required this.regularItemMatches,
    required this.loading,
    required this.radiusMeters,
    required this.radiusUsedMeters,
    required this.widened,
    required this.coverage,
    required this.fromCache,
    required this.hasActiveFilters,
    required this.distanceUnit,
    required this.distanceOf,
    required this.strings,
    required this.savedIds,
    required this.actualisationReport,
    required this.onAutoActualiseTap,
    required this.onPromotionTap,
    required this.onShowRegularOnMap,
    required this.onNavigateRegular,
    required this.onSaveTap,
    required this.onShareTap,
    required this.canExpandRadius,
    required this.onEmptyAction,
    required this.onNotifyUncoveredTap,
    required this.sort,
    required this.onSortChanged,
  });

  final List<Promotion> promotions;
  final String query;
  final List<ItemStoreMatch> regularItemMatches;
  final bool loading;
  final int radiusMeters;
  final int radiusUsedMeters;
  final bool widened;
  final bool coverage;
  final bool fromCache;
  final bool hasActiveFilters;
  final String distanceUnit;
  final double Function(Promotion) distanceOf;
  final AppStrings strings;
  final Set<String> savedIds;
  final AutoActualisationReport? actualisationReport;
  final VoidCallback onAutoActualiseTap;
  final ValueChanged<Promotion> onPromotionTap;
  final ValueChanged<ItemStoreMatch> onShowRegularOnMap;
  final ValueChanged<ItemStoreMatch> onNavigateRegular;
  final ValueChanged<Promotion> onSaveTap;
  final ValueChanged<Promotion> onShareTap;
  final bool canExpandRadius;
  final VoidCallback onEmptyAction;
  final VoidCallback onNotifyUncoveredTap;
  final PromotionSort sort;
  final ValueChanged<PromotionSort> onSortChanged;

  @override
  Widget build(BuildContext context) => DraggableScrollableSheet(
        initialChildSize: 0.13,
        minChildSize: 0.12,
        maxChildSize: 0.84,
        snap: true,
        snapSizes: const [0.13, 0.50, 0.84],
        builder: (context, scrollController) => LiquidGlassSurface(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(DesignTokens.radius28),
          ),
          blurSigma: 24,
          strong: true,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).brightness == Brightness.light
                  ? Theme.of(context).colorScheme.outlineVariant
                  : Colors.white.withValues(alpha: 0.20),
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 10),
                      Center(
                        child: Container(
                          width: 42,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 11, 12, 6),
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    strings.worthALook,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    widened && radiusUsedMeters > radiusMeters
                                        ? 'Nothing within ${_radiusLabel(radiusMeters, distanceUnit)}. '
                                            'Showing results within ${_radiusLabel(radiusUsedMeters, distanceUnit)}.'
                                        : '${_radiusLabel(radiusMeters, distanceUnit)} around your map',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface
                                              .withValues(alpha: 0.68),
                                        ),
                                  ),
                                ],
                              ),
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.accentSurface(context),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (loading)
                                          SizedBox.square(
                                            dimension: 17,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                          )
                                        else
                                          Icon(
                                            Icons.local_offer_outlined,
                                            size: 17,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                        const SizedBox(width: 6),
                                        Text(
                                          strings.dealsCount(promotions.length),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge
                                              ?.copyWith(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .primary,
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _SortControl(
                                    value: sort,
                                    onChanged: onSortChanged,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (promotions.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                          child: AutoActualisationBadge(
                            activeCount: promotions.length,
                            report: actualisationReport,
                            onTap: onAutoActualiseTap,
                          ),
                        ),
                      if (fromCache && promotions.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppTheme.accentSurface(context),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.cloud_off_outlined,
                                    size: 15,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      strings.showingSavedResults,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (loading && promotions.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                    sliver: SliverList.builder(
                      itemCount: 2,
                      itemBuilder: (_, __) => const PromotionLoadingCard(),
                    ),
                  )
                else if (!coverage)
                  SliverToBoxAdapter(
                    child: PromotionsEmptyState(
                      title: 'Not covered yet',
                      message:
                          'No supported chain has stores within 50 km of this location yet.',
                      action: FilledButton.icon(
                        onPressed: onNotifyUncoveredTap,
                        icon: const Icon(Icons.notifications_outlined),
                        label: const Text('Notify me'),
                      ),
                    ),
                  )
                else if (promotions.isEmpty &&
                    regularItemMatches.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                    sliver: SliverList.list(
                      children: [
                        _RegularItemSearchBanner(
                          query: query.trim(),
                          shopCount: regularItemMatches.length,
                        ),
                        const SizedBox(height: 8),
                        for (final match in regularItemMatches)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _RegularItemShopCard(
                              match: match,
                              distanceUnit: distanceUnit,
                              onShowOnMap: () => onShowRegularOnMap(match),
                              onNavigate: () => onNavigateRegular(match),
                            ),
                          ),
                      ],
                    ),
                  )
                else if (promotions.isEmpty)
                  SliverToBoxAdapter(
                    child: PromotionsEmptyState(
                      title: hasActiveFilters
                          ? 'No promotions here'
                          : 'No active sales here',
                      message: hasActiveFilters
                          ? 'Try a larger radius or clear filters to see more deals.'
                          : 'No active sales within ${_radiusLabel(radiusMeters, distanceUnit)}. Move the map to a nearby town or expand your search radius.',
                      action: TextButton.icon(
                        onPressed: onEmptyAction,
                        icon: Icon(canExpandRadius ? Icons.radar : Icons.clear),
                        label: Text(
                          canExpandRadius
                              ? 'Expand search radius'
                              : 'Clear filters',
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                    sliver: SliverList.builder(
                      addAutomaticKeepAlives: false,
                      itemCount: promotions.length,
                      itemBuilder: (context, index) {
                        final promotion = promotions[index];
                        final d = distanceOf(promotion);
                        return Padding(
                          key: ValueKey('nearby-${promotion.id}-${promotion.storeId ?? ''}'),
                          padding: const EdgeInsets.only(bottom: 10),
                          child: PromotionCard(
                            promotion: promotion,
                            distanceMeters: d.isFinite ? d : null,
                            onTap: () => onPromotionTap(promotion),
                            onShareTap: () => onShareTap(promotion),
                            trailing: IconButton(
                              tooltip: savedIds.contains(promotion.id)
                                  ? 'Remove ${promotion.title} from saved'
                                  : 'Save ${promotion.title}',
                              onPressed: () => onSaveTap(promotion),
                              icon: Icon(
                                savedIds.contains(promotion.id)
                                    ? Icons.bookmark
                                    : Icons.bookmark_add_outlined,
                                color: savedIds.contains(promotion.id)
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _SearchPanel extends ConsumerStatefulWidget {
  const _SearchPanel({
    required this.query,
    required this.promotions,
    required this.regularItemMatches,
    required this.loading,
    required this.categories,
    required this.radiusMeters,
    required this.maxSearchRadiusKm,
    required this.radiusUsedMeters,
    required this.widened,
    required this.coverage,
    required this.bestPrice,
    required this.distanceUnit,
    required this.distanceOf,
    required this.strings,
    required this.savedIds,
    required this.center,
    required this.userLocation,
    required this.selectedPromotionId,
    required this.onQueryChanged,
    required this.onSearchSubmitted,
    required this.onCategoryTap,
    required this.onRadiusChanged,
    required this.onPromotionTap,
    required this.onShowRegularOnMap,
    required this.onNavigateRegular,
    required this.onSaveTap,
    required this.onShareTap,
    required this.canExpandRadius,
    required this.onEmptyAction,
    required this.onNotifyUncoveredTap,
    required this.onShowOnMap,
    required this.sort,
    required this.onSortChanged,
  });

  final String query;
  final List<Promotion> promotions;
  final List<ItemStoreMatch> regularItemMatches;
  final bool loading;
  final Set<PromotionCategory> categories;
  final int radiusMeters;
  final int maxSearchRadiusKm;
  final int radiusUsedMeters;
  final bool widened;
  final bool coverage;
  final BestPriceResult? bestPrice;
  final String distanceUnit;
  final double Function(Promotion) distanceOf;
  final AppStrings strings;
  final Set<String> savedIds;
  final MapCoordinate center;
  final MapCoordinate? userLocation;
  final String? selectedPromotionId;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onSearchSubmitted;
  final ValueChanged<PromotionCategory> onCategoryTap;
  final ValueChanged<int> onRadiusChanged;
  final ValueChanged<Promotion> onPromotionTap;
  final ValueChanged<ItemStoreMatch> onShowRegularOnMap;
  final ValueChanged<ItemStoreMatch> onNavigateRegular;
  final ValueChanged<Promotion> onSaveTap;
  final ValueChanged<Promotion> onShareTap;
  final bool canExpandRadius;
  final VoidCallback onEmptyAction;
  final VoidCallback onNotifyUncoveredTap;
  final VoidCallback onShowOnMap;
  final PromotionSort sort;
  final ValueChanged<PromotionSort> onSortChanged;

  @override
  ConsumerState<_SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends ConsumerState<_SearchPanel> {
  static const _suggestions = ['Cafea', 'Unt', 'Lapte', 'Ouă', 'Pui'];
  static const _recentKey = 'recent_searches';

  late final TextEditingController _controller =
      TextEditingController(text: widget.query);
  bool _showMap = false;
  List<String> _recentSearches = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecent());
  }

  @override
  void didUpdateWidget(covariant _SearchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final raw = await ref.read(appDatabaseProvider).readPreference(_recentKey);
      if (!mounted || raw == null || raw.trim().isEmpty) return;
      final items = raw
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .take(6)
          .toList(growable: false);
      setState(() => _recentSearches = items);
    } on Exception {
      // Non-fatal if cache is unavailable in tests.
    }
  }

  Future<void> _recordRecent(String rawQuery) async {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return;
    final updated = [
      trimmed,
      ..._recentSearches.where(
        (item) => item.toLowerCase() != trimmed.toLowerCase(),
      ),
    ].take(6).toList(growable: false);
    setState(() => _recentSearches = updated);
    try {
      await ref
          .read(appDatabaseProvider)
          .writePreference(_recentKey, updated.join('\n'));
    } on Exception {
      // Non-fatal if DB write fails.
    }
  }

  void _applyTerm(String term) {
    _controller.text = term;
    widget.onQueryChanged(term);
    widget.onSearchSubmitted(term);
    unawaited(_recordRecent(term));
  }

  @override
  Widget build(BuildContext context) {
    final bestPrice = widget.bestPrice;
    final trimmedQuery = widget.query.trim();
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 80;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.strings.searchTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  widget.promotions.isEmpty &&
                          widget.regularItemMatches.isNotEmpty
                      ? '${widget.regularItemMatches.length} shops'
                      : '${widget.promotions.length}',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(width: 6),
                _SortControl(
                  value: widget.sort,
                  onChanged: widget.onSortChanged,
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              autofocus: false,
              textInputAction: TextInputAction.search,
              onChanged: widget.onQueryChanged,
              onSubmitted: (value) {
                unawaited(_recordRecent(value));
                widget.onSearchSubmitted(value);
              },
              decoration: InputDecoration(
                hintText: 'Search deals or any item (e.g. unt, paracetamol, cablu)',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: widget.query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _controller.clear();
                          widget.onQueryChanged('');
                        },
                        icon: const Icon(Icons.close),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            if (trimmedQuery.isEmpty && !keyboardOpen) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final recent in _recentSearches)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          avatar: const Icon(Icons.history, size: 16),
                          label: Text(recent),
                          onPressed: () => _applyTerm(recent),
                        ),
                      ),
                    for (final suggestion in _suggestions)
                      if (!_recentSearches.any(
                        (r) => r.toLowerCase() == suggestion.toLowerCase(),
                      ))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            label: Text(suggestion),
                            onPressed: () => _applyTerm(suggestion),
                          ),
                        ),
                  ],
                ),
              ),
            ],
            if (!keyboardOpen) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: PromotionCategory.values
                      .map(
                        (category) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _CategoryChip(
                            category: category,
                            selected: widget.categories.contains(category),
                            onTap: () => widget.onCategoryTap(category),
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.radar, size: 20),
                  const SizedBox(width: 6),
                  Text(
                    _radiusLabel(widget.radiusMeters, widget.distanceUnit),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  Expanded(
                    child: _RangeMeterSlider(
                      radiusMeters: widget.radiusMeters,
                      maxSearchRadiusKm: widget.maxSearchRadiusKm,
                      distanceUnit: widget.distanceUnit,
                      onChanged: widget.onRadiusChanged,
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('List')),
                      ButtonSegment(value: true, label: Text('Map')),
                    ],
                    selected: {_showMap},
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onSelectionChanged: (selection) =>
                        setState(() => _showMap = selection.first),
                  ),
                  IconButton(
                    tooltip: 'Open full map',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onShowOnMap,
                    icon: const Icon(Icons.open_in_full, size: 18),
                  ),
                ],
              ),
            ] else
              const SizedBox(height: 8),
            if (widget.widened && widget.radiusUsedMeters > widget.radiusMeters)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Nothing within ${_radiusLabel(widget.radiusMeters, widget.distanceUnit)}. '
                  'Showing results within ${_radiusLabel(widget.radiusUsedMeters, widget.distanceUnit)}.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (bestPrice != null && trimmedQuery.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.accentSurface(context),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.workspace_premium_outlined,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Best nearby price: ${bestPrice.currency} ${bestPrice.promoPrice.toStringAsFixed(2)} '
                            'at ${bestPrice.storeName} (${_radiusLabel(bestPrice.distanceMeters.round(), widget.distanceUnit)})',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: widget.loading &&
                      widget.promotions.isEmpty &&
                      widget.regularItemMatches.isEmpty
                  ? const PromotionLoadingList()
                  : !widget.coverage && widget.regularItemMatches.isEmpty
                      ? PromotionsEmptyState(
                          title: 'Not covered yet',
                          message:
                              'No supported chain has stores within 50 km of this location yet.',
                          action: FilledButton.icon(
                            onPressed: widget.onNotifyUncoveredTap,
                            icon: const Icon(Icons.notifications_outlined),
                            label: const Text('Notify me'),
                          ),
                        )
                      : widget.promotions.isEmpty &&
                              widget.regularItemMatches.isEmpty
                          ? PromotionsEmptyState(
                              title: 'No promotions here',
                              message:
                                  'Try a larger radius or remove a filter to see more deals.',
                              action: TextButton.icon(
                                onPressed: widget.onEmptyAction,
                                icon: Icon(
                                  widget.canExpandRadius
                                      ? Icons.radar
                                      : Icons.clear,
                                ),
                                label: Text(
                                  widget.canExpandRadius
                                      ? 'Expand search radius'
                                      : 'Clear filters',
                                ),
                              ),
                            )
                          : _showMap
                              ? Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: ref.watch(mapAdapterProvider).build(
                                          initialCenter: widget.center,
                                          promotions:
                                              widget.promotions.isNotEmpty
                                                  ? widget.promotions
                                                  : widget.regularItemMatches
                                                      .map((m) =>
                                                          m.toMapPromotion())
                                                      .toList(growable: false),
                                          selectedPromotionId:
                                              widget.selectedPromotionId,
                                          userLocation: widget.userLocation,
                                          rangeCenter: widget.center,
                                          radiusMeters: widget.radiusMeters,
                                          onViewportChanged: (_) {},
                                          onPromotionTap: widget.onPromotionTap,
                                        ),
                                  ),
                                )
                              : widget.promotions.isEmpty
                                  ? ListView.builder(
                                      addAutomaticKeepAlives: false,
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior
                                              .onDrag,
                                      padding: const EdgeInsets.only(bottom: 24),
                                      itemCount:
                                          widget.regularItemMatches.length + 1,
                                      itemBuilder: (context, index) {
                                        if (index == 0) {
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 8),
                                            child: _RegularItemSearchBanner(
                                              query: trimmedQuery,
                                              shopCount: widget
                                                  .regularItemMatches.length,
                                            ),
                                          );
                                        }
                                        final match =
                                            widget.regularItemMatches[index - 1];
                                        return RepaintBoundary(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 10),
                                            child: _RegularItemShopCard(
                                              match: match,
                                              distanceUnit: widget.distanceUnit,
                                              onShowOnMap: () =>
                                                  widget.onShowRegularOnMap(
                                                      match),
                                              onNavigate: () =>
                                                  widget.onNavigateRegular(
                                                      match),
                                            ),
                                          ),
                                        );
                                      },
                                    )
                                  : Builder(
                                      builder: (context) {
                                        final extraMatches =
                                            trimmedQuery.length >= 2 &&
                                                    widget.regularItemMatches
                                                        .isNotEmpty
                                                ? widget.regularItemMatches
                                                    .take(3)
                                                    .toList(growable: false)
                                                : const <ItemStoreMatch>[];
                                        final promoCount =
                                            widget.promotions.length;
                                        final totalCount = promoCount +
                                            (extraMatches.isEmpty
                                                ? 0
                                                : 1 + extraMatches.length);
                                        return ListView.builder(
                                          addAutomaticKeepAlives: false,
                                          keyboardDismissBehavior:
                                              ScrollViewKeyboardDismissBehavior
                                                  .onDrag,
                                          padding:
                                              const EdgeInsets.only(bottom: 24),
                                          itemCount: totalCount,
                                          itemBuilder: (context, index) {
                                            if (index < promoCount) {
                                              final promotion =
                                                  widget.promotions[index];
                                              final dist =
                                                  widget.distanceOf(promotion);
                                              return PromotionCard(
                                                key: ValueKey(
                                                  'search-${promotion.id}-${promotion.storeId ?? ''}',
                                                ),
                                                promotion: promotion,
                                                distanceMeters:
                                                    dist.isFinite ? dist : null,
                                                onTap: () => widget
                                                    .onPromotionTap(promotion),
                                                onShareTap: () => widget
                                                    .onShareTap(promotion),
                                                trailing: IconButton(
                                                  tooltip: widget.savedIds
                                                          .contains(promotion.id)
                                                      ? 'Remove ${promotion.title} from saved'
                                                      : 'Save ${promotion.title}',
                                                  onPressed: () => widget
                                                      .onSaveTap(promotion),
                                                  icon: Icon(
                                                    widget.savedIds
                                                            .contains(promotion.id)
                                                        ? Icons.bookmark
                                                        : Icons
                                                            .bookmark_add_outlined,
                                                    color: widget.savedIds
                                                            .contains(promotion.id)
                                                        ? Theme.of(context)
                                                            .colorScheme
                                                            .primary
                                                        : null,
                                                  ),
                                                ),
                                              );
                                            }
                                            if (index == promoCount) {
                                              return Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                        0, 12, 0, 8),
                                                child: Text(
                                                  'Also in regular stock nearby (not on sale)',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelLarge
                                                      ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                ),
                                              );
                                            }
                                            final match = extraMatches[
                                                index - promoCount - 1];
                                            return RepaintBoundary(
                                              child: Padding(
                                                padding: const EdgeInsets.only(
                                                    bottom: 10),
                                                child: _RegularItemShopCard(
                                                  match: match,
                                                  distanceUnit:
                                                      widget.distanceUnit,
                                                  onShowOnMap: () =>
                                                      widget.onShowRegularOnMap(
                                                          match),
                                                  onNavigate: () =>
                                                      widget.onNavigateRegular(
                                                          match),
                                                ),
                                              ),
                                            );
                                          },
                                        );
                                      },
                                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedPanel extends ConsumerWidget {
  const _SavedPanel({
    required this.onPromotionTap,
    required this.onShareTap,
    required this.distanceOf,
    required this.strings,
  });

  final ValueChanged<Promotion> onPromotionTap;
  final ValueChanged<Promotion> onShareTap;
  final double Function(Promotion) distanceOf;
  final AppStrings strings;

  Future<void> _removeWithUndo(
    BuildContext context,
    WidgetRef ref,
    Promotion promotion,
  ) async {
    final repo = ref.read(savedPromotionsRepositoryProvider);
    await repo.remove(promotion.id);
    ref.invalidate(savedPromotionsProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed ${promotion.title}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(
                repo.save(promotion).then((_) {
                  ref.invalidate(savedPromotionsProvider);
                }),
              );
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(appUserProvider).valueOrNull;
    final saved = ref.watch(savedPromotionsProvider);
    final watchlist = ref.watch(savedWatchlistProvider);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      elevation: 8,
      child: DefaultTabController(
        length: 2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
              child: Text(
                strings.navSaved,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const TabBar(
              tabs: [
                Tab(text: 'Saved'),
                Tab(text: 'Watching'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  saved.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(16),
                      child: PromotionLoadingList(),
                    ),
                    error: (_, __) => ListView(
                      padding: const EdgeInsets.all(16),
                      children: const [
                        PromotionsEmptyState(
                          title: 'Saved offers unavailable',
                          message:
                              'Your saved promotions could not be loaded.',
                        ),
                      ],
                    ),
                    data: (promotions) => promotions.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              PromotionsEmptyState(
                                title: 'Nothing saved yet',
                                message:
                                    'Tap the bookmark on an offer to keep it here for later.',
                                action: (user == null || user.isAnonymous)
                                    ? TextButton(
                                        onPressed: () =>
                                            context.push('/account'),
                                        child: const Text(
                                          'Sign in to sync across devices',
                                        ),
                                      )
                                    : null,
                              ),
                            ],
                          )
                        : ListView.builder(
                            addAutomaticKeepAlives: false,
                            padding: const EdgeInsets.fromLTRB(
                              16,
                              12,
                              16,
                              24,
                            ),
                            itemCount: promotions.length,
                            itemBuilder: (context, index) {
                              final promotion = promotions[index];
                              final d = distanceOf(promotion);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Dismissible(
                                  key: ValueKey('saved-swipe-${promotion.id}'),
                                  direction: DismissDirection.endToStart,
                                  background: Container(
                                    alignment: Alignment.centerRight,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 20,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .errorContainer,
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Icon(
                                      Icons.delete_outline,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onErrorContainer,
                                    ),
                                  ),
                                  onDismissed: (_) => unawaited(
                                    _removeWithUndo(context, ref, promotion),
                                  ),
                                  child: PromotionCard(
                                    promotion: promotion,
                                    distanceMeters: d.isFinite ? d : null,
                                    onTap: () => onPromotionTap(promotion),
                                    onShareTap: () => onShareTap(promotion),
                                    trailing: IconButton(
                                      tooltip:
                                          'Remove ${promotion.title} from saved',
                                      onPressed: () => unawaited(
                                        _removeWithUndo(
                                          context,
                                          ref,
                                          promotion,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.bookmark_remove_outlined,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    children: [
                      Card(
                        child: ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.notifications_active_outlined),
                          ),
                          title: const Text('Your watchlist'),
                          subtitle: watchlist.when(
                            loading: () => const Text('Loading watchlist…'),
                            error: (_, __) =>
                                const Text('Watchlist unavailable'),
                            data: (value) => Text(
                              value == null
                                  ? 'Get alerts for products you care about'
                                  : '${value.watchwords.join(', ')} · ${value.radiusKm.toStringAsFixed(0)} km radius',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => unawaited(
                            _showOverlaySheet(context, const WatchlistScreen()),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        color: AppTheme.accentSurface(context),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.schedule_send_outlined,
                                size: 20,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'Quiet alerts: we send at most 1 alert per day when a watched item drops in price inside your chosen radius.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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

class _PromotionFilterSheet extends StatefulWidget {
  const _PromotionFilterSheet({
    required this.chains,
    required this.categories,
    required this.chainId,
    required this.endingWithin48Hours,
    required this.minimumDiscount,
    required this.radiusMeters,
    required this.maxSearchRadiusKm,
    required this.distanceUnit,
    required this.center,
    required this.previewCandidates,
    required this.strings,
  });

  final List<Map<String, dynamic>> chains;
  final Set<PromotionCategory> categories;
  final String? chainId;
  final bool endingWithin48Hours;
  final double minimumDiscount;
  final int radiusMeters;
  final int maxSearchRadiusKm;
  final String distanceUnit;
  final MapCoordinate center;
  final List<Promotion> previewCandidates;
  final AppStrings strings;

  @override
  State<_PromotionFilterSheet> createState() => _PromotionFilterSheetState();
}

class _PromotionFilterSheetState extends State<_PromotionFilterSheet> {
  late final Set<PromotionCategory> _categories = {...widget.categories};
  late String? _chainId = widget.chainId;
  late bool _endingWithin48Hours = widget.endingWithin48Hours;
  late double _minimumDiscount = widget.minimumDiscount;
  late int _radiusMeters = widget.radiusMeters;

  double _distanceMeters(double lat, double lng) {
    const earthRadius = 6371000.0;
    final lat1 = widget.center.latitude * math.pi / 180;
    final lat2 = lat * math.pi / 180;
    final deltaLat = (lat - widget.center.latitude) * math.pi / 180;
    final deltaLng = (lng - widget.center.longitude) * math.pi / 180;
    final haversine = math.pow(math.sin(deltaLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(deltaLng / 2), 2);
    return earthRadius * 2 * math.asin(math.sqrt(haversine));
  }

  int _matchingCount() {
    final now = DateTime.now();
    final selectedCats = _categories.map((c) => c.value).toSet();
    final selectedChainName = _chainId == null
        ? null
        : widget.chains
            .where((c) => c['id'] == _chainId)
            .map((c) => (c['name'] as String?)?.toLowerCase())
            .firstOrNull;

    var count = 0;
    for (final promotion in widget.previewCandidates) {
      if (selectedCats.isNotEmpty &&
          (promotion.category == null ||
              !selectedCats.contains(promotion.category))) {
        continue;
      }
      if (_chainId != null) {
        final matchesId = promotion.chainId == _chainId;
        final matchesName = selectedChainName != null &&
            promotion.chainName != null &&
            promotion.chainName!.toLowerCase() == selectedChainName;
        if (!matchesId && !matchesName) continue;
      }
      if (_endingWithin48Hours) {
        final validTo = promotion.validTo;
        if (validTo == null ||
            validTo.isBefore(now) ||
            validTo.difference(now).inHours > 48) {
          continue;
        }
      }
      if (_minimumDiscount > 0 &&
          (promotion.discountPercent ?? 0) < _minimumDiscount) {
        continue;
      }
      final lat = promotion.latitude;
      final lng = promotion.longitude;
      if (lat != null &&
          lng != null &&
          _distanceMeters(lat, lng) > _radiusMeters + 50) {
        continue;
      }
      count++;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final liveCount = _matchingCount();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        Text(
          widget.strings.filtersTitle,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        Text('Category', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: PromotionCategory.values
              .map(
                (category) => _CategoryChip(
                  category: category,
                  selected: _categories.contains(category),
                  onTap: () => setState(() {
                    if (!_categories.add(category)) {
                      _categories.remove(category);
                    }
                  }),
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _chainId ?? '',
          decoration: const InputDecoration(
            labelText: 'Chain',
            border: OutlineInputBorder(),
          ),
          items: [
            const DropdownMenuItem(value: '', child: Text('Any chain')),
            ...widget.chains.map(
              (chain) => DropdownMenuItem(
                value: chain['id']! as String,
                child: Text(chain['name']! as String),
              ),
            ),
          ],
          onChanged: (value) => setState(
            () => _chainId = value == null || value.isEmpty ? null : value,
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Ending within 48 hours'),
          value: _endingWithin48Hours,
          onChanged: (value) => setState(() => _endingWithin48Hours = value),
        ),
        const SizedBox(height: 4),
        Text(
          '${widget.strings.searchRange}: ${_radiusLabel(_radiusMeters, widget.distanceUnit)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        _RangeMeterSlider(
          radiusMeters: _radiusMeters,
          maxSearchRadiusKm: widget.maxSearchRadiusKm,
          distanceUnit: widget.distanceUnit,
          onChanged: (meters) => setState(() => _radiusMeters = meters),
        ),
        const SizedBox(height: 4),
        Text(
          'Minimum discount: ${_minimumDiscount.round()}%',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Slider(
          value: _minimumDiscount,
          min: 0,
          max: 80,
          divisions: 16,
          label: '${_minimumDiscount.round()}%',
          onChanged: (value) => setState(() => _minimumDiscount = value),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: () => Navigator.pop(context, {
              'categories': _categories,
              'chain_id': _chainId,
              'ending_within_48h': _endingWithin48Hours,
              'min_discount_pct': _minimumDiscount,
              'radius_meters': _radiusMeters,
            }),
            child: Text(widget.strings.showDealsButton(liveCount)),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, {
            'categories': <PromotionCategory>{},
            'chain_id': null,
            'ending_within_48h': false,
            'min_discount_pct': 0.0,
            'radius_meters': 3000,
          }),
          child: const Text('Clear all filters'),
        ),
      ],
    );
  }
}

class _MapPinPreviewCard extends StatelessWidget {
  const _MapPinPreviewCard({
    required this.promotions,
    required this.currentIndex,
    required this.distanceMeters,
    required this.isSaved,
    required this.onIndexChanged,
    required this.onClose,
    required this.onOpenDetails,
    required this.onNavigate,
    required this.onSave,
    super.key,
  });

  final List<Promotion> promotions;
  final int currentIndex;
  final double distanceMeters;
  final bool isSaved;
  final ValueChanged<int> onIndexChanged;
  final VoidCallback onClose;
  final ValueChanged<Promotion> onOpenDetails;
  final ValueChanged<Promotion> onNavigate;
  final ValueChanged<Promotion> onSave;

  static String _formatDistance(double meters) {
    if (!meters.isFinite) return '';
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final promotion = promotions[currentIndex];
    final theme = Theme.of(context);
    final category = PromotionCategory.forPromotion(promotion);
    final unitInfo = parseUnitPrice(promotion);
    final safeImageUri = SafeUrl.parseExternalHttpsUri(promotion.imageUrl);
    final safeSourceUri = SafeUrl.parseExternalHttpsUri(promotion.sourceUrl);
    final sourceHost = safeSourceUri?.host.replaceFirst('www.', '');
    final distanceText = _formatDistance(distanceMeters);
    final storeLabel = promotion.storeName ?? promotion.chainName ?? 'Store';

    Widget imageFallback() => DecoratedBox(
          decoration: BoxDecoration(
            color: AppTheme.accentSurface(context),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Icon(
              category.icon,
              size: 36,
              color: category.colorFor(theme.brightness),
            ),
          ),
        );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 310),
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(22),
        blurSigma: 22,
        strong: true,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accentSurface(context),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        sourceHost == null
                            ? category.label
                            : '$sourceHost · ${promotion.sourceType ?? 'flyer'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (promotions.length > 1) ...[
                    IconButton(
                      tooltip: 'Previous offer at store',
                      visualDensity: VisualDensity.compact,
                      onPressed: currentIndex > 0
                          ? () => onIndexChanged(currentIndex - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left, size: 20),
                    ),
                    Text(
                      '${currentIndex + 1}/${promotions.length}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next offer at store',
                      visualDensity: VisualDensity.compact,
                      onPressed: currentIndex < promotions.length - 1
                          ? () => onIndexChanged(currentIndex + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right, size: 20),
                    ),
                  ],
                  IconButton(
                    tooltip: 'Close preview',
                    visualDensity: VisualDensity.compact,
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 82,
                    height: 82,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    padding: const EdgeInsets.all(4),
                    child: safeImageUri == null
                        ? imageFallback()
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              PromotionCard.cdnThumbnailUrl(
                                safeImageUri.toString(),
                                width: 180,
                                height: 180,
                              ),
                              key: ValueKey(
                                'preview-img-${promotion.id}-$safeImageUri',
                              ),
                              cacheWidth: 180,
                              filterQuality: FilterQuality.low,
                              fit: BoxFit.contain,
                              loadingBuilder: (context, child, progress) =>
                                  progress == null ? child : imageFallback(),
                              errorBuilder: (context, error, stackTrace) =>
                                  imageFallback(),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          promotion.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          distanceText.isEmpty
                              ? storeLabel
                              : '$storeLabel · $distanceText',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: DesignTokens.mutedInk(theme.brightness),
                          ),
                        ),
                        if (promotion.sourceType == 'regular_stock' &&
                            (promotion.storeAddress?.isNotEmpty ?? false)) ...[
                          const SizedBox(height: 2),
                          Text(
                            promotion.storeAddress!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: DesignTokens.mutedInk(theme.brightness),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (promotion.sourceType == 'regular_stock')
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'Not on sale · Regular stock',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color:
                                        theme.colorScheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            if (promotion.discount != null ||
                                promotion.discountPercent != null)
                              PromoDiscountBadge(
                                label: promotion.discount ??
                                    '-${promotion.discountPercent!.round()}%',
                                compact: true,
                              ),
                            if (promotion.promoPrice != null)
                              Text(
                                '${promotion.currency ?? 'RON'} '
                                '${promotion.promoPrice!.toStringAsFixed(2)}'
                                '${unitInfo == null ? '' : ' · ${unitInfo.formatted}'}',
                                style: DesignTokens.priceStyle(
                                  theme.colorScheme.onSurface,
                                  fontSize: 16,
                                ),
                              ),
                            if (promotion.regularPrice != null &&
                                promotion.promoPrice != null &&
                                promotion.regularPrice! > promotion.promoPrice!)
                              Text(
                                '${promotion.currency ?? 'RON'} '
                                '${promotion.regularPrice!.toStringAsFixed(2)}',
                                style: DesignTokens.captionStyle(
                                  DesignTokens.mutedInk(theme.brightness),
                                ).copyWith(
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: promotion.latitude != null &&
                            promotion.longitude != null
                        ? () => onNavigate(promotion)
                        : null,
                    icon: const Icon(Icons.directions_outlined, size: 18),
                    label: const Text('Navigate'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => onOpenDetails(promotion),
                      icon: const Icon(Icons.open_in_full_rounded, size: 18),
                      label: const Text('Full details'),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: isSaved
                        ? 'Remove ${promotion.title} from saved'
                        : 'Save ${promotion.title}',
                    onPressed: () => onSave(promotion),
                    icon: Icon(
                      isSaved ? Icons.bookmark : Icons.bookmark_add_outlined,
                      color: isSaved ? theme.colorScheme.primary : null,
                    ),
                  ),
                ],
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

class _RegularItemSearchBanner extends StatelessWidget {
  const _RegularItemSearchBanner({
    required this.query,
    required this.shopCount,
  });

  final String query;
  final int shopCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.accentSurface(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.2),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.store_mall_directory_outlined,
              size: 20,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'No active sale for "$query" right now. '
                'Showing $shopCount nearest ${shopCount == 1 ? 'shop' : 'shops'} where you can find it.',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RegularItemShopCard extends StatelessWidget {
  const _RegularItemShopCard({
    required this.match,
    required this.distanceUnit,
    required this.onShowOnMap,
    required this.onNavigate,
  });

  final ItemStoreMatch match;
  final String distanceUnit;
  final VoidCallback onShowOnMap;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categoryColor = match.category.colorFor(theme.brightness);
    final distanceLabel =
        _radiusLabel(match.distanceMeters.round(), distanceUnit);
    return Card(
      key: ValueKey('regular-shop-${match.store.id}'),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.accentSurface(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(match.category.icon, color: categoryColor),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (match.isNearest)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Nearest shop',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Not on sale · Regular stock',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        match.itemName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${match.store.name} · $distanceLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (match.store.address.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              size: 14,
                              color: DesignTokens.mutedInk(theme.brightness),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                '${match.store.address} · ${match.store.shopTypeLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color:
                                      DesignTokens.mutedInk(theme.brightness),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onShowOnMap,
                    icon: const Icon(Icons.location_on_outlined, size: 18),
                    label: const Text('Show on map'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onNavigate,
                  icon: const Icon(Icons.directions_outlined, size: 18),
                  label: const Text('Navigate'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
