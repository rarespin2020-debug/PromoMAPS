import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/app_theme.dart';

void main() {
  test('light theme uses the white and sky-blue PromoMAPS palette', () {
    final theme = AppTheme.light();

    expect(theme.colorScheme.primary, AppTheme.sky);
    expect(theme.colorScheme.surface, const Color(0xFFF9FCFF));
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF3F9FD));
  });

  test('dark theme keeps blue accents and a dark readable surface', () {
    final theme = AppTheme.dark();

    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, const Color(0xFF8BD1F5));
    expect(theme.scaffoldBackgroundColor, const Color(0xFF0C1820));
  });
}
