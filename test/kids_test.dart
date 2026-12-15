import 'package:cinefinder/kids.dart';
import 'package:cinefinder/models.dart';
import 'package:flutter_test/flutter_test.dart';

MetaItem item({String? cert, List<String> genres = const []}) => MetaItem(
    id: 'tt1', type: 'movie', name: 'X', genres: genres, certification: cert);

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
  test('certification parsed from meta json', () {
    final m = MetaItem.fromJson(
        {'id': 'tt2', 'name': 'Y', 'certification': 'PG'});
    expect(m.certification, 'PG');
    expect(isKidsSafe(m), isTrue);
  });
}
