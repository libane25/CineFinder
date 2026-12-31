import 'package:cinefinder/api.dart';
import 'package:cinefinder/models.dart';
import 'package:cinefinder/screens/player.dart';
import 'package:cinefinder/screens/search.dart';
import 'package:flutter/material.dart';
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
    expect(pickBestStream(streams, providerName: 'Mine', quality: '1080P')?.url,
        'https://x/c.mkv');
    expect(pickBestStream([streams.last]), isNull);
  });

  test('next episode teaser/prefetch timing near the end', () {
    const dur = Duration(minutes: 42);
    expect(shouldPrefetchNext(const Duration(minutes: 20), dur), isFalse);
    expect(shouldPrefetchNext(const Duration(minutes: 40, seconds: 30), dur),
        isTrue);
    expect(shouldShowNextTeaser(const Duration(minutes: 40), dur), isFalse);
    expect(shouldShowNextTeaser(const Duration(minutes: 41, seconds: 30), dur),
        isTrue);
    expect(shouldShowNextTeaser(Duration.zero, Duration.zero), isFalse);
  });

  test('next episode retains watched quality, even manual 4K', () {
    final streams = [
      StreamItem.fromJson('Mine', {'url': 'https://x/a.mkv', 'name': '1080p'}),
      StreamItem.fromJson('Other', {'url': 'https://x/b.mkv', 'name': '2160p'}),
      StreamItem.fromJson('Mine', {'url': 'https://x/c.mkv', 'name': '720p'}),
    ];
    // Watching 4K: retained over same-provider 1080p and TV cap pref.
    expect(
        pickBestStream(streams,
                providerName: 'Mine',
                preferredHeight: 1080,
                retainedHeight: 2160)
            ?.url,
        'https://x/b.mkv');
    // Watching 1080p: same provider + retained height wins.
    expect(
        pickBestStream(streams,
                providerName: 'Mine',
                preferredHeight: 2160,
                retainedHeight: 1080)
            ?.url,
        'https://x/a.mkv');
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
        'playerPortrait': true,
      },
    });
    expect(store.audioLanguage, 'sv');
    expect(store.subtitleLanguage, 'en');
    expect(store.autoplayNext, isFalse);
    expect(store.seekSeconds, 30);
    expect(store.playerPortrait, isTrue);
    final settings = store.exportPayload()['settings'] as Map<String, dynamic>;
    expect(settings['audioLanguage'], 'sv');
    expect(settings['seekSeconds'], 30);
    expect(settings['playerPortrait'], isTrue);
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
    const movie =
        MetaItem(id: 'tt35002927', type: 'movie', name: 'Savvy Sheldon');
    const series =
        MetaItem(id: 'tt6226232', type: 'series', name: 'Young Sheldon');
    final merged = SearchScreen.mergeResults([movie], [series, series]);
    expect(merged.map((m) => m.name), ['Savvy Sheldon', 'Young Sheldon']);
  });

  test('Play pick prefers 1080p, then highest below, then lowest above', () {
    StreamItem s(String q, {String p = 'A', bool hash = false}) => StreamItem(
        providerName: p,
        name: q,
        url: hash ? null : 'https://x/$p-$q.mkv',
        infoHash: hash ? 'abc' : null);
    expect(
        pickPlayStream([s('720p'), s('1080p'), s('2160p')])!.quality, '1080P');
    expect(pickPlayStream([s('480p'), s('720p'), s('2160p')])!.quality, '720P');
    expect(pickPlayStream([s('2160p'), s('1440p')])!.quality, '1440P');
    expect(
        pickPlayStream([s('720p'), s('2160p')], preferredHeight: 2160)!.quality,
        '2160P');
    expect(pickPlayStream([s('1080p', hash: true)]), isNull);
    expect(pickPlayStream([s('1080p CAM'), s('720p')])!.quality, '720P');
  });

  test('Kids Play: best for device, not highest quality number', () {
    StreamItem s(String name, String url) =>
        StreamItem(providerName: 'P', name: name, url: url);
    final streams = [
      s('2160p DV REMUX TrueHD 💾 42 GB', 'https://x/a.mkv'),
      s('1080p x264 AAC 💾 1.4 GB [RD+]', 'https://x/b.mp4'),
      s('720p x264 💾 800 MB', 'https://x/c.mp4'),
      s('1080p HEVC HDR 💾 12 GB uncached', 'https://x/d.mkv'),
      s('1080p CAM', 'https://x/e.mp4'),
    ];
    final ranked = rankKidsStreams(streams, targetHeight: 1080, isTv: false);
    expect(ranked.first.url, 'https://x/b.mp4'); // cached smooth 1080p
    expect(ranked[1].url, 'https://x/c.mp4'); // 720p beats 4K/uncached
    expect(ranked.last.url, 'https://x/e.mp4'); // CAM last
    expect(pickKidsPlayStream(streams, targetHeight: 1080, isTv: true)!.url,
        'https://x/b.mp4');
    // Only-4K title still plays (best available), hash-only never.
    expect(
        pickKidsPlayStream([streams.first], targetHeight: 1080, isTv: false)!
            .url,
        'https://x/a.mkv');
    expect(
        pickKidsPlayStream([
          const StreamItem(providerName: 'P', name: '1080p', infoHash: 'abc')
        ], targetHeight: 1080, isTv: false),
        isNull);
    // Device caps: TV/phone 1080, tall display may use 1440.
    expect(
        kidsTargetHeight(
            preferredHeight: 2160, isTv: true, displayHeightPx: 2160),
        1080);
    expect(
        kidsTargetHeight(
            preferredHeight: 2160, isTv: false, displayHeightPx: 1080),
        1080);
    expect(
        kidsTargetHeight(
            preferredHeight: 2160, isTv: false, displayHeightPx: 1600),
        1440);
    expect(
        kidsTargetHeight(
            preferredHeight: 720, isTv: false, displayHeightPx: 1080),
        720);
  });

  test('quality options: one per height, same provider only', () {
    StreamItem s(String q, String p) =>
        StreamItem(providerName: p, name: q, url: 'https://x/$p-$q.mkv');
    final opts = qualityOptionsFor(
        [s('720p', 'A'), s('1080p', 'A'), s('1080p', 'A'), s('2160p', 'B')],
        providerName: 'A');
    expect(opts.map((e) => e.qualityHeight), [720, 1080]);
    expect(parsePreferredQuality(1440), 1440);
    expect(parsePreferredQuality(999), 1080);
    expect(qualityHeightLabel(2160), '4K');
    expect(qualityHeightLabel(1440), '2K');
  });
  test('best audio: language first, then channels/bitrate/codec', () {
    ({
      String id,
      String? language,
      String? title,
      String? codec,
      int? channels,
      int? bitrate
    }) t(String id, String lang,
            {String? title, String? codec, int? ch, int? br}) =>
        (
          id: id,
          language: lang,
          title: title,
          codec: codec,
          channels: ch,
          bitrate: br
        );
    // English 5.1 beats English stereo and Swedish 7.1.
    expect(
        pickBestAudioTrackIndex([
          t('1', 'eng', codec: 'aac', ch: 2, br: 192000),
          t('2', 'eng', codec: 'ac3', ch: 6, br: 640000),
          t('3', 'swe', codec: 'truehd', ch: 8, br: 4000000),
        ], 'en'),
        1);
    // No language match: best quality overall, no manual pick needed.
    expect(
        pickBestAudioTrackIndex([
          t('1', 'swe', codec: 'aac', ch: 2),
          t('2', 'deu', title: 'German 5.1', codec: 'dts'),
        ], 'en'),
        1);
    // Compatible stereo beats TrueHD/Atmos (Astra both engines
    // failed TrueHD); TrueHD only when alone.
    expect(
        pickBestAudioTrackIndex([
          t('1', 'eng', title: 'English stereo'),
          t('2', 'eng', title: 'English TrueHD Atmos 7.1'),
        ], 'en'),
        0);
    expect(
        pickBestAudioTrackIndex([
          t('2', 'eng', title: 'English TrueHD Atmos 7.1'),
        ], 'en'),
        0);
    expect(isUnsupportedAudioError('NO_UNSUPPORTED_TYPE truehd'), isTrue);
    expect(pickBestAudioTrackIndex([], 'en'), isNull);
  });

  test('portrait video box fits width, never tall-cropped', () {
    final box = portraitVideoBox(screenWidth: 390, screenHeight: 844);
    expect(box.width, 390);
    expect(box.height, closeTo(390 * 9 / 16, 0.01));
    final tall = portraitVideoBox(
        screenWidth: 390, screenHeight: 844, videoAspect: 9 / 16);
    expect(tall.height, lessThanOrEqualTo(844 * 0.62));
  });
  hybridRoutingTests();

  test('auto aspect matches phone, never stretch', () {
    const phone = 19.5 / 9; // tall phone landscape
    expect(autoAspectMode(videoAspect: 2.39, screenAspect: phone), 'Fill');
    expect(autoAspectMode(videoAspect: 16 / 9, screenAspect: phone), 'Fill');
    expect(autoAspectMode(videoAspect: 4 / 3, screenAspect: phone), 'Fit');
    expect(autoAspectMode(videoAspect: 2.76, screenAspect: 16 / 9), 'Fit');
    expect(autoAspectMode(videoAspect: 16 / 9, screenAspect: 16 / 9), 'Fill');
    expect(autoAspectMode(videoAspect: null, screenAspect: phone), 'Fit');
    expect(
        resolvedAspectMode('Stretch', videoAspect: 16 / 9, screenAspect: phone),
        'Stretch');
    expect(resolvedAspectMode('Auto', videoAspect: 4 / 3, screenAspect: phone),
        'Fit');
  });

  test('player orientation: vertical and horizontal axes', () {
    expect(
        playerOrientationNames(portrait: true), ['portraitUp', 'portraitDown']);
    expect(playerOrientationNames(portrait: false),
        ['landscapeLeft', 'landscapeRight']);
    expect(kAspectModes, ['Auto', 'Fit', 'Fill', 'Stretch', '16:9', '4:3']);
  });

  testWidgets('aspect sheet shows all alternatives in landscape',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AspectRatioSheet(selected: 'Fill', onSelected: (m) => picked = m),
      ),
    ));
    for (final mode in kAspectModes) {
      expect(find.text(mode), findsOneWidget, reason: mode);
      // Every alternative is on screen, not cut off below the edge.
      expect(tester.getBottomRight(find.text(mode)).dy, lessThanOrEqualTo(360),
          reason: mode);
    }
    await tester.tap(find.text('Auto'));
    expect(picked, 'Auto');
  });
}

void hybridRoutingTests() {
  test('hybrid routing: Media3 primary, media_kit fallback', () {
    expect(playerEngineFor('https://x/movie.mp4', isAndroid: true),
        PlayerEngine.media3);
    expect(playerEngineFor('https://x/live.m3u8', isAndroid: true),
        PlayerEngine.media3);
    expect(playerEngineFor('https://x/movie.mkv?token=1', isAndroid: true),
        PlayerEngine.mediaKit);
    expect(playerEngineFor('/storage/movie.AVI', isAndroid: true),
        PlayerEngine.mediaKit);
    expect(playerEngineFor('https://x/movie.mp4', isAndroid: false),
        PlayerEngine.mediaKit);
    expect(needsMediaKitFallback('https://x/a.webm'), isFalse);
    // Extensionless Comet/debrid redirect URL, MKV only in filename.
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, filenameHint: 'Movie 2026.mkv'),
        PlayerEngine.mediaKit);
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, isTv: true, filenameHint: 'Movie 2026.mkv'),
        PlayerEngine.media3);
  });

  test('TV: auto quality capped 1080p, MKV hardware via Media3', () {
    expect(effectivePreferredQuality(2160, isTv: true), 1080);
    expect(effectivePreferredQuality(1440, isTv: true), 1080);
    expect(effectivePreferredQuality(720, isTv: true), 720);
    expect(effectivePreferredQuality(2160, isTv: false), 2160);
    expect(playerEngineFor('https://x/movie.mkv', isAndroid: true, isTv: true),
        PlayerEngine.media3);
    expect(playerEngineFor('https://x/movie.avi', isAndroid: true, isTv: true),
        PlayerEngine.mediaKit);
    expect(playerEngineFor('https://x/movie.mkv', isAndroid: true),
        PlayerEngine.mediaKit);
    // 4K/HEVC/HDR/DV MKV -> libmpv first on phone/tablet (v1.4.31:
    // Media3-first sat black on Astra); watchdog swaps on stall.
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true,
            filenameHint: 'Movie.2160p.WEB-DL.DV.HDR.x265.mkv'),
        PlayerEngine.mediaKit);
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, filenameHint: 'Movie.mkv', streamHint: '4K'),
        PlayerEngine.mediaKit);
    // Heavy MP4 -> Media3 hardware first.
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, filenameHint: 'Movie.2160p.HEVC.mp4'),
        PlayerEngine.media3);
    // Extensionless unknown -> libmpv first phone/tablet (sniffs
    // container), Media3 on TV.
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, filenameHint: ''),
        PlayerEngine.mediaKit);
    expect(
        playerEngineFor('https://comet.example/playback/abc',
            isAndroid: true, isTv: true, filenameHint: ''),
        PlayerEngine.media3);
    expect(playerEngineFor('https://x/movie.mp4', isAndroid: true),
        PlayerEngine.media3);
    expect(playerEngineFor('https://x/movie.2160p.avi', isAndroid: true),
        PlayerEngine.mediaKit);
    expect(isHeavyStreamHint('Movie.1080p.x264.mkv'), isFalse);
  });

  test('stall watchdog: metadata loaded but no progress is stalled', () {
    expect(
        playbackAttemptStalled(
            position: Duration.zero,
            startAt: Duration.zero,
            duration: const Duration(hours: 2),
            buffering: true,
            playing: false,
            userPaused: false),
        isTrue);
    expect(
        playbackAttemptStalled(
            position: const Duration(seconds: 30),
            startAt: Duration.zero,
            duration: const Duration(hours: 2),
            buffering: false,
            playing: true,
            userPaused: false),
        isFalse);
    expect(
        playbackAttemptStalled(
            position: Duration.zero,
            startAt: Duration.zero,
            duration: const Duration(hours: 2),
            buffering: false,
            playing: false,
            userPaused: true),
        isFalse);
  });

  test('tiny/wrong source: Bodyguard trailer log case', () {
    final expected =
        expectedPlaybackDuration(type: 'movie', runtime: '129 min');
    expect(expected, const Duration(minutes: 129));
    expect(parseRuntimeMinutes('2h 9m'), 129);
    expect(probeTotalBytes('bytes 0-2047/4310928', null), 4310928);
    expect(
        isTinyOrWrongSource(
            totalBytes: 4310928,
            expected: expected,
            resumeAt: const Duration(seconds: 309)),
        isTrue);
    expect(
        isTinyOrWrongSource(
            duration: const Duration(seconds: 120),
            expected: expected,
            resumeAt: const Duration(seconds: 309)),
        isTrue);
    // Huge file + wrong 120s duration metadata is not tiny.
    expect(
        isTinyOrWrongSource(
            totalBytes: 54500000000,
            duration: const Duration(seconds: 120),
            expected: expected),
        isFalse);
    expect(
        isTinyOrWrongSource(
            totalBytes: 1500 * 1024 * 1024,
            duration: const Duration(hours: 2),
            expected: expected,
            resumeAt: const Duration(seconds: 309)),
        isFalse);
    expect(
        clampResumeStart(const Duration(seconds: 309),
            const Duration(seconds: 120)),
        const Duration(seconds: 110));
    expect(clampResumeStart(const Duration(seconds: 309), Duration.zero),
        const Duration(seconds: 309));
    expect(untriedEngine({PlayerEngine.media3}), PlayerEngine.mediaKit);
    expect(untriedEngine({PlayerEngine.mediaKit}), PlayerEngine.media3);
    expect(
        untriedEngine({PlayerEngine.media3, PlayerEngine.mediaKit}), isNull);
  });

  test('log sanitizes token URL to host + ext only', () {
    final out = sanitizeStreamUrlForLog(
        'https://cdn.example.com/play/SECRETTOKEN?sig=abc',
        filenameHint: 'Movie.mkv');
    expect(out, 'https://cdn.example.com/….mkv');
    expect(out.contains('SECRET'), isFalse);
  });
}
