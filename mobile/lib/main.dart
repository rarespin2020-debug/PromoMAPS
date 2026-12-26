import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/app_bootstrap.dart';
import 'core/config.dart';
import 'core/guest_session_initializer.dart';
import 'core/launch_config.dart';
import 'core/providers.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage _) async {
  await Firebase.initializeApp();
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Cap decoded image cache memory for low-end devices (2–3 GB RAM) so rapid
  // scrolling through high-resolution flyer photos avoids GC jank and OOM kills.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 120;
  imageCache.maximumSizeBytes = 40 << 20; // 40 MB
  runApp(const AppBootstrap(initialize: _initializeApp));
}

Future<Widget> _initializeApp() async {
  late final LaunchConfig launchConfig;
  try {
    launchConfig = await LaunchConfig.load();
  } on Exception catch (error) {
    debugPrint('APP-025: launch configuration could not be loaded '
        '(${error.runtimeType})');
    throw const StartupFailure(
      'APP-025',
      'The launch-area configuration is invalid or missing.',
    );
  }

  final configurationError = AppConfig.validationError;
  if (configurationError != null) {
    throw StartupFailure('APP-001', configurationError);
  }

  try {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
    ).timeout(const Duration(seconds: 12));
  } on TimeoutException {
    throw const StartupFailure(
      'APP-023',
      'Backend setup timed out. Check your connection and try again.',
    );
  } on Exception catch (error) {
    debugPrint('APP-018: Supabase client initialization failed '
        '(${error.runtimeType})');
    throw const StartupFailure(
      'APP-018',
      'Backend setup failed. Check the app configuration and try again.',
    );
  }

  final container = ProviderContainer(
    overrides: [
      launchConfigProvider.overrideWithValue(launchConfig),
    ],
  );
  try {
    await container
        .read(appDatabaseProvider)
        .initialize()
        .timeout(const Duration(seconds: 12));
    await container
        .read(promotionRepositoryProvider)
        .autoActualise(maxAgeDays: 7)
        .timeout(const Duration(seconds: 8));
  } on TimeoutException {
    container.dispose();
    throw const StartupFailure(
      'APP-023',
      'Local storage setup timed out. Restart the app and try again.',
    );
  } on Exception catch (error) {
    debugPrint(
        'APP-013: local database initialization failed (${error.runtimeType})');
    container.dispose();
    throw const StartupFailure(
      'APP-013',
      'Local storage could not be initialized. Restart the app and try again.',
    );
  }
  late final bool onboardingCompleted;
  try {
    onboardingCompleted = await container
            .read(appDatabaseProvider)
            .readPreference('onboarding_complete')
            .timeout(const Duration(seconds: 6)) ==
        'true';
  } on TimeoutException {
    container.dispose();
    throw const StartupFailure(
      'APP-023',
      'Local preferences took too long to load. Restart the app and try again.',
    );
  } on Exception catch (error) {
    debugPrint('APP-013: onboarding preference could not be read '
        '(${error.runtimeType})');
    container.dispose();
    throw const StartupFailure(
      'APP-013',
      'Local preferences could not be read. Restart the app and try again.',
    );
  }

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(container.read(crashReporterProvider).report(details.exception));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(container.read(crashReporterProvider).report(error));
    return true;
  };

  final app = UncontrolledProviderScope(
    container: container,
    child: PromotionsApp(
      initialLocation: onboardingCompleted ? '/' : '/onboarding',
    ),
  );

  if (AppConfig.hasRemoteBackend) {
    unawaited(
      initializeGuestSession(
        signIn: () async {
          if (Supabase.instance.client.auth.currentSession == null) {
            await Supabase.instance.client.auth.signInAnonymously();
          }
        },
        onError: debugPrint,
      ),
    );
  }
  unawaited(_initializeFirebase(container));
  return app;
}

Future<void> _initializeFirebase(ProviderContainer container) async {
  try {
    await Firebase.initializeApp().timeout(const Duration(seconds: 6));
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    container.read(firebaseMessagingProvider.notifier).state =
        FirebaseMessaging.instance;
  } on Exception catch (error) {
    debugPrint('APP-012: Firebase initialization failed '
        '(${error.runtimeType})');
  }
}
