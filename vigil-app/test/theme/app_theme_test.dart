import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('accent match GLOWS the spec token', () {
    expect(AppTheme.accent, const Color(0xFF00FF41));
  });
  test('background matches spec token', () {
    expect(AppTheme.bg, const Color(0xFF0A0A0A));
  });
  test('light theme uses dark scaffold', () {
    expect(AppTheme.light.scaffoldBackgroundColor, const Color(0xFF0A0A0A));
  });
}

