import 'package:cinefinder/main.dart';
import 'package:cinefinder/tv.dart';
import 'package:cinefinder/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('phone pill: Home Search Library Profile', (tester) async {
    TvController.instance.setMode(TvMode.off);
    addTearDown(() => TvController.instance.setMode(TvMode.auto));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(MaterialApp(theme: cineTheme(), home: const Shell()));
    await tester.pump(const Duration(milliseconds: 300));
    for (final label in ['Home', 'Search', 'Library', 'Profile']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(find.text('Profile').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Downloads'), findsOneWidget);
    expect(find.text('Live TV'), findsOneWidget);
    expect(find.text('Providers'), findsOneWidget);
  });
}
