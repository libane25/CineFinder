import 'package:cinefinder/models.dart';
import 'package:cinefinder/screens/detail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'mobile episode: filled Play in front of thumbnail, row tap toggles',
      (tester) async {
    var taps = 0;
    var plays = 0;
    const ep = Episode(
        id: 'tt1:1:1', title: 'First', season: 1, number: 1, overview: 'Intro');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          MobileEpisodeRow(
            episode: ep,
            selected: true,
            expanded: true,
            playLoading: false,
            onTap: () => taps++,
            onPlay: () => plays++,
          ),
          const Text('Sources', key: ValueKey('episode-sources-tt1:1:1')),
          const Text('2. Second'),
        ]),
      ),
    ));
    final playX =
        tester.getCenter(find.byKey(const ValueKey('episode-play-tt1:1:1'))).dx;
    final thumbX = tester
        .getCenter(find.byKey(const ValueKey('episode-thumb-tt1:1:1')))
        .dx;
    expect(playX, lessThan(thumbX), reason: 'Play must be in front/left');
    // Sources directly under episode 1, before episode 2.
    final sourcesY = tester.getCenter(find.text('Sources')).dy;
    final ep2Y = tester.getCenter(find.text('2. Second')).dy;
    expect(sourcesY, lessThan(ep2Y));
    await tester.tap(find.text('1. First'));
    expect(taps, 1);
    expect(plays, 0);
    await tester.tap(find.byKey(const ValueKey('episode-play-tt1:1:1')));
    expect(plays, 1);
    expect(taps, 1, reason: 'Play must not toggle expansion');
  });
}
