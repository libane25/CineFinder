import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'kids.dart';
import 'models.dart';

/// Cinemeta catalogue + user-added Stremio add-on providers.
///
/// Verified endpoint shapes (2026-12-13):
///   GET /catalog/{type}/top.json
///   GET /catalog/{type}/top/genre=Action.json
///   GET /catalog/{type}/top/skip=100.json
///   GET /catalog/{type}/top/search=batman.json
///   GET /catalog/{type}/year.json, /catalog/{type}/imdbRating.json
///   GET /meta/{type}/{id}.json  (series meta carries `videos` episodes)
/// Add-on resources:
///   GET {base}/stream/{type}/{id}.json     -> {streams: [...]}
///   GET {base}/subtitles/{type}/{id}.json  -> {subtitles: [{url, lang}]}
class Api {
  static const _cinemeta = 'https://v3-cinemeta.strem.io';
  static final _client = http.Client();
  static const _headers = {'User-Agent': 'CineFinder/1.0 (Android)'};

  static Future<dynamic> _getJson(String url,
      {Duration timeout = const Duration(seconds: 25)}) async {
    final res =
        await _client.get(Uri.parse(url), headers: _headers).timeout(timeout);
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode} for $url');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  static String catalogUrl(
    String type,
    String catalogId, {
    String? genre,
    int skip = 0,
    String? search,
  }) {
    final extras = <String>[];
    if (search != null && search.isNotEmpty) {
      extras.add('search=${Uri.encodeComponent(search)}');
    }
    if (genre != null) extras.add('genre=${Uri.encodeComponent(genre)}');
    if (skip > 0) extras.add('skip=$skip');
    final suffix = extras.isEmpty ? '' : '/${extras.join('&')}';
    return '$_cinemeta/catalog/$type/$catalogId$suffix.json';
  }

  static Future<List<MetaItem>> catalog(
    String type,
    String catalogId, {
    String? genre,
    int skip = 0,
    String? search,
  }) async {
    // Kids build: page deeper so rows still fill after the age<=13
    // filter removes most of a general catalogue page.
    final out = <MetaItem>[];
    final seen = <String>{};
    for (var page = 0; page < (kKidsMode ? 4 : 1); page++) {
      final data = await _getJson(catalogUrl(type, catalogId,
          genre: genre, skip: skip + page * 100, search: search));
      final metasRaw = data is Map ? data['metas'] : null;
      final metas = metasRaw is List ? metasRaw : const [];
      final items = metas
          .whereType<Map>()
          .map((m) => MetaItem.fromJson(Map<String, dynamic>.from(m)))
          .where((m) => m.id.isNotEmpty && seen.add(m.id))
          .toList();
      out.addAll(kidsFilter(items));
      if (!kKidsMode || items.isEmpty || out.length >= 40) break;
    }
    return out;
  }

  /// Single-page Cinemeta title search (no kids deep-paging, no
  /// filtering — caller decides). Used to resolve curated titles.
  static Future<List<MetaItem>> searchCatalog(String type, String query) async {
    final data = await _getJson(catalogUrl(type, 'top', search: query));
    final metasRaw = data is Map ? data['metas'] : null;
    final metas = metasRaw is List ? metasRaw : const [];
    return metas
        .whereType<Map>()
        .map((m) => MetaItem.fromJson(Map<String, dynamic>.from(m)))
        .where((m) => m.id.isNotEmpty)
        .toList();
  }

  static Future<({MetaItem meta, List<Episode> episodes})> meta(
      String type, String id) async {
    final data = await _getJson('$_cinemeta/meta/$type/$id.json');
    final m = Map<String, dynamic>.from((data as Map)['meta'] as Map);
    final videos = m['videos'] is List ? m['videos'] as List : const [];
    final episodes = videos
        .whereType<Map>()
        .map((v) => Episode.fromJson(Map<String, dynamic>.from(v)))
        .where((e) => e.id.isNotEmpty)
        .toList()
      ..sort((a, b) => a.season != b.season
          ? a.season.compareTo(b.season)
          : a.number.compareTo(b.number));
    return (meta: MetaItem.fromJson(m), episodes: episodes);
  }

  /// Normalises a pasted add-on URL to its manifest URL and fetches it.
  static String normalizeManifestUrl(String input) {
    var u = input.trim();
    u = u.replaceFirst('stremio://', 'https://');
    if (!u.startsWith('http')) u = 'https://$u';
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    if (!u.endsWith('/manifest.json')) u = '$u/manifest.json';
    return u;
  }

  static Future<Provider> fetchProvider(String input) async {
    final manifestUrl = normalizeManifestUrl(input);
    final data = await _getJson(manifestUrl);
    if (data is! Map) throw Exception('Not a Stremio add-on manifest');
    final resources = <String>[];
    for (final r
        in data['resources'] is List ? data['resources'] as List : const []) {
      if (r is String) resources.add(r);
      if (r is Map && r['name'] != null) resources.add(r['name'].toString());
    }
    return Provider(
      name: data['name']?.toString() ?? 'Provider',
      manifestUrl: manifestUrl,
      resources: resources,
      types: (data['types'] is List ? data['types'] as List : const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  /// Streams from one provider. Hash-only streams are kept (infoHash/fileIdx
  /// preserved) and rendered as unsupported by the UI; direct URLs play.
  static Future<List<StreamItem>> streams(
      Provider provider, String type, String id) async {
    // Torrentio/debrid add-ons can be slow on first fetch (uncached
    // title, tablet on home Wi-Fi): 45s + one retry on transient
    // network failure instead of silently returning no streams.
    dynamic data;
    for (var attempt = 0;; attempt++) {
      try {
        data = await _getJson('${provider.baseUrl}/stream/$type/$id.json',
            timeout: const Duration(seconds: 45));
        break;
      } catch (e) {
        final transient = e is TimeoutException ||
            e is SocketException ||
            e is http.ClientException;
        if (!transient || attempt >= 1) rethrow;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    final raw = data is Map ? data['streams'] : null;
    final list = raw is List ? raw : const [];
    return list
        .whereType<Map>()
        .map((s) =>
            StreamItem.fromJson(provider.name, Map<String, dynamic>.from(s)))
        .toList();
  }

  static Future<List<SubtitleOption>> subtitles(
      Provider provider, String type, String id) async {
    try {
      final data =
          await _getJson('${provider.baseUrl}/subtitles/$type/$id.json');
      final raw = data is Map ? data['subtitles'] : null;
      final list = raw is List ? raw : const [];
      return list
          .whereType<Map>()
          .map((s) {
            final lang = (s['lang'] ?? s['language'] ?? 'Subtitle').toString();
            return SubtitleOption(
              label: '${provider.name} · $lang',
              url: (s['url'] ?? '').toString(),
              lang: lang,
            );
          })
          .where((s) => s.url.startsWith('http'))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Channel>> fetchM3u(String url) async {
    final res = await _client
        .get(Uri.parse(url), headers: _headers)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return parseM3u(utf8.decode(res.bodyBytes, allowMalformed: true));
  }

  static List<Channel> parseM3u(String text) {
    final channels = <Channel>[];
    String? name, logo, group;
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('#EXTINF')) {
        name = line.contains(',') ? line.split(',').last.trim() : 'Channel';
        logo = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line)?.group(1);
        group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?.group(1);
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        channels.add(Channel(
          name: (name == null || name.isEmpty) ? 'Channel' : name,
          url: line,
          logo: (logo == null || logo.isEmpty) ? null : logo,
          group: (group == null || group.isEmpty) ? null : group,
        ));
        name = logo = group = null;
      }
    }
    return channels;
  }
}
