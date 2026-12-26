import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:geolocator/geolocator.dart';

import '../features/map/map_adapter.dart';

/// Injectable wrapper around device GPS so location tracking is testable
/// without platform-channel plugins in widget tests.
abstract interface class DeviceLocationService {
  Future<bool> isServiceEnabled();

  Future<LocationPermission> checkPermission();

  Future<LocationPermission> requestPermission();

  Future<MapCoordinate?> getCurrentLocation();

  Stream<MapCoordinate> watchLocation({int distanceFilterMeters = 50});
}

class GeolocatorDeviceLocationService implements DeviceLocationService {
  const GeolocatorDeviceLocationService();

  @override
  Future<bool> isServiceEnabled() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } on Exception {
      return false;
    }
  }

  @override
  Future<LocationPermission> checkPermission() async {
    try {
      return await Geolocator.checkPermission();
    } on Exception {
      return LocationPermission.denied;
    }
  }

  @override
  Future<LocationPermission> requestPermission() async {
    try {
      return await Geolocator.requestPermission();
    } on Exception {
      return LocationPermission.denied;
    }
  }

  LocationSettings _settings({int distanceFilterMeters = 50}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilterMeters,
        intervalDuration: const Duration(seconds: 4),
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterMeters,
    );
  }

  @override
  Future<MapCoordinate?> getCurrentLocation() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                accuracy: LocationAccuracy.high,
                timeLimit: const Duration(seconds: 10),
              )
            : const LocationSettings(
                accuracy: LocationAccuracy.high,
                timeLimit: Duration(seconds: 10),
              ),
      );
      return MapCoordinate(position.latitude, position.longitude);
    } on Exception {
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown == null) return null;
        return MapCoordinate(lastKnown.latitude, lastKnown.longitude);
      } on Exception {
        return null;
      }
    }
  }

  @override
  Stream<MapCoordinate> watchLocation({int distanceFilterMeters = 50}) {
    try {
      return Geolocator.getPositionStream(
        locationSettings: _settings(distanceFilterMeters: distanceFilterMeters),
      )
          .map((position) => MapCoordinate(position.latitude, position.longitude))
          .handleError((_) {});
    } on Exception {
      return const Stream<MapCoordinate>.empty();
    }
  }
}
