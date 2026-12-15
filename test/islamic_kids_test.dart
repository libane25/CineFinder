import 'package:cinefinder/islamic_kids.dart';
import 'package:cinefinder/kids.dart';
import 'package:cinefinder/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('curated Islamic Kids list is substantial and unique', () {
    expect(kIslamicKidsTitles.length, greaterThanOrEqualTo(60));
    final keys = kIslamicKidsTitles
        .map((t) => '${t.type}:${normalizeKidsTitle(t.title)}')
        .toSet();
    expect(keys.length, kIslamicKidsTitles.length);
    for (final t in kIslamicKidsTitles) {
      expect(t.type, anyOf('movie', 'series'), reason: t.title);
    }
  });

  test('curated titles match across punctuation/diacritics', () {
    expect(isIslamicKidsTitle('Omar & Hana'), isTrue);
    expect(isIslamicKidsTitle('Kral Sakir'), isTrue);
    expect(isIslamicKidsTitle('Bilal: A New Breed of Hero'), isTrue);
    expect(isIslamicKidsTitle('Some Random Action Film'), isFalse);
  });

  test('curated drama passes kids check, adult cert still blocks', () {
    const drama = MetaItem(
        id: 'tt1',
        type: 'movie',
        name: 'Children of Heaven',
        genres: ['Drama']);
    expect(isKidsSafe(drama), isTrue);
    const blocked = MetaItem(
        id: 'tt2',
        type: 'movie',
        name: 'Children of Heaven',
        genres: ['Drama'],
        certification: 'R');
    expect(isKidsSafe(blocked), isFalse);
  });

  test('row loader is empty outside the Kids build', () async {
    // Tests run without KIDS_MODE / main_kids, i.e. standard build.
    expect(kKidsMode, isFalse);
    expect(await loadIslamicKidsRow(), isEmpty);
  });
}
