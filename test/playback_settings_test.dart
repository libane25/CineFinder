import 'package:cinefinder/api.dart';
import 'package:cinefinder/models.dart';
import 'package:cinefinder/screens/search.dart';
import 'package:cinefinder/playback_settings.dart';
import 'package:cinefinder/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('language normalisation handles 639-2, region and names', () {
    expect(normalizeLanguage('eng'), 'en');
    expect(normalizeLanguage('en-US'), 'en');
    expect(normalizeLanguage('swe'), 'sv');
    expect(normalizeLanguage('Swedish'), 'sv');
    expect(normalizeLanguage('ara'), 'ar');
    expect(normalizeLanguage('som'), 'so');
    expect(normalizeLanguage('xx'), isNull);
    expect(normalizeLanguage(null), isNull);
  });

  test('track matching by language tag and by title', () {
    expect(trackMatchesLanguage('swe', null, 'sv'), isTrue);
    expect(trackMatchesLanguage(null, 'Swedish 5.1', 'sv'), isTrue);
    expect(trackMatchesLanguage('eng', 'English', 'sv'), isFalse);
    expect(trackMatchesLanguage('eng', null, kNoLanguage), isFalse);
  });

  test('pick preferred track skips auto/no and falls back to null', () {
    final tracks = [
      (id: 'auto', language: null, title: null),
      (id: '1', language: 'eng', title: 'English'),
      (id: '2', language: 'swe', title: null),
    ];
    expect(pickPreferredTrackIndex(tracks, 'sv'), 2);
    expect(pickPreferredTrackIndex(tracks, 'ar'), isNull);
    expect(pickPreferredTrackIndex(tracks, kNoLanguage), isNull);
  });

  test('seek seconds parsing validates options', () {
    expect(parseSeekSeconds(15), 15);
    expect(parseSeekSeconds('30'), 30);
    expect(parseSeekSeconds(7), 10);
    expect(parseSeekSeconds('junk'), 10);
    expect(parseSeekSeconds(null, fallback: 5), 5);
  });

  test('next episode crosses season boundary, ends at last', () {
    const eps = [
      Episode(id: 'tt1:1:2', title: 'B', season: 1, number: 2),
      Episode(id: 'tt1:2:1', title: 'C', season: 2, number: 1),
    ];
    expect(nextEpisodeAfter(eps, 'tt1:1:2')?.id, 'tt1:2:1');
    expect(nextEpisodeAfter(eps, 'tt1:2:1'), isNull);
    expect(nextEpisodeAfter(eps, null), isNull);
  });

  test('best stream prefers same provider then quality, direct only', () {
    final streams = [
      StreamItem.fromJson('Other', {'url': 'https://x/a.mkv', 'name': '1080p'}),
      StreamItem.fromJson('Mine', {'url': 'https://x/b.mkv', 'name': '720p'}),
      StreamItem.fromJson('Mine', {'url': 'https://x/c.mkv', 'name': '1080p'}),
      StreamItem.fromJson('Mine', {'infoHash': 'abc', 'name': '1080p'}),
    ];
    expect(
        pickBestStream(streams, providerName: 'Mine', quality: '1080P')?.url,
        'https://x/c.mkv');
    expect(pickBestStream([streams.last]), isNull);
  });

  test('ass subtitle detection', () {
    expect(isAssSubtitle('movie.ass'), isTrue);
    expect(isAssSubtitle('https://x/subs.SSA?token=1'), isTrue);
    expect(isAssSubtitle('movie.srt'), isFalse);
  });

  test('playback settings persist and merge via backup payload', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Store.instance;
    await store.init();
    expect(store.autoplayNext, isTrue);
    expect(store.seekSeconds, 10);
    await store.mergePayload({
      'settings': {
        'audioLanguage': 'sv',
        'subtitleLanguage': 'en',
        'autoplayNext': false,
        'seekSeconds': 30,
      },
    });
    expect(store.audioLanguage, 'sv');
    expect(store.subtitleLanguage, 'en');
    expect(store.autoplayNext, isFalse);
    expect(store.seekSeconds, 30);
    final settings =
        store.exportPayload()['settings'] as Map<String, dynamic>;
    expect(settings['audioLanguage'], 'sv');
    expect(settings['seekSeconds'], 30);
    // Invalid values are ignored, not crashing.
    await store.mergePayload({
      'settings': {'audioLanguage': 'zz', 'seekSeconds': 99},
    });
    expect(store.audioLanguage, 'sv');
    expect(store.seekSeconds, 30);
  });

  test('search catalog URL encodes query as Cinemeta extra', () {
    expect(Api.catalogUrl('series', 'top', search: 'sheldon'),
        'https://v3-cinemeta.strem.io/catalog/series/top/search=sheldon.json');
    expect(Api.catalogUrl('series', 'top', search: 'Young Sheldon'),
        contains('search=Young%20Sheldon.json'));
    expect(Api.catalogUrl('movie', 'top', genre: 'Sci-Fi'),
        contains('genre=Sci-Fi.json'));
  });

  test('search merge interleaves and dedupes (Young Sheldon case)', () {
    const movie = MetaItem(id: 'tt35002927', type: 'movie', name: 'Savvy Sheldon');
    const series =
        MetaItem(id: 'tt6226232', type: 'series', name: 'Young Sheldon');
    final merged = SearchScreen.mergeResults([movie], [series, series]);
    expect(merged.map((m) => m.name),
        ['Savvy Sheldon', 'Young Sheldon']);
  });
}
