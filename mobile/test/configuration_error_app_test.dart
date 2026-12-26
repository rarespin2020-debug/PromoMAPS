import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/app_bootstrap.dart';

void main() {
  testWidgets('app UI renders while initialization is still pending',
      (tester) async {
    final initializer = Completer<Widget>();

    await tester.pumpWidget(
      AppBootstrap(initialize: () => initializer.future),
    );

    expect(find.text('PromoMAPS'), findsOneWidget);
    expect(find.text('Preparing your offers…'), findsOneWidget);

    initializer.complete(
      const MaterialApp(home: Scaffold(body: Text('Ready'))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('startup failures show an error and retry action',
      (tester) async {
    await tester.pumpWidget(
      AppBootstrap(
        initialize: () async {
          throw const StartupFailure('APP-023', 'Startup timed out');
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('[APP-023] Startup timed out'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
