import 'package:cinefinder/models.dart';
import 'package:cinefinder/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _item = MetaItem(
  id: 'tt6226232',
  type: 'series',
  name: 'Young Sheldon',
  releaseInfo: '2017',
  rating: 7.6,
);

void main() {
  testWidgets(
      'PosterCard with infinite width in a grid lays out and shows title',
      (tester) async {
    // Regression: search/see-all/home grids pass width: double.infinity;
    // deriving poster height from it collapsed the grid to blank.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GridView.builder(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 120),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 16,
              crossAxisSpacing: 12,
              childAspectRatio: 0.52,
            ),
            itemCount: 3,
            itemBuilder: (_, i) => PosterCard(
              item: _item,
              width: double.infinity,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Young Sheldon'), findsWidgets);
    final cardSize = tester.getSize(find.byType(PosterCard).first);
    expect(cardSize.width.isFinite, isTrue);
    expect(cardSize.height.isFinite, isTrue);
    expect(cardSize.width, greaterThan(0));
    expect(cardSize.height, greaterThan(0));
  });

  testWidgets('PosterCard with finite width in a horizontal row lays out',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 256,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                PosterCard(item: _item, width: 128, onTap: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Young Sheldon'), findsOneWidget);
  });
}
