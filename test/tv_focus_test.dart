import 'package:cinefinder/main.dart';
import 'package:cinefinder/screens/detail.dart';
import 'package:cinefinder/models.dart';
import 'package:cinefinder/tv.dart';
import 'package:cinefinder/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String? _focusedLabel() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  String? label;
  ctx.visitAncestorElements((e) {
    final w = e.widget;
    if (w is FilledButton) label ??= 'filled';
    if (w is ListTile) label ??= 'tile';
    if (w is ChoiceChip) label ??= 'chip';
    return true;
  });
  return label;
}

void main() {
  setUp(() => TvController.instance.setMode(TvMode.on));
  tearDown(() => TvController.instance.setMode(TvMode.auto));

  testWidgets(
      'TV shell: rail Right enters Providers, D-pad reaches Add, '
      'Left/Back return to rail', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0; // 960x540 logical, like Google TV
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(MaterialApp(theme: cineTheme(), home: const Shell()));
    await tester.pump(const Duration(milliseconds: 300));

    // Rail autofocused (Home). Down x5 -> Providers (focus selects page).
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('One-tap official'), findsOneWidget);

    // Right enters content.
    final railFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    expect(FocusManager.instance.primaryFocus, isNot(railFocus),
        reason: 'Right must move focus from rail into Providers content');

    // Walk down: must reach an Add (FilledButton), escaping the URL field.
    final seen = <String?>{};
    for (var i = 0; i < 16; i++) {
      seen.add(_focusedLabel());
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 250));
    }
    seen.add(_focusedLabel());
    expect(seen, contains('filled'),
        reason: 'D-pad must reach Providers Add buttons, saw $seen');

    // Left repeatedly: within-row first, then first column -> rail.
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 300));
      final b = FocusManager.instance.primaryFocus?.context?.findRenderObject();
      if (b is RenderBox && b.localToGlobal(Offset.zero).dx < 84) break;
    }
    final afterLeft = FocusManager.instance.primaryFocus?.context;
    var inRail = false;
    afterLeft?.visitAncestorElements((e) {
      // Rail items are the only TvFocusable with 62-wide child; check by
      // position instead: focused rect must start inside the rail.
      return true;
    });
    final box = afterLeft?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      inRail = box.localToGlobal(Offset.zero).dx < 84;
    }
    expect(inRail, isTrue, reason: 'Left must return focus to the rail');

    // Back in content also returns to rail (not exit).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    final box2 =
        FocusManager.instance.primaryFocus?.context?.findRenderObject();
    expect(box2 is RenderBox && box2.localToGlobal(Offset.zero).dx < 84, isTrue,
        reason: 'Back in content must return to rail');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7)); // drain hero timer
  });

  testWidgets('TV poster row: Right/Left move exactly one card, ends stay',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final focused = <String>[];
    final items = [
      for (var i = 0; i < 6; i++)
        MetaItem(id: 'm$i', type: 'movie', name: 'Movie $i'),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: cineTheme(),
      home: Scaffold(
        body: SectionRow(
          title: 'Row',
          items: items,
          autofocusFirst: true,
          onTap: (_) {},
          onFocusItem: (m) => focused.add(m.id),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(focused.last, 'm0');
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(focused.last, 'm3', reason: 'one card per Right press: $focused');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 120));
    expect(focused.last, 'm2');
    // Left at first card is not trapped by the row (shell returns to rail).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 120));
    expect(focused.last, 'm0');
  });

  testWidgets('TV detail: D-pad lands Play->MyList->IMDb->MyList->Play',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: cineTheme(),
      home: const DetailScreen(
          item: MetaItem(id: 'tt1', type: 'movie', name: 'Test Film')),
    ));
    await tester.pump(const Duration(milliseconds: 400));

    Offset focusedCenter() {
      final box =
          FocusManager.instance.primaryFocus?.context?.findRenderObject();
      expect(box, isA<RenderBox>());
      final b = box as RenderBox;
      return b.localToGlobal(b.size.center(Offset.zero));
    }

    bool near(String label) {
      final c = tester.getCenter(find.textContaining(label).first);
      return (focusedCenter() - c).distance < 90;
    }

    expect(near('Play'), isTrue, reason: 'autofocus Play');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 150));
    expect(near('My List'), isTrue, reason: 'Right -> My List');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 150));
    expect(near('IMDb'), isTrue, reason: 'Right -> IMDb');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 150));
    expect(near('My List'), isTrue, reason: 'Left -> My List');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 150));
    expect(near('Play'), isTrue, reason: 'Up -> Play');
    // Up/Left at Play stay put instead of jumping to backdrop/chips.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 150));
    expect(near('Play'), isTrue, reason: 'Up at Play stays');
  });
}
