import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';

typedef AppInitializer = Future<Widget> Function();

class StartupFailure implements Exception {
  const StartupFailure(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({required this.initialize, super.key});

  final AppInitializer initialize;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  Widget? _app;
  StartupFailure? _failure;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialize());
  }

  void _initialize() {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _failure = null;
    });
    unawaited(_loadApp());
  }

  Future<void> _loadApp() async {
    try {
      final app = await widget.initialize();
      if (!mounted) return;
      setState(() {
        _app = app;
        _initializing = false;
      });
    } on StartupFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _failure = failure;
        _initializing = false;
      });
    } catch (error, stackTrace) {
      debugPrint('APP-024: app startup failed (${error.runtimeType})');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      setState(() {
        _failure = const StartupFailure(
          'APP-024',
          'The app could not finish starting. Check the setup and try again.',
        );
        _initializing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null && !_initializing) return app;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: _initializing
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.asset(
                            'assets/promomap_logo.png',
                            width: 72,
                            height: 72,
                            fit: BoxFit.cover,
                            semanticLabel: 'PromoMAPS logo',
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.local_offer_outlined,
                              size: 48,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'PromoMAPS',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        const Text('Preparing your offers…'),
                      ],
                    )
                  : _StartupError(failure: _failure!, onRetry: _initialize),
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.failure, required this.onRetry});

  final StartupFailure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 48),
          const SizedBox(height: 16),
          Text(
            '[${failure.code}] ${failure.message}',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      );
}
