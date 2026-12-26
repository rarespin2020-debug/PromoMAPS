import 'dart:convert';
import 'dart:ui' show Brightness;

import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/config.dart';

void main() {
  test('default map style uses clean Apple-Maps-like light and dark street styles',
      () {
    expect(
      AppConfig.mapStyleForBrightness(Brightness.light),
      'https://tiles.openfreemap.org/styles/positron',
    );
    expect(
      AppConfig.mapStyleForBrightness(Brightness.dark),
      'https://tiles.openfreemap.org/styles/dark',
    );
  });

  test('satellite map style constant uses attributed imagery tiles', () {
    final style = jsonDecode(AppConfig.satelliteMapStyle) as Map;
    final sources = style['sources'] as Map;
    final source = sources['world-imagery'] as Map;
    final tiles = source['tiles'] as List;

    expect(source['type'], 'raster');
    expect(tiles.single, contains('/World_Imagery/MapServer/tile/{z}/{y}/{x}'));
    expect(source['attribution'], contains('Esri'));
    expect(style['layers'], isNotEmpty);
  });
}
