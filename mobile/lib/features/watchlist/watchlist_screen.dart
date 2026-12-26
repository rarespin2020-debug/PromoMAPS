import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/providers.dart';
import '../../data/repositories/push_registration_repository.dart';

class WatchlistScreen extends ConsumerStatefulWidget {
  const WatchlistScreen({super.key});

  @override
  ConsumerState<WatchlistScreen> createState() => _WatchlistScreenState();
}

class _WatchlistScreenState extends ConsumerState<WatchlistScreen> {
  final _terms = TextEditingController();
  late final TextEditingController _latitude;
  late final TextEditingController _longitude;
  final _radius = TextEditingController(text: '10');
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(launchConfigProvider);
    _latitude = TextEditingController(text: config.latitude.toString());
    _longitude = TextEditingController(text: config.longitude.toString());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_hydrateSavedWatchlist());
    });
  }

  Future<void> _hydrateSavedWatchlist() async {
    try {
      final saved = await ref.read(watchlistRepositoryProvider).load();
      if (!mounted || saved == null) return;
      if (_terms.text.trim().isEmpty && saved.watchwords.isNotEmpty) {
        _terms.text = saved.watchwords.join(', ');
      }
      _latitude.text = saved.latitude.toStringAsFixed(5);
      _longitude.text = saved.longitude.toStringAsFixed(5);
      _radius.text = saved.radiusKm.toStringAsFixed(
        saved.radiusKm.truncateToDouble() == saved.radiusKm ? 0 : 1,
      );
    } on Exception {
      // Keep default area values if saved watchlist could not be read.
    }
  }

  @override
  void dispose() {
    _terms.dispose();
    _latitude.dispose();
    _longitude.dispose();
    _radius.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final watchwords = _terms.text
        .split(',')
        .map((word) => word.trim())
        .where((word) => word.isNotEmpty)
        .toList();
    final latitude = double.tryParse(_latitude.text);
    final longitude = double.tryParse(_longitude.text);
    final radius = double.tryParse(_radius.text);
    if (watchwords.isEmpty ||
        latitude == null ||
        longitude == null ||
        radius == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        !radius.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        radius < 0 ||
        radius > 500 ||
        watchwords.any((word) => word.length > 100)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '[WATCH-004] Check watchwords and finite location values.',
          ),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(watchlistRepositoryProvider).save(
            watchwords: watchwords,
            latitude: latitude,
            longitude: longitude,
            radiusKm: radius,
          );
      ref.invalidate(savedWatchlistProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Watchlist saved. Enable push alerts below.')),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[WATCH-006] Could not save your watchlist.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _enablePush() async {
    if (!AppConfig.hasRemoteBackend) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Watchlist saved on this device. Matching deals are highlighted when you open PromoMAPS.',
            ),
          ),
        );
      }
      return;
    }
    try {
      await ref.read(pushRegistrationRepositoryProvider).requestAndRegister();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Push alerts are enabled.')),
        );
      }
    } on PushRegistrationException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('[${error.code}] ${error.message}')),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[FCM-003] Could not enable push alerts.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Watchlist')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _terms,
            decoration: const InputDecoration(
              labelText: 'Watchwords',
              hintText: 'coffee, apples, detergent',
              helperText: 'Separate words with commas.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _latitude,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: const InputDecoration(labelText: 'Latitude'),
          ),
          TextField(
            controller: _longitude,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: const InputDecoration(labelText: 'Longitude'),
          ),
          TextField(
            controller: _radius,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Radius (km)'),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save watchlist'),
          ),
          OutlinedButton.icon(
            onPressed: _enablePush,
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Enable push alerts'),
          ),
        ],
      ),
    );
  }
}
