/// Data models for CineFinder Android.
///
/// Stream model note: [StreamItem] preserves `infoHash` / `fileIdx` /
/// `sources` exactly as providers return them. This build only plays and
/// downloads direct URL streams; hash-only streams are shown in the list
/// marked unsupported/external so a torrent engine can be wired in later
/// without changing the model or the UI.
library;

String? _s(dynamic v) => v?.toString();
int? _i(dynamic v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
List<String> _strList(dynamic v) =>
    v is List ? v.map((e) => e.toString()).toList() : const [];

class MetaItem {
  final String id;
  final String type; // movie | series
  final String name;
  final String? poster;
  final String? background;
  final String? logo;
  final String? year;
  final String? releaseInfo;
  final double? rating;
  final List<String> genres;
  final String? description;
  final String? runtime;
  final List<String> cast;
  final List<String> director;
  final List<String> writer;
  final String? imdbId;
  final String? certification;

  const MetaItem({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.logo,
    this.year,
    this.releaseInfo,
    this.rating,
    this.genres = const [],
    this.description,
    this.runtime,
    this.cast = const [],
    this.director = const [],
    this.writer = const [],
    this.imdbId,
    this.certification,
  });

  factory MetaItem.fromJson(Map<String, dynamic> j) {
    final genres = _strList(j['genres']).isNotEmpty
        ? _strList(j['genres'])
        : _strList(j['genre']);
    return MetaItem(
      id: _s(j['id']) ?? _s(j['imdb_id']) ?? '',
      type: _s(j['type']) ?? 'movie',
      name: _s(j['name']) ?? 'Untitled',
      poster: _s(j['poster']),
      background: _s(j['background']),
      logo: _s(j['logo']),
      year: _s(j['year']),
      releaseInfo: _s(j['releaseInfo']),
      rating: double.tryParse(_s(j['imdbRating']) ?? ''),
      genres: genres,
      description: _s(j['description']),
      runtime: _s(j['runtime']),
      cast: _strList(j['cast']),
      director: j['director'] is List
          ? _strList(j['director'])
          : (_s(j['director']) == null ? const [] : [_s(j['director'])!]),
      writer: j['writer'] is List
          ? _strList(j['writer'])
          : (_s(j['writer']) == null ? const [] : [_s(j['writer'])!]),
      imdbId: _s(j['imdb_id']) ?? _s(j['id']),
      certification: _s(j['certification']) ??
          _s(j['ageRating']) ??
          _s(j['contentRating']) ??
          _s(j['rated']) ??
          _s(j['certificate']) ??
          _s(j['mpaaRating']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'poster': poster,
        'background': background,
        'logo': logo,
        'year': year,
        'releaseInfo': releaseInfo,
        'imdbRating': rating?.toString(),
        'genres': genres,
        'description': description,
        'runtime': runtime,
        'cast': cast,
        'director': director,
        'writer': writer,
        'imdb_id': imdbId,
        'certification': certification,
      };

  /// Higher-resolution poster variant (metahub serves /small/ by default).
  String? get posterLarge => poster?.replaceFirst('/small/', '/medium/');
  String? get backgroundLarge =>
      background?.replaceFirst('/medium/', '/large/');

  int? get yearInt =>
      int.tryParse((year ?? releaseInfo ?? '').split('-').first.trim());

  String get yearLabel => releaseInfo ?? year ?? '';
}

class Episode {
  final String id; // e.g. tt0903747:1:1
  final String title;
  final int season;
  final int number;
  final String? overview;
  final String? thumbnail;
  final String? released;

  const Episode({
    required this.id,
    required this.title,
    required this.season,
    required this.number,
    this.overview,
    this.thumbnail,
    this.released,
  });

  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
        id: _s(j['id']) ?? '',
        title: _s(j['title']) ?? _s(j['name']) ?? 'Episode',
        season: _i(j['season']) ?? 0,
        number: _i(j['number']) ?? _i(j['episode']) ?? 0,
        overview: _s(j['overview']) ?? _s(j['description']),
        thumbnail: _s(j['thumbnail']),
        released: _s(j['released']) ?? _s(j['firstAired']),
      );
}

class Provider {
  final String name;
  final String manifestUrl;
  final List<String> resources; // stream, subtitles, catalog, meta
  final List<String> types;

  const Provider({
    required this.name,
    required this.manifestUrl,
    this.resources = const [],
    this.types = const [],
  });

  /// Base URL for resource calls: manifest URL minus /manifest.json.
  String get baseUrl =>
      manifestUrl.replaceFirst(RegExp(r'/manifest\.json$'), '');

  bool get hasStreams => resources.contains('stream');
  bool get hasSubtitles => resources.contains('subtitles');

  Map<String, dynamic> toJson() => {
        'name': name,
        'manifestUrl': manifestUrl,
        'resources': resources,
        'types': types,
      };

  factory Provider.fromJson(Map<String, dynamic> j) => Provider(
        name: _s(j['name']) ?? 'Provider',
        manifestUrl: _s(j['manifestUrl']) ?? '',
        resources: _strList(j['resources']),
        types: _strList(j['types']),
      );
}

class StreamItem {
  final String providerName;
  final String? name; // add-on's short label, often contains quality
  final String? title; // release name / description lines
  final String? description;
  final String? url; // direct playable URL, when present
  final String? infoHash; // preserved for a future torrent engine
  final int? fileIdx; // preserved for a future torrent engine
  final List<String> sources; // tracker/source hints, preserved as-is
  final Map<String, dynamic> behaviorHints;

  const StreamItem({
    required this.providerName,
    this.name,
    this.title,
    this.description,
    this.url,
    this.infoHash,
    this.fileIdx,
    this.sources = const [],
    this.behaviorHints = const {},
  });

  factory StreamItem.fromJson(String providerName, Map<String, dynamic> j) =>
      StreamItem(
        providerName: providerName,
        name: _s(j['name']),
        title: _s(j['title']),
        description: _s(j['description']),
        url: _s(j['url']),
        infoHash: _s(j['infoHash']),
        fileIdx: _i(j['fileIdx']),
        sources: _strList(j['sources']),
        behaviorHints: j['behaviorHints'] is Map
            ? Map<String, dynamic>.from(j['behaviorHints'] as Map)
            : const {},
      );

  bool get isDirect => url != null && url!.startsWith('http');

  /// Headers the add-on requires for playback (Stremio
  /// behaviorHints.proxyHeaders.request). Comet/debrid playback
  /// endpoints can 403/stall without these, while a plain download
  /// (which follows redirects with its own UA) still works.
  Map<String, String> get requestHeaders {
    final proxy = behaviorHints['proxyHeaders'];
    if (proxy is! Map) return const {};
    final request = proxy['request'];
    if (request is! Map) return const {};
    return {
      for (final e in request.entries)
        if (e.value != null) '${e.key}': '${e.value}',
    };
  }

  bool get isHashOnly => !isDirect && infoHash != null;

  String get _haystack => '${name ?? ''} ${title ?? ''} ${description ?? ''}';

  String? get quality {
    final m = RegExp(r'(2160p|1440p|1080p|720p|480p|360p|4K|2K|UHD|HDR|CAM|TS)',
            caseSensitive: false)
        .firstMatch(_haystack);
    return m?.group(1)?.toUpperCase();
  }

  /// Vertical resolution for quality picking/switching, null if unknown.
  int? get qualityHeight {
    final m = RegExp(r'(2160|1440|1080|720|480|360)p', caseSensitive: false)
        .firstMatch(_haystack);
    if (m != null) return int.parse(m.group(1)!);
    if (RegExp(r'\b(4K|UHD)\b', caseSensitive: false).hasMatch(_haystack)) {
      return 2160;
    }
    if (RegExp(r'\b2K\b', caseSensitive: false).hasMatch(_haystack)) {
      return 1440;
    }
    return null;
  }

  String get qualityLabel {
    final h = qualityHeight;
    if (h == 2160) return '4K';
    if (h == 1440) return '2K';
    if (h != null) return '${h}p';
    return quality ?? 'Auto';
  }

  bool get isCamLike =>
      RegExp(r'\b(CAM|HDCAM|TS|TELESYNC)\b', caseSensitive: false)
          .hasMatch(_haystack);

  int get seeders => int.tryParse(seedersText?.replaceAll(',', '') ?? '') ?? 0;

  String? get sizeText {
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(GB|MB|GiB|MiB)', caseSensitive: false)
        .firstMatch(_haystack);
    return m == null ? null : '${m.group(1)} ${m.group(2)!.toUpperCase()}';
  }

  String? get seedersText {
    final m = RegExp(r'[👤👥]\s*(\d+)').firstMatch(_haystack) ??
        RegExp(r'(\d+)\s*seeders?', caseSensitive: false).firstMatch(_haystack);
    return m?.group(1);
  }

  /// Headline like the iOS stream cards: provider · quality.
  String get headline {
    final q = quality;
    return q == null ? providerName : '$providerName · $q';
  }

  String get detailText {
    final parts = <String>[];
    final t = (description ?? title ?? name ?? '').trim();
    if (t.isNotEmpty) parts.add(t);
    final meta = <String>[];
    if (sizeText != null) meta.add('💾 $sizeText');
    if (seedersText != null) meta.add('👤 $seedersText');
    if (isHashOnly) meta.add('Torrent stream — not supported in this build');
    if (meta.isNotEmpty) parts.add(meta.join('   '));
    return parts.join('\n');
  }

  /// Filename for engine routing only: '' when unknown, so an
  /// extensionless debrid URL is not misrouted as MP4 (the old
  /// 'video.mp4' default sent unknown MKV to Media3).
  String get routingFileNameHint {
    final fromHints = _s(behaviorHints['filename']);
    if (fromHints != null && fromHints.isNotEmpty) return fromHints;
    if (isDirect) {
      final seg = Uri.tryParse(url!)?.pathSegments.lastOrNull;
      if (seg != null && seg.contains('.')) {
        try {
          return Uri.decodeComponent(seg);
        } catch (_) {
          return seg;
        }
      }
    }
    return '';
  }

  String get fileNameHint {
    final fromHints = _s(behaviorHints['filename']);
    if (fromHints != null && fromHints.isNotEmpty) return fromHints;
    if (isDirect) {
      final seg = Uri.tryParse(url!)?.pathSegments.lastOrNull;
      if (seg != null && seg.contains('.')) {
        try {
          return Uri.decodeComponent(seg);
        } catch (_) {
          return seg;
        }
      }
    }
    return 'video.mp4';
  }
}

class SubtitleOption {
  final String label;
  final String url;
  final String? lang;
  const SubtitleOption({required this.label, required this.url, this.lang});
}

class ContinueEntry {
  final String id;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final int positionSec;
  final int durationSec;
  final String? streamUrl;
  final String? episodeId;
  final int updatedAt;
  final List<String> genres;
  final String? certification;
  final String? providerName;
  final String? streamQuality;
  final String? filenameHint;
  final String? runtime;

  const ContinueEntry({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    required this.positionSec,
    required this.durationSec,
    this.streamUrl,
    this.episodeId,
    required this.updatedAt,
    this.genres = const [],
    this.certification,
    this.providerName,
    this.streamQuality,
    this.filenameHint,
    this.runtime,
  });

  double get progress =>
      durationSec > 0 ? (positionSec / durationSec).clamp(0.0, 1.0) : 0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'poster': poster,
        'background': background,
        'positionSec': positionSec,
        'durationSec': durationSec,
        'streamUrl': streamUrl,
        'episodeId': episodeId,
        'updatedAt': updatedAt,
        'genres': genres,
        'certification': certification,
        'providerName': providerName,
        'streamQuality': streamQuality,
        'filenameHint': filenameHint,
        'runtime': runtime,
      };

  factory ContinueEntry.fromJson(Map<String, dynamic> j) => ContinueEntry(
        id: _s(j['id']) ?? '',
        type: _s(j['type']) ?? 'movie',
        name: _s(j['name']) ?? '',
        poster: _s(j['poster']),
        background: _s(j['background']),
        positionSec: _i(j['positionSec']) ?? 0,
        durationSec: _i(j['durationSec']) ?? 0,
        streamUrl: _s(j['streamUrl']),
        episodeId: _s(j['episodeId']),
        updatedAt: _i(j['updatedAt']) ?? 0,
        genres: _strList(j['genres']),
        certification: _s(j['certification']),
        providerName: _s(j['providerName']),
        streamQuality: _s(j['streamQuality']),
        filenameHint: _s(j['filenameHint']),
        runtime: _s(j['runtime']),
      );
}

class Channel {
  final String name;
  final String url;
  final String? logo;
  final String? group;
  const Channel({required this.name, required this.url, this.logo, this.group});
}
