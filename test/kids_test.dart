import 'package:cinefinder/kids.dart';
import 'package:cinefinder/models.dart';
import 'package:flutter_test/flutter_test.dart';

MetaItem item(
        {String? cert, List<String> genres = const [], String name = 'X'}) =>
    MetaItem(
        id: 'tt1',
        type: 'movie',
        name: name,
        genres: genres,
        certification: cert);

void main() {
  test('certification age<=13 allowed, above blocked', () {
    for (final c in ['G', 'PG', 'PG-13', 'TV-Y7', 'TV-PG', '7', '12']) {
      expect(isKidsSafe(item(cert: c)), isTrue, reason: c);
    }
    for (final c in ['R', 'NC-17', 'TV-14', 'TV-MA', '15', '18']) {
      expect(isKidsSafe(item(cert: c)), isFalse, reason: c);
    }
  });
  test('unknown cert needs kids/family genre, no adult genre', () {
    expect(isKidsSafe(item(genres: ['Animation', 'Comedy'])), isTrue);
    expect(isKidsSafe(item(genres: ['Family', 'Adventure'])), isTrue);
    expect(isKidsSafe(item(genres: ['Animation', 'Horror'])), isFalse);
    expect(isKidsSafe(item(genres: ['Action', 'Drama'])), isFalse);
    expect(isKidsSafe(item()), isFalse);
  });
  test('detail: shown kids title not re-blocked by extra meta genres', () {
    // Catalogue row passed as Animation/Family; full meta adds
    // Mystery/Romance. Play must still load streams.
    final shown = item(genres: ['Animation', 'Family']);
    final meta = item(genres: ['Animation', 'Family', 'Mystery', 'Romance']);
    expect(isKidsSafe(meta), isFalse);
    expect(kidsDetailBlocked(shown, meta), isFalse);
    // Curated Islamic Kids title tagged Drama in meta: still plays.
    final islamic = item(name: 'Children of Heaven', genres: ['Drama']);
    expect(kidsDetailBlocked(islamic, islamic), isFalse);
  });
  test('detail: adult certification in meta still blocks', () {
    final shown = item(genres: ['Animation', 'Family']);
    expect(kidsDetailBlocked(shown, item(cert: 'R')), isTrue);
    expect(kidsDetailBlocked(shown, item(cert: 'TV-MA')), isTrue);
    expect(kidsDetailBlocked(shown, item(cert: 'PG')), isFalse);
  });
  test('detail: never-safe title stays blocked', () {
    final shown = item(genres: ['Action', 'Thriller']);
    expect(kidsDetailBlocked(shown, shown), isTrue);
  });
  test('certification parsed from meta json', () {
    final m = MetaItem.fromJson(
        {'id': 'tt2', 'name': 'Y', 'certification': 'PG'});
    expect(m.certification, 'PG');
    expect(isKidsSafe(m), isTrue);
  });
}
