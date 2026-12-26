import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  bool _saving = false;
  bool _locating = false;

  static const _content = [
    (
      icon: Icons.my_location,
      title: 'Find promotions near you',
      body: 'Your location helps center the map and find nearby stores. '
          'It is used for nearby search and is not stored as a movement history.',
    ),
    (
      icon: Icons.map_outlined,
      title: 'Good deals, close by',
      body: 'Explore nearby promotions on a map and widen the area when you '
          'want to see more.',
    ),
    (
      icon: Icons.bookmark_border,
      title: 'Keep what you like',
      body: 'Save offers for later and create a private watchlist for the '
          'products you care about.',
    ),
    (
      icon: Icons.privacy_tip_outlined,
      title: 'Your privacy, your choice',
      body: 'Anonymous analytics and feedback stay off until you choose to '
          'enable them in Settings.',
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    await ref
        .read(appDatabaseProvider)
        .writePreference('onboarding_complete', 'true');
    if (mounted) context.go('/');
  }

  Future<void> _useCurrentLocation() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showLocationError(
            'Turn on device location or choose an area manually.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showLocationError(
            'Location permission was not granted. Choose an area manually.');
        return;
      }
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } on Exception {
        position = await Geolocator.getLastKnownPosition();
      }
      if (position == null) {
        _showLocationError(
            'Could not read your location indoors. Choose a city manually.');
        return;
      }
      await _saveArea(
        position.latitude,
        position.longitude,
        isDevice: true,
        areaLabel: 'My area',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nearby area set to your location.')),
        );
      }
    } on Exception {
      _showLocationError(
          'Could not read your location. Choose an area manually.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _chooseArea() async {
    const cities = [
      (name: 'Satu Mare', lat: 47.7926, lng: 22.8859),
      (name: 'Baia Mare', lat: 47.6567, lng: 23.5850),
      (name: 'Cluj-Napoca', lat: 46.7712, lng: 23.6236),
      (name: 'Bucharest', lat: 44.4268, lng: 26.1025),
      (name: 'Timișoara', lat: 45.7489, lng: 21.2087),
      (name: 'Oradea', lat: 47.0465, lng: 21.9189),
    ];
    final latitude = TextEditingController(
      text: ref.read(launchConfigProvider).latitude.toString(),
    );
    final longitude = TextEditingController(
      text: ref.read(launchConfigProvider).longitude.toString(),
    );
    final result = await showDialog<(double, double, String?)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose a map area'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: cities
                    .map(
                      (city) => OutlinedButton(
                        onPressed: () =>
                            Navigator.pop(context, (city.lat, city.lng, city.name)),
                        child: Text(city.name),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: latitude,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Latitude'),
              ),
              TextField(
                controller: longitude,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Longitude'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final lat = double.tryParse(latitude.text);
              final lng = double.tryParse(longitude.text);
              if (lat == null ||
                  lng == null ||
                  !lat.isFinite ||
                  !lng.isFinite ||
                  lat < -90 ||
                  lat > 90 ||
                  lng < -180 ||
                  lng > 180) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Enter valid coordinates.')),
                );
                return;
              }
              Navigator.pop(context, (lat, lng, null));
            },
            child: const Text('Use this area'),
          ),
        ],
      ),
    );
    latitude.dispose();
    longitude.dispose();
    if (result != null) {
      await _saveArea(result.$1, result.$2, areaLabel: result.$3);
    }
  }

  Future<void> _saveArea(
    double latitude,
    double longitude, {
    bool isDevice = false,
    String? areaLabel,
  }) async {
    final database = ref.read(appDatabaseProvider);
    await database.writePreference('map_latitude', '$latitude');
    await database.writePreference('map_longitude', '$longitude');
    await database.writePreference(
      'map_location_is_device',
      isDevice ? 'true' : 'false',
    );
    if (areaLabel != null) {
      await database.writePreference('map_area_label', areaLabel);
    }
  }

  void _showLocationError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.all(24),
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _saving ? null : _finish,
                child: const Text('Skip'),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: _content.length,
                onPageChanged: (value) => setState(() => _page = value),
                itemBuilder: (context, index) {
                  final content = _content[index];
                  return LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(minHeight: constraints.maxHeight),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 112,
                              height: 112,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                content.icon,
                                size: 54,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              content.title,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              content.body,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge,
                            ),
                            if (index == 0) ...[
                              const SizedBox(height: 20),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: double.infinity,
                                  minHeight: 50,
                                ),
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _locating ? null : _useCurrentLocation,
                                  icon: _locating
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.my_location),
                                  label: const Text('Use my location'),
                                ),
                              ),
                              const SizedBox(height: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: double.infinity,
                                  minHeight: 48,
                                ),
                                child: TextButton(
                                  onPressed: _locating ? null : _chooseArea,
                                  child: const Text('Choose an area manually'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Semantics(
              label: 'Page ${_page + 1} of ${_content.length}',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  _content.length,
                  (index) => Container(
                    width: index == _page ? 24 : 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: index == _page
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: double.infinity,
                minHeight: 52,
              ),
              child: FilledButton(
                onPressed: _saving
                    ? null
                    : _page == _content.length - 1
                        ? _finish
                        : () => _pages.nextPage(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOut,
                            ),
                child: Text(
                  _page == _content.length - 1 ? 'Explore promotions' : 'Next',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
