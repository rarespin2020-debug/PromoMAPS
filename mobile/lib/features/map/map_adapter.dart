import 'dart:async';
import 'dart:math' as math show cos, ln2, log, max, pi;
import 'dart:math' show Point;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config.dart';
import '../../data/models/promotion.dart';
import '../promotions/promotion_category.dart';

class MapCoordinate {
  const MapCoordinate(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MapCoordinate &&
          (latitude - other.latitude).abs() < 1e-6 &&
          (longitude - other.longitude).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(
        (latitude * 1e5).round(),
        (longitude * 1e5).round(),
      );
}

class MapViewport {
  const MapViewport({
    required this.minLongitude,
    required this.minLatitude,
    required this.maxLongitude,
    required this.maxLatitude,
  });

  final double minLongitude;
  final double minLatitude;
  final double maxLongitude;
  final double maxLatitude;

  MapCoordinate get center => MapCoordinate(
        (minLatitude + maxLatitude) / 2,
        (minLongitude + maxLongitude) / 2,
      );
}

abstract interface class PromotionMapAdapter {
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters});

  Widget build({
    required MapCoordinate initialCenter,
    required List<Promotion> promotions,
    required String? selectedPromotionId,
    required MapCoordinate? userLocation,
    MapCoordinate? rangeCenter,
    int? radiusMeters,
    required ValueChanged<MapViewport> onViewportChanged,
    required ValueChanged<Promotion> onPromotionTap,
  });
}

class MapLibrePromotionMapAdapter implements PromotionMapAdapter {
  final _mapKey = GlobalKey<_MapLibreSurfaceState>();
  MapCoordinate? _pendingCenter;
  int? _pendingRadiusMeters;

  @override
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {
    final map = _mapKey.currentState;
    if (map == null) {
      _pendingCenter = coordinate;
      _pendingRadiusMeters = radiusMeters;
      return;
    }
    await map.moveTo(coordinate, radiusMeters: radiusMeters);
  }

  void _onMapReady() {
    final center = _pendingCenter;
    if (center == null) return;
    final radius = _pendingRadiusMeters;
    _pendingCenter = null;
    _pendingRadiusMeters = null;
    _mapKey.currentState?.moveTo(center, radiusMeters: radius);
  }

  @override
  Widget build({
    required MapCoordinate initialCenter,
    required List<Promotion> promotions,
    required String? selectedPromotionId,
    required MapCoordinate? userLocation,
    MapCoordinate? rangeCenter,
    int? radiusMeters,
    required ValueChanged<MapViewport> onViewportChanged,
    required ValueChanged<Promotion> onPromotionTap,
  }) =>
      _MapLibreSurface(
        key: _mapKey,
        initialCenter: initialCenter,
        promotions: promotions,
        selectedPromotionId: selectedPromotionId,
        userLocation: userLocation,
        rangeCenter: rangeCenter,
        radiusMeters: radiusMeters,
        onViewportChanged: onViewportChanged,
        onPromotionTap: onPromotionTap,
        onMapReady: _onMapReady,
      );
}

final class _MapLibreSurface extends StatefulWidget {
  const _MapLibreSurface({
    super.key,
    required this.initialCenter,
    required this.promotions,
    required this.selectedPromotionId,
    required this.userLocation,
    this.rangeCenter,
    this.radiusMeters,
    required this.onViewportChanged,
    required this.onPromotionTap,
    required this.onMapReady,
  });

  final MapCoordinate initialCenter;
  final List<Promotion> promotions;
  final String? selectedPromotionId;
  final MapCoordinate? userLocation;
  final MapCoordinate? rangeCenter;
  final int? radiusMeters;
  final ValueChanged<MapViewport> onViewportChanged;
  final ValueChanged<Promotion> onPromotionTap;
  final VoidCallback onMapReady;

  @override
  State<_MapLibreSurface> createState() => _MapLibreSurfaceState();
}

class _MapLibreSurfaceState extends State<_MapLibreSurface> {
  MapLibreMapController? _controller;
  bool _styleReady = false;
  bool _styleFailed = false;
  MapCoordinate? _pendingCenter;
  int? _pendingRadiusMeters;
  Timer? _styleTimeout;
  double _zoom = 12.4;
  bool _refreshInProgress = false;
  bool _refreshPending = false;

  static double zoomForRadius(double latitude, int radiusMeters) {
    final cosLat = math.max(0.1, math.cos(latitude * math.pi / 180.0));
    final metersPerPixel = (radiusMeters.clamp(500, 100000) * 2.35) / 360.0;
    final zoom = math.log((156543.03392 * cosLat) / metersPerPixel) / math.ln2;
    return zoom.clamp(7.5, 16.0);
  }

  Future<void> _onMapCreated(MapLibreMapController controller) async {
    if (identical(_controller, controller)) return;
    _controller?.onCircleTapped.remove(_onCircleTapped);
    _controller?.onSymbolTapped.remove(_onSymbolTapped);
    _controller = controller;
    controller.onCircleTapped.add(_onCircleTapped);
    controller.onSymbolTapped.add(_onSymbolTapped);
    final pendingCenter = _pendingCenter;
    if (pendingCenter != null) {
      final pendingRadius = _pendingRadiusMeters;
      _pendingCenter = null;
      _pendingRadiusMeters = null;
      unawaited(moveTo(pendingCenter, radiusMeters: pendingRadius));
    }
    widget.onMapReady();
    _styleTimeout?.cancel();
    _styleTimeout = Timer(const Duration(seconds: 15), () {
      if (mounted && !_styleReady) setState(() => _styleFailed = true);
    });
  }

  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {
    final controller = _controller;
    if (controller == null) {
      _pendingCenter = coordinate;
      _pendingRadiusMeters = radiusMeters;
      return;
    }
    final currentZoom = controller.cameraPosition?.zoom;
    final targetZoom = radiusMeters != null
        ? zoomForRadius(coordinate.latitude, radiusMeters)
        : (currentZoom != null && currentZoom >= 12.0 ? currentZoom : 13.4);
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(coordinate.latitude, coordinate.longitude),
        targetZoom,
      ),
    );
  }

  void _dispatchPinData(Map<dynamic, dynamic>? data) {
    final promotionId = data?['promotion_id']?.toString();
    final storeId = data?['store_id']?.toString();
    if (promotionId == null) return;
    Promotion? idFallback;
    for (final promotion in widget.promotions) {
      if (promotion.id == promotionId &&
          (storeId == null || promotion.storeId == storeId)) {
        widget.onPromotionTap(promotion);
        return;
      }
      if (promotion.id == promotionId) {
        idFallback ??= promotion;
      }
    }
    if (idFallback != null) {
      widget.onPromotionTap(idFallback);
    }
  }

  void _onCircleTapped(Circle circle) => _dispatchPinData(circle.data);

  void _onSymbolTapped(Symbol symbol) => _dispatchPinData(symbol.data);

  Future<void> _onStyleLoaded() async {
    _styleTimeout?.cancel();
    if (mounted) {
      setState(() {
        _styleReady = true;
        _styleFailed = false;
      });
    }
    await _refreshPromotions();
  }

  static double _clusterStepForZoom(double zoom) => zoom < 6
      ? 1.0
      : zoom < 8
          ? 0.25
          : zoom < 10
              ? 0.05
              : zoom < 12
                  ? 0.01
                  : 0.002;

  Future<void> _refreshPromotions() async {
    if (_refreshInProgress) {
      _refreshPending = true;
      return;
    }

    _refreshInProgress = true;
    final brightness = Theme.of(context).brightness;
    try {
      do {
        _refreshPending = false;
        final controller = _controller;
        if (controller == null || !_styleReady) return;
        await controller.clearCircles();
        await controller.clearSymbols();
        final promotions = widget.promotions
            .where(
              (promotion) =>
                  promotion.latitude != null && promotion.longitude != null,
            )
            .toList(growable: false);
        if (promotions.isNotEmpty) {
          final step = _clusterStepForZoom(_zoom);
          final groups = <String, List<Promotion>>{};
          for (final promotion in promotions) {
            final key = '${(promotion.latitude! / step).floor()},'
                '${(promotion.longitude! / step).floor()}';
            groups.putIfAbsent(key, () => []).add(promotion);
          }
          final entries = groups.entries.toList(growable: false);
          final nowUtc = DateTime.now().toUtc();
          final hasSelection = widget.selectedPromotionId != null &&
              promotions.any((p) => p.id == widget.selectedPromotionId);
          final markers = entries.map((entry) {
            final members = entry.value;
            final selected = members.any(
              (promotion) => promotion.id == widget.selectedPromotionId,
            );
            final endingSoon = members.any((promotion) {
              final end = promotion.validTo;
              return end != null &&
                  !end.isBefore(nowUtc) &&
                  end.difference(nowUtc) <= const Duration(hours: 24);
            });
            final category = PromotionCategory.forPromotion(members.first);
            final categoryColor = category.colorFor(brightness);
            final latitude = members
                    .map((promotion) => promotion.latitude!)
                    .reduce((first, second) => first + second) /
                members.length;
            final longitude = members
                    .map((promotion) => promotion.longitude!)
                    .reduce((first, second) => first + second) /
                members.length;
            return (
              members: members,
              selected: selected,
              endingSoon: endingSoon,
              category: category,
              color: categoryColor,
              latitude: latitude,
              longitude: longitude,
            );
          }).toList(growable: false);
          await controller.addCircles(
            markers
                .map(
                  (marker) => CircleOptions(
                    geometry: LatLng(marker.latitude, marker.longitude),
                    circleRadius: marker.selected ? 18 : 13.5,
                    circleColor: marker.selected
                        ? '#E05327'
                        : '#${marker.color.toARGB32().toRadixString(16).substring(2)}',
                    circleOpacity: hasSelection && !marker.selected ? 0.45 : 1.0,
                    circleStrokeColor: marker.selected
                        ? '#FFFFFF'
                        : marker.endingSoon
                            ? '#E05327'
                            : '#FFFFFF',
                    circleStrokeOpacity:
                        hasSelection && !marker.selected ? 0.5 : 1.0,
                    circleStrokeWidth: marker.selected
                        ? 3.5
                        : marker.endingSoon
                            ? 2.5
                            : 2.0,
                  ),
                )
                .toList(growable: false),
            markers
                .map(
                  (marker) => {
                    'promotion_id': marker.members.first.id,
                    'store_id': marker.members.first.storeId,
                  },
                )
                .toList(),
          );
          await controller.addSymbols(
            markers
                .map(
                  (marker) => SymbolOptions(
                    geometry: LatLng(marker.latitude, marker.longitude),
                    textField: '${marker.members.length}',
                    textSize: 11,
                    textColor: '#FFFFFF',
                    textHaloColor: '#202820',
                    textHaloWidth: 1.5,
                  ),
                )
                .toList(growable: false),
            markers
                .map(
                  (marker) => {
                    'promotion_id': marker.members.first.id,
                    'store_id': marker.members.first.storeId,
                    'promotion_count': marker.members.length,
                  },
                )
                .toList(),
          );
        }
        final userLocation = widget.userLocation;
        if (userLocation != null) {
          await controller.addCircles(
            [
              CircleOptions(
                geometry: LatLng(userLocation.latitude, userLocation.longitude),
                circleRadius: 8,
                circleColor: '#0E71AD',
                circleStrokeColor: '#FFFFFF',
                circleStrokeWidth: 3,
              ),
            ],
            const [
              {'user_location': true},
            ],
          );
        }
      } while (_refreshPending);
    } finally {
      _refreshInProgress = false;
    }
  }

  Future<void> _onCameraIdle() async {
    final controller = _controller;
    if (controller == null) return;
    final zoom = controller.cameraPosition?.zoom ?? _zoom;
    final bucketChanged =
        _clusterStepForZoom(zoom) != _clusterStepForZoom(_zoom);
    _zoom = zoom;
    if (bucketChanged) {
      await _refreshPromotions();
    }
    final bounds = await controller.getVisibleRegion();
    final southwest = bounds.southwest;
    final northeast = bounds.northeast;
    widget.onViewportChanged(
      MapViewport(
        minLongitude: southwest.longitude,
        minLatitude: southwest.latitude,
        maxLongitude: northeast.longitude,
        maxLatitude: northeast.latitude,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant _MapLibreSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_styleReady &&
        (!_sameMarkers(oldWidget.promotions, widget.promotions) ||
            oldWidget.userLocation != widget.userLocation ||
            oldWidget.selectedPromotionId != widget.selectedPromotionId)) {
      _refreshPromotions();
    }
  }

  bool _sameMarkers(List<Promotion> first, List<Promotion> second) {
    if (identical(first, second)) return true;
    final firstMarkers = first.where(
      (promotion) => promotion.latitude != null && promotion.longitude != null,
    );
    final secondMarkers = second.where(
      (promotion) => promotion.latitude != null && promotion.longitude != null,
    );
    final firstIterator = firstMarkers.iterator;
    final secondIterator = secondMarkers.iterator;

    while (firstIterator.moveNext()) {
      if (!secondIterator.moveNext()) return false;
      final firstPromotion = firstIterator.current;
      final secondPromotion = secondIterator.current;
      if (firstPromotion.id != secondPromotion.id ||
          firstPromotion.latitude != secondPromotion.latitude ||
          firstPromotion.longitude != secondPromotion.longitude) {
        return false;
      }
    }
    return !secondIterator.moveNext();
  }

  @override
  void dispose() {
    _styleTimeout?.cancel();
    _controller?.onCircleTapped.remove(_onCircleTapped);
    _controller?.onSymbolTapped.remove(_onSymbolTapped);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: MapLibreMap(
            styleString: AppConfig.mapStyleForBrightness(brightness),
            initialCameraPosition: CameraPosition(
              target: LatLng(
                widget.initialCenter.latitude,
                widget.initialCenter.longitude,
              ),
              zoom: widget.radiusMeters != null
                  ? zoomForRadius(
                      widget.initialCenter.latitude,
                      widget.radiusMeters!,
                    )
                  : 12.4,
            ),
            onMapCreated: _onMapCreated,
            onStyleLoadedCallback: _onStyleLoaded,
            onCameraIdle: _onCameraIdle,
            attributionButtonPosition: AttributionButtonPosition.topRight,
            attributionButtonMargins: const Point(12, 178),
            compassEnabled: true,
            compassViewPosition: CompassViewPosition.topRight,
            compassViewMargins: const Point(12, 214),
          ),
        ),
        if (AppConfig.mapStyleUrl.isEmpty)
          Positioned(
            left: 8,
            bottom: 8,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: brightness == Brightness.dark
                      ? const Color(0xCC111E27)
                      : const Color(0xCCFFFFFF),
                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(
                    '© OpenStreetMap contributors · OpenFreeMap',
                    style: TextStyle(
                      color: brightness == Brightness.dark
                          ? const Color(0xFFEAF5FC)
                          : const Color(0xFF202124),
                      fontSize: 9,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (!_styleReady)
          ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_styleFailed)
                    const CircularProgressIndicator()
                  else
                    const Icon(Icons.map_outlined, size: 44),
                  const SizedBox(height: 12),
                  Text(
                    _styleFailed
                        ? '[APP-022] Map tiles are unavailable. Offers and search still work.'
                        : 'Loading map…',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
