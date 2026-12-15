import 'models.dart';

/// Playback preferences helpers: language matching, seek duration,
/// next-episode / best-stream picking. Pure Dart so it is unit-testable.

class LanguageOption {
  final String code; // ISO 639-1, or 'none'
  final String label;
  final List<String> aliases; // ISO 639-2/3 + common names, lowercase
  const LanguageOption(this.code, this.label, this.aliases);
}

const kNoLanguage = 'none';

const kLanguages = <LanguageOption>[
  LanguageOption('en', 'English', ['eng', 'english']),
  LanguageOption('sv', 'Swedish', ['swe', 'swedish', 'svenska']),
  LanguageOption('ar', 'Arabic', ['ara', 'arabic']),
  LanguageOption('so', 'Somali', ['som', 'somali']),
  LanguageOption('es', 'Spanish', ['spa', 'spanish', 'espanol', 'español']),
  LanguageOption('fr', 'French', ['fra', 'fre', 'french']),
  LanguageOption('de', 'German', ['deu', 'ger', 'german']),
  LanguageOption('it', 'Italian', ['ita', 'italian']),
  LanguageOption('pt', 'Portuguese', ['por', 'portuguese']),
  LanguageOption('nl', 'Dutch', ['nld', 'dut', 'dutch']),
  LanguageOption('da', 'Danish', ['dan', 'danish', 'dansk']),
  LanguageOption('no', 'Norwegian', ['nor', 'nob', 'nno', 'norwegian']),
  LanguageOption('fi', 'Finnish', ['fin', 'finnish']),
  LanguageOption('tr', 'Turkish', ['tur', 'turkish']),
  LanguageOption('fa', 'Persian', ['fas', 'per', 'persian', 'farsi']),
  LanguageOption('ur', 'Urdu', ['urd', 'urdu']),
  LanguageOption('hi', 'Hindi', ['hin', 'hindi']),
  LanguageOption('ja', 'Japanese', ['jpn', 'japanese']),
  LanguageOption('ko', 'Korean', ['kor', 'korean']),
  LanguageOption('zh', 'Chinese', ['zho', 'chi', 'chinese']),
  LanguageOption('ru', 'Russian', ['rus', 'russian']),
  LanguageOption('pl', 'Polish', ['pol', 'polish']),
];

bool isValidLanguageCode(String? code, {bool allowNone = false}) {
  if (code == null) return false;
  if (allowNone && code == kNoLanguage) return true;
  return kLanguages.any((l) => l.code == code);
}

String languageLabel(String code) {
  if (code == kNoLanguage) return 'None';
  for (final l in kLanguages) {
    if (l.code == code) return l.label;
  }
  return code;
}

/// Normalises a track language tag ('eng', 'en-US', 'English', 'swe')
/// to an ISO 639-1 code from [kLanguages], or null if unknown.
String? normalizeLanguage(String? raw) {
  if (raw == null) return null;
  final v = raw.trim().toLowerCase();
  if (v.isEmpty) return null;
  final primary = v.split(RegExp(r'[-_]')).first;
  for (final l in kLanguages) {
    if (l.code == primary ||
        l.aliases.contains(primary) ||
        l.aliases.contains(v)) {
      return l.code;
    }
  }
  return null;
}

/// True when a track's language/title matches the preferred code.
/// Title fallback catches tracks tagged only by name, e.g. "Swedish 5.1".
bool trackMatchesLanguage(String? language, String? title, String pref) {
  if (pref == kNoLanguage) return false;
  if (normalizeLanguage(language) == pref) return true;
  if (title == null) return false;
  final t = title.toLowerCase();
  for (final l in kLanguages) {
    if (l.code != pref) continue;
    if (t.contains(l.label.toLowerCase())) return true;
    for (final a in l.aliases) {
      if (a.length > 3 && t.contains(a)) return true;
    }
  }
  return false;
}

/// Index of the first track matching [pref], skipping synthetic
/// auto/no entries (id 'auto'/'no'). Null = keep player default.
int? pickPreferredTrackIndex(
  List<({String id, String? language, String? title})> tracks,
  String pref,
) {
  if (pref == kNoLanguage) return null;
  for (var i = 0; i < tracks.length; i++) {
    final t = tracks[i];
    if (t.id == 'auto' || t.id == 'no') continue;
    if (trackMatchesLanguage(t.language, t.title, pref)) return i;
  }
  return null;
}

const kSeekOptions = [5, 10, 15, 30];

int parseSeekSeconds(dynamic v, {int fallback = 10}) {
  final n = v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  return kSeekOptions.contains(n) ? n! : fallback;
}

/// Next episode after [currentId] in an already season/number-sorted list.
Episode? nextEpisodeAfter(List<Episode> episodes, String? currentId) {
  if (currentId == null) return null;
  final i = episodes.indexWhere((e) => e.id == currentId);
  if (i < 0 || i + 1 >= episodes.length) return null;
  return episodes[i + 1];
}

const kQualityOptions = [720, 1080, 1440, 2160];

String qualityHeightLabel(int h) => h == 2160
    ? '4K'
    : h == 1440
        ? '2K'
        : '${h}p';

int parsePreferredQuality(dynamic v, {int fallback = 1080}) {
  final n = v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  return kQualityOptions.contains(n) ? n! : fallback;
}

/// Rank: exact preferred height, then highest at/below it, then lowest
/// above it; unknown quality last. CAM/TS penalised, seeders break ties.
int _qualityRank(StreamItem s, int preferredHeight) {
  final h = s.qualityHeight;
  if (h == null) return 100000;
  if (h == preferredHeight) return 0;
  if (h < preferredHeight) return preferredHeight - h;
  return 10000 + (h - preferredHeight);
}

int _compareStreams(StreamItem a, StreamItem b, int preferredHeight) {
  final cam = (a.isCamLike ? 1 : 0).compareTo(b.isCamLike ? 1 : 0);
  if (cam != 0) return cam;
  final rank = _qualityRank(a, preferredHeight)
      .compareTo(_qualityRank(b, preferredHeight));
  if (rank != 0) return rank;
  return b.seeders.compareTo(a.seeders);
}

/// Stremio-like Play pick: best direct stream at the preferred quality
/// (default 1080p). Hash-only streams never auto-pick.
StreamItem? pickPlayStream(
  List<StreamItem> streams, {
  int preferredHeight = 1080,
  String? providerName,
}) {
  var direct = streams.where((s) => s.isDirect).toList();
  if (providerName != null) {
    final same = direct.where((s) => s.providerName == providerName).toList();
    if (same.isNotEmpty) direct = same;
  }
  if (direct.isEmpty) return null;
  direct.sort((a, b) => _compareStreams(a, b, preferredHeight));
  return direct.first;
}

/// One best stream per quality height from the same provider, for the
/// in-player quality menu. Sorted ascending by height.
List<StreamItem> qualityOptionsFor(
  List<StreamItem> streams, {
  required String? providerName,
}) {
  final byHeight = <int, StreamItem>{};
  for (final s in streams.where((s) => s.isDirect)) {
    if (providerName != null && s.providerName != providerName) continue;
    final h = s.qualityHeight;
    if (h == null) continue;
    final cur = byHeight[h];
    if (cur == null || _compareStreams(s, cur, h) < 0) byHeight[h] = s;
  }
  final heights = byHeight.keys.toList()..sort();
  return [for (final h in heights) byHeight[h]!];
}

/// Best direct stream for autoplay: same provider first, then preferred
/// quality. Hash-only streams never auto-pick.
StreamItem? pickBestStream(
  List<StreamItem> streams, {
  String? providerName,
  String? quality,
  int preferredHeight = 1080,
}) {
  final direct = streams.where((s) => s.isDirect).toList();
  if (direct.isEmpty) return null;
  int score(StreamItem s) {
    var v = 0;
    if (providerName != null && s.providerName == providerName) v += 2;
    if (quality != null && s.quality == quality) v += 1;
    return v;
  }

  direct.sort((a, b) {
    final byScore = score(b).compareTo(score(a));
    return byScore != 0 ? byScore : _compareStreams(a, b, preferredHeight);
  });
  return direct.first;
}

/// True for external subtitle files libmpv should render itself
/// (styled ASS/SSA via libass) instead of the in-app cue parser.
bool isAssSubtitle(String nameOrUrl) {
  final path = nameOrUrl.split('?').first.toLowerCase();
  return path.endsWith('.ass') || path.endsWith('.ssa');
}

/// Hybrid player routing (v1.4.5): Android/TV plays through native
/// Media3 (ExoPlayer) for smoothness; media_kit/libmpv is the fallback
/// for containers/codecs Media3 handles poorly (MKV, AVI, WMV...),
/// styled ASS/SSA subtitles, and any Media3 playback error.
/// iOS always uses media_kit. Pure so routing is unit-testable.
enum PlayerEngine { media3, mediaKit }

const _mediaKitExtensions = {
  '.mkv',
  '.avi',
  '.wmv',
  '.flv',
  '.mpg',
  '.mpeg',
  '.m2ts',
  '.vob',
  '.rmvb',
  '.ogv',
  '.divx',
};

/// True when [url] should go straight to media_kit on Android.
bool needsMediaKitFallback(String url) {
  final path = url.split('?').first.split('#').first.toLowerCase();
  return _mediaKitExtensions.any(path.endsWith);
}

PlayerEngine playerEngineFor(String url, {required bool isAndroid}) {
  if (!isAndroid) return PlayerEngine.mediaKit;
  return needsMediaKitFallback(url)
      ? PlayerEngine.mediaKit
      : PlayerEngine.media3;
}

/// Aspect modes shown in the player sheet, in display order.
const kAspectModes = ['Fit', 'Fill', 'Stretch', '16:9', '4:3'];

/// Orientation axis names for the player rotation toggle. Vertical
/// allows both portrait directions, horizontal both landscape ones,
/// so the phone can still be flipped either way within the axis.
List<String> playerOrientationNames({required bool portrait}) => portrait
    ? const ['portraitUp', 'portraitDown']
    : const ['landscapeLeft', 'landscapeRight'];
