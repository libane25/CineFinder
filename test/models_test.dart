import 'package:cinefinder/api.dart';
import 'package:cinefinder/models.dart';
import 'package:cinefinder/store.dart';
import 'package:cinefinder/tv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hash-only stream preserved and marked unsupported', () {
    final s = StreamItem.fromJson('Addon', {
      'name': 'Addon 1080p',
      'title': 'Movie.2026.1080p\n👤 42 💾 1.4 GB',
      'infoHash': 'abc123',
      'fileIdx': 2,
      'sources': ['tracker:udp://x'],
    });
    expect(s.isDirect, isFalse);
    expect(s.isHashOnly, isTrue);
    expect(s.infoHash, 'abc123');
    expect(s.fileIdx, 2);
    expect(s.quality, '1080P');
    expect(s.sizeText, '1.4 GB');
    expect(s.detailText, contains('not supported'));
  });

  test('direct stream plays/downloads', () {
    final s = StreamItem.fromJson('Addon', {
      'url': 'https://example.com/Movie%202026.mkv',
      'behaviorHints': {'filename': 'Movie 2026.mkv'},
    });
    expect(s.isDirect, isTrue);
    expect(s.fileNameHint, 'Movie 2026.mkv');
    expect(s.requestHeaders, isEmpty);
  });

  test('proxyHeaders request parsed for playback', () {
    final s = StreamItem.fromJson('Comet', {
      'url': 'https://comet.example/playback/abc',
      'behaviorHints': {
        'filename': 'Movie.mkv',
        'proxyHeaders': {
          'request': {'User-Agent': 'UA/1', 'Referer': 'https://x/'}
        },
      },
    });
    expect(s.requestHeaders, {'User-Agent': 'UA/1', 'Referer': 'https://x/'});
  });

  test('m3u parse with logos and groups', () {
    final channels = Api.parseM3u('''
#EXTM3U
#EXTINF:-1 tvg-logo="https://x/logo.png" group-title="News",Channel One
https://x/one.m3u8
#EXTINF:-1,Channel Two
https://x/two.m3u8
''');
    expect(channels.length, 2);
    expect(channels.first.logo, 'https://x/logo.png');
    expect(channels.first.group, 'News');
  });

  test('manifest url normalisation', () {
    expect(Api.normalizeManifestUrl('example.com/addon'),
        'https://example.com/addon/manifest.json');
    expect(Api.normalizeManifestUrl('https://x/manifest.json'),
        'https://x/manifest.json');
  });

  test('tv mode override logic', () {
    final tv = TvController.instance;
    tv.detectedTv = true;
    tv.mode = TvMode.auto;
    expect(tv.isTv, isTrue);
    tv.mode = TvMode.off;
    expect(tv.isTv, isFalse);
    tv.detectedTv = false;
    tv.mode = TvMode.on;
    expect(tv.isTv, isTrue);
    tv.mode = TvMode.auto;
  });

  test('phone import merge dedupes and newest continue wins', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Store.instance;
    await store.init();
    await store.addProvider(
        const Provider(name: 'A', manifestUrl: 'https://a/manifest.json'));
    final counts = await store.mergePayload({
      'providers': [
        {'name': 'A', 'manifestUrl': 'https://a/manifest.json'},
        {'name': 'B', 'manifestUrl': 'https://b/manifest.json'},
      ],
      'myList': [
        {'id': 'tt1', 'type': 'movie', 'name': 'One'},
        {'id': 'tt1', 'type': 'movie', 'name': 'One'},
      ],
      'continueWatching': [
        {
          'id': 'tt1',
          'type': 'movie',
          'name': 'One',
          'positionSec': 600,
          'durationSec': 3600,
          'updatedAt': 2000,
        },
      ],
      'm3uUrl': 'https://x/list.m3u',
      'settings': {'aspectMode': 'Fill'},
    });
    expect(counts['providers'], 1);
    expect(counts['myList'], 1);
    expect(counts['liveTv'], 1);
    expect(store.providers.length, 2);
    expect(store.m3uUrl, 'https://x/list.m3u');
    expect(store.aspectMode, 'Fill');
    // Older continue entry must not overwrite newer.
    await store.mergePayload({
      'continueWatching': [
        {
          'id': 'tt1',
          'type': 'movie',
          'name': 'One',
          'positionSec': 60,
          'durationSec': 3600,
          'updatedAt': 1000,
        },
      ],
    });
    expect(store.continueFor('tt1')!.positionSec, 600);
    // Export round-trips providers.
    expect((store.exportPayload()['providers'] as List).length, 2);
  });
  test('stremio:// manifest URL normalizes', () {
    expect(Api.normalizeManifestUrl('stremio://example.com/addon'),
        'https://example.com/addon/manifest.json');
  });

  test('string-encoded numbers parse instead of crashing', () {
    final e = Episode.fromJson({'id': 'tt1:1:2', 'season': '1', 'number': '2'});
    expect(e.season, 1);
    expect(e.number, 2);
    final c = ContinueEntry.fromJson({
      'id': 'tt1',
      'positionSec': '90',
      'durationSec': '3600',
      'updatedAt': '123',
    });
    expect(c.positionSec, 90);
  });

  test('writer + quality height parse', () {
    final m = MetaItem.fromJson({
      'id': 'tt1',
      'type': 'movie',
      'name': 'X',
      'director': ['D'],
      'writer': 'W',
      'cast': ['C'],
    });
    expect(m.writer, ['W']);
    expect(m.toJson()['writer'], ['W']);
    const s =
        StreamItem(providerName: 'A', name: 'Movie 2K', url: 'https://x/a.mkv');
    expect(s.qualityHeight, 1440);
    expect(s.qualityLabel, '2K');
  });
}
