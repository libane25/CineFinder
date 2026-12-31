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

/// TV auto-play cap: 4K streams lag badly on the 32-bit Google TV
/// Streamer (decode + huge bitrate), so Play/autoplay pick at most
/// 1080p there even if the setting says 4K. Manual source/quality
/// picks are untouched — the user can still choose 4K explicitly.
int effectivePreferredQuality(int preferred, {required bool isTv}) =>
    isTv && preferred > 1080 ? 1080 : preferred;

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

/// TrueHD/Atmos/DTS-HD-only release: Astra libmpv decoder failed
/// and Media3 reported NO_UNSUPPORTED_TYPE (Thunderbolts log
/// 2026-12-31). A compatible track named alongside clears it.
bool streamHasIncompatibleAudioOnly(StreamItem s) {
  final text = '${s.name ?? ''} ${s.title ?? ''} ${s.description ?? ''}'
      .toLowerCase();
  final lossless =
      RegExp(r'truehd|atmos|dts[- ]?hd|dts:x').hasMatch(text);
  if (!lossless) return false;
  final compatible =
      RegExp(r'\baac\b|\bac3\b|eac3|ddp|dolby digital|\bdts\b(?!-?hd)')
          .hasMatch(text);
  return !compatible;
}

bool isUnsupportedAudioError(String message, {String? streamHint}) {
  final text = '$message ${streamHint ?? ''}'.toLowerCase();
  return text.contains('no_unsupported_type') ||
      text.contains('unsupported_type') ||
      (RegExp(r'truehd|atmos|dts[- ]?hd').hasMatch(text) &&
          RegExp(r'decoder|codec|unsupported|failed|error')
              .hasMatch(text));
}

int _compareStreams(StreamItem a, StreamItem b, int preferredHeight) {
  final cam = (a.isCamLike ? 1 : 0).compareTo(b.isCamLike ? 1 : 0);
  if (cam != 0) return cam;
  final audio = (streamHasIncompatibleAudioOnly(a) ? 1 : 0)
      .compareTo(streamHasIncompatibleAudioOnly(b) ? 1 : 0);
  if (audio != 0) return audio;
  // 54.5 GB source buffers forever on home Wi-Fi; sane size wins
  // over a quality tie when an alternative exists.
  final hugeA = (_streamSizeGb(a) ?? 0) > 25 ? 1 : 0;
  final hugeB = (_streamSizeGb(b) ?? 0) > 25 ? 1 : 0;
  if (hugeA != hugeB) return hugeA.compareTo(hugeB);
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

/// Kids Play target: never above what the screen can show. TV and
/// phones cap at 1080p (smooth hardware decode, far smaller files);
/// only a genuinely taller display may use a higher setting.
int kidsTargetHeight({
  required int preferredHeight,
  required bool isTv,
  required double displayHeightPx,
}) {
  if (isTv || displayHeightPx < 1440) {
    return preferredHeight > 1080 ? 1080 : preferredHeight;
  }
  return preferredHeight > 1440 ? 1440 : preferredHeight;
}

double? _streamSizeGb(StreamItem s) {
  final t = s.sizeText;
  if (t == null) return null;
  final parts = t.split(' ');
  final n = double.tryParse(parts.first);
  if (n == null || parts.length < 2) return null;
  return parts[1].startsWith('M') ? n / 1024 : n;
}

/// Device-aware Kids ranking (lower = better). Quality alone picked
/// huge uncached 4K/DV/REMUX files a phone/TV then choked on while a
/// smooth cached 1080p sat below. This weighs, in order: not CAM,
/// height vs the device target, cached/instant availability,
/// container+codec the hardware player handles natively, HDR/DV and
/// lossless-audio risk, and file size for the height. Seeders only
/// break near-ties. Pure Dart so it is unit-testable.
double kidsStreamScore(
  StreamItem s, {
  required int targetHeight,
  required bool isTv,
  String audioLanguage = 'en',
}) {
  final text =
      '${s.providerName} ${s.name ?? ''} ${s.title ?? ''} ${s.description ?? ''} ${s.url ?? ''}'
          .toLowerCase();
  var score = 0.0;
  if (s.isCamLike) score += 100000;

  final h = s.qualityHeight;
  if (h == null) {
    score += 2600; // unknown: below a known 720p, above a 4K gamble
  } else if (h == targetHeight) {
    score += 0;
  } else if (h < targetHeight) {
    score += (targetHeight - h) * 4.0; // 720p for 1080 target: 1440
  } else {
    // Above target costs decode + bandwidth the screen can't show:
    // 4K for a 1080 device must lose to 720p, win only if alone.
    score += 1800 + (h - targetHeight) * 4.0;
  }

  // Availability: cached/instant starts now; uncached can stall for
  // minutes or never arrive — the "some don't work" case.
  final uncached =
      RegExp(r'uncached|not cached|download(ing)?\b|⏳|⌛').hasMatch(text);
  final cached = !uncached &&
      RegExp(r'cached|\[rd\+\]|\[tb\+\]|\[ad\+\]|\[pm\+\]|⚡|instant')
          .hasMatch(text);
  if (uncached) score += 5000;
  if (cached) score -= 1200;

  // Container: MP4/HLS go through native Media3 everywhere; MKV is
  // fine on TV (Media3) but libmpv on phones; legacy containers lag.
  if (RegExp(r'\.(mp4|m4v|m3u8|mpd)(\?|#|$)').hasMatch(text)) {
    score -= 500;
  } else if (text.contains('.webm')) {
    score += 150;
  } else if (text.contains('.mkv')) {
    score += isTv ? 0 : 350;
  } else if (RegExp(r'\.(avi|wmv|flv|mpg|mpeg|vob|divx|rmvb)(\?|#|$)')
      .hasMatch(text)) {
    score += 1800;
  }

  // Video codec: H.264 hardware-decodes on everything; HEVC is fine
  // on modern phones/TV; AV1 hardware is rare on TV boxes.
  if (RegExp(r'x264|h\.?264|avc').hasMatch(text)) {
    score -= 400;
  } else if (RegExp(r'x265|h\.?265|hevc').hasMatch(text)) {
    score += isTv ? 100 : 0;
  } else if (text.contains('av1')) {
    score += isTv ? 1200 : 500;
  } else if (text.contains('vp9')) {
    score += 400;
  }

  // Picture/audio risk: DV/HDR tone-maps badly or lags on weak
  // hardware; REMUX + lossless audio is huge and often silent.
  if (RegExp(r'dolby.?vision|\bdv\b|hdr10\+').hasMatch(text)) score += 900;
  if (RegExp(r'\bhdr\b').hasMatch(text)) score += 350;
  if (text.contains('remux')) score += 1600;
  if (streamHasIncompatibleAudioOnly(s)) score += 6000;
  if (text.contains('aac')) score -= 120;

  // Size sanity for the height: a 25 GB 1080p buffers forever on
  // home Wi-Fi; a 300 MB 1080p is mush. Unknown size is neutral.
  final gb = _streamSizeGb(s);
  if (gb != null && h != null) {
    final softCap = switch (h) {
      <= 480 => 1.2,
      <= 720 => 2.5,
      <= 1080 => 6.0,
      <= 1440 => 10.0,
      _ => 18.0,
    };
    if (gb > softCap) score += (gb - softCap) * 220;
    if (gb > 25) score += 5000; // 54 GB-class: buffer-forever risk
    if (gb < softCap * 0.08) score += 250;
  }

  // Preferred audio language named in the release helps kids most.
  if (audioLanguage != kNoLanguage &&
      trackMatchesLanguage(null, text, audioLanguage)) {
    score -= 250;
  }

  score -= s.seeders.clamp(0, 500) * 0.2;
  return score;
}

/// All direct streams ranked best-first for this device (Kids Play
/// + automatic next-source fallback order). Hash-only never ranks.
List<StreamItem> rankKidsStreams(
  List<StreamItem> streams, {
  required int targetHeight,
  required bool isTv,
  String audioLanguage = 'en',
}) {
  final direct = streams.where((s) => s.isDirect).toList();
  direct.sort((a, b) => kidsStreamScore(a,
          targetHeight: targetHeight, isTv: isTv, audioLanguage: audioLanguage)
      .compareTo(kidsStreamScore(b,
          targetHeight: targetHeight,
          isTv: isTv,
          audioLanguage: audioLanguage)));
  return direct;
}

StreamItem? pickKidsPlayStream(
  List<StreamItem> streams, {
  required int targetHeight,
  required bool isTv,
  String audioLanguage = 'en',
}) {
  final ranked = rankKidsStreams(streams,
      targetHeight: targetHeight, isTv: isTv, audioLanguage: audioLanguage);
  return ranked.isEmpty ? null : ranked.first;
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

/// Netflix-style teaser timing: prefetch the next episode's stream
/// two minutes before the end so Play-next is instant, and surface
/// the teaser card in the last 45 seconds (credits) instead of only
/// after playback has already stopped.
const kNextPrefetchWindow = Duration(seconds: 120);
const kNextTeaserWindow = Duration(seconds: 45);

bool shouldPrefetchNext(Duration position, Duration duration) =>
    duration > Duration.zero &&
    position > Duration.zero &&
    duration - position <= kNextPrefetchWindow;

bool shouldShowNextTeaser(Duration position, Duration duration) =>
    duration > Duration.zero &&
    position > Duration.zero &&
    duration - position <= kNextTeaserWindow;

/// Best direct stream for autoplay/next-episode: the quality the
/// user is actually watching ([retainedHeight], e.g. a manual 4K
/// pick on TV) is retained across episodes first, then same
/// provider, then preferred quality. Hash-only never auto-picks.
StreamItem? pickBestStream(
  List<StreamItem> streams, {
  String? providerName,
  String? quality,
  int preferredHeight = 1080,
  int? retainedHeight,
}) {
  final direct = streams.where((s) => s.isDirect).toList();
  if (direct.isEmpty) return null;
  int score(StreamItem s) {
    var v = 0;
    if (retainedHeight != null && s.qualityHeight == retainedHeight) v += 4;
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

/// Heavy 4K/HEVC/HDR/DV releases. v1.4.30 routed heavy MKV to
/// Media3 first, but on Astra that sat black/not loading (Matroska
/// + HEVC + lossless audio is exactly where ExoPlayer stalls with
/// no error), and the old watchdog only fired when duration was
/// still zero, so libmpv was never tried. MKV therefore goes to
/// media_kit/libmpv first again (the v1.4.29 path that played
/// non-4K on Astra, now with mediacodec-copy hardware decode);
/// heavy MP4/HLS still goes to Media3. Either engine stalling or
/// erroring falls back to the other (player.dart watchdog).
bool isHeavyStreamHint(String hint) => RegExp(
        r'2160p|\b4k\b|\buhd\b|x265|h\.?265|hevc|hdr10|hdr|dolby[ ._-]?vision|\bdv\b|remux',
        caseSensitive: false)
    .hasMatch(hint);

String _extOf(String urlOrName) {
  final path = urlOrName.split('?').first.split('#').first.toLowerCase();
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  return dot > slash ? path.substring(dot) : '';
}

/// Container extension from URL, else filename hint, else ''.
/// Extensionless debrid URLs must not be assumed MP4.
String streamContainerExt(String url, {String? filenameHint}) {
  final fromUrl = _extOf(url);
  if (fromUrl.isNotEmpty) return fromUrl;
  return _extOf(filenameHint ?? '');
}

PlayerEngine playerEngineFor(String url,
    {required bool isAndroid,
    bool isTv = false,
    String? filenameHint,
    String? streamHint}) {
  if (!isAndroid) return PlayerEngine.mediaKit;
  final ext = streamContainerExt(url, filenameHint: filenameHint);
  // Legacy containers libmpv only, heavy or not.
  if (_mediaKitExtensions.contains(ext) && ext != '.mkv') {
    return PlayerEngine.mediaKit;
  }
  if (ext == '.mkv') {
    // TV keeps Media3 hardware Matroska (smooth there); phone/
    // tablet MKV goes libmpv first (see heavy note above).
    return isTv ? PlayerEngine.media3 : PlayerEngine.mediaKit;
  }
  // Known MP4/M4V/HLS/DASH/WebM: Media3 first.
  if (const {'.mp4', '.m4v', '.m3u8', '.mpd', '.webm'}.contains(ext)) {
    return PlayerEngine.media3;
  }
  // Truly unknown extensionless (Comet/debrid redirect, no filename):
  // libmpv first on phone/tablet — it sniffs MP4/MKV itself, while
  // Media3 can sit black guessing. TV keeps Media3 hardware path.
  return isTv ? PlayerEngine.media3 : PlayerEngine.mediaKit;
}

/// Human routing reason for the in-player playback log.
String playerEngineReason(String url,
    {required bool isAndroid,
    bool isTv = false,
    String? filenameHint,
    String? streamHint}) {
  final ext = streamContainerExt(url, filenameHint: filenameHint);
  final heavy =
      isHeavyStreamHint('${filenameHint ?? ''} ${streamHint ?? ''} $url');
  final engine = playerEngineFor(url,
      isAndroid: isAndroid,
      isTv: isTv,
      filenameHint: filenameHint,
      streamHint: streamHint);
  return '${engine.name} first: container=${ext.isEmpty ? 'unknown/extensionless' : ext}'
      '${heavy ? ', heavy 4K/HEVC/HDR hint' : ''}${isTv ? ', TV' : ''}';
}

/// Log-safe stream identity: scheme + host + container extension
/// only. Never the path/query, which carry debrid tokens.
String sanitizeStreamUrlForLog(String url, {String? filenameHint}) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return 'local file';
  final ext = streamContainerExt(url, filenameHint: filenameHint);
  return '${uri.scheme}://${uri.host}/…${ext.isEmpty ? '' : ext}';
}

/// True when an open attempt made no playback progress: position
/// has not advanced past the start point, regardless of whether
/// duration/metadata already loaded. The old watchdog required
/// duration==0, so a stream that loaded metadata then sat black
/// buffering forever never fell back. A user pause (not buffering,
/// duration known, not playing) is not a stall.
bool playbackAttemptStalled({
  required Duration position,
  required Duration startAt,
  required Duration duration,
  required bool buffering,
  required bool playing,
  required bool userPaused,
}) {
  if (userPaused) return false;
  final progressed = position > startAt + const Duration(seconds: 2);
  if (progressed) return false;
  if (buffering || duration == Duration.zero) return true;
  return playing; // playing but position frozen at start
}

/// Aspect modes shown in the player sheet, in display order.
const kAspectModes = ['Auto', 'Fit', 'Fill', 'Stretch', '16:9', '4:3'];

/// Auto aspect: pick Fill only when video and screen shapes are close
/// enough that cropping is small (<=25% shape mismatch, e.g. 2.39:1
/// film or 16:9 series on a tall phone). Wider/narrower than that,
/// Fit keeps the whole picture with bars. Never Stretch/distort.
String autoAspectMode({double? videoAspect, required double screenAspect}) {
  if (videoAspect == null || videoAspect <= 0 || screenAspect <= 0) {
    return 'Fit';
  }
  final ratio = videoAspect > screenAspect
      ? videoAspect / screenAspect
      : screenAspect / videoAspect;
  return ratio <= 1.25 ? 'Fill' : 'Fit';
}

/// Resolve a saved aspect choice to the concrete mode to render.
String resolvedAspectMode(String mode,
        {double? videoAspect, required double screenAspect}) =>
    mode == 'Auto'
        ? autoAspectMode(videoAspect: videoAspect, screenAspect: screenAspect)
        : mode;

/// Orientation axis names for the player rotation toggle. Vertical
/// allows both portrait directions, horizontal both landscape ones,
/// so the phone can still be flipped either way within the axis.
List<String> playerOrientationNames({required bool portrait}) => portrait
    ? const ['portraitUp', 'portraitDown']
    : const ['landscapeLeft', 'landscapeRight'];

bool isIncompatibleAudioCodec(String? codec, String? label) =>
    RegExp(r'truehd|atmos|dts[- ]?hd|dts:x|mlp')
        .hasMatch('${codec ?? ''} ${label ?? ''}'.toLowerCase());

/// Audio track quality score: compatible surround first. TrueHD/
/// Atmos/DTS-HD failed on Astra in both engines, so they rank
/// last when any compatible track exists (still picked if alone).
/// Label hints count when numeric metadata is missing (MKV).
int audioTrackQualityScore({
  String? codec,
  String? label,
  int? channels,
  int? bitrate,
}) {
  final text = '${codec ?? ''} ${label ?? ''}'.toLowerCase();
  var score = 0;
  var ch = channels ?? 0;
  if (ch <= 0) {
    if (text.contains('7.1')) {
      ch = 8;
    } else if (text.contains('5.1')) {
      ch = 6;
    } else if (text.contains('2.0') || text.contains('stereo')) {
      ch = 2;
    }
  }
  score += ch * 100000;
  if (bitrate != null && bitrate > 0) {
    // Cap so a huge-bitrate stereo track cannot beat surround.
    score += bitrate.clamp(0, 90000);
  }
  if (isIncompatibleAudioCodec(codec, label)) score -= 1000000;
  const codecRank = [
    ('eac3', 9000),
    ('ec-3', 9000),
    ('ac3', 8000),
    ('ac-3', 8000),
    ('dts', 7000),
    ('aac', 6000),
    ('flac', 5000),
    ('mp3', 1000),
    ('truehd', 100),
    ('atmos', 100),
  ];
  for (final (name, rank) in codecRank) {
    if (text.contains(name)) {
      score += rank;
      break;
    }
  }
  return score;
}

/// Best audio track: preferred language first, then highest quality
/// (channels/bitrate/codec) within it. If no track matches the
/// language, the best-quality track overall wins, so the user never
/// has to pick manually to get the better audio. Null only when
/// there are no real tracks.
int? pickBestAudioTrackIndex(
  List<
          ({
            String id,
            String? language,
            String? title,
            String? codec,
            int? channels,
            int? bitrate
          })>
      tracks,
  String pref,
) {
  final real = [
    for (var i = 0; i < tracks.length; i++)
      if (tracks[i].id != 'auto' && tracks[i].id != 'no') i
  ];
  if (real.isEmpty) return null;
  final inLanguage = pref == kNoLanguage
      ? const <int>[]
      : real
          .where((i) =>
              trackMatchesLanguage(tracks[i].language, tracks[i].title, pref))
          .toList();
  var pool = inLanguage.isNotEmpty ? inLanguage : real;
  final compatible = pool
      .where((i) =>
          !isIncompatibleAudioCodec(tracks[i].codec, tracks[i].title))
      .toList();
  if (compatible.isNotEmpty) pool = compatible;
  pool.sort((a, b) {
    final sa = audioTrackQualityScore(
        codec: tracks[a].codec,
        label: tracks[a].title,
        channels: tracks[a].channels,
        bitrate: tracks[a].bitrate);
    final sb = audioTrackQualityScore(
        codec: tracks[b].codec,
        label: tracks[b].title,
        channels: tracks[b].channels,
        bitrate: tracks[b].bitrate);
    return sb.compareTo(sa);
  });
  return pool.first;
}

/// Portrait player video box: fit the full width, keep the video's
/// own aspect (16:9 default), never taller than 62% of the screen.
/// Prevents the tall cropped look when Fill was the saved aspect.
({double width, double height}) portraitVideoBox({
  required double screenWidth,
  required double screenHeight,
  double? videoAspect,
}) {
  final aspect = (videoAspect == null || videoAspect <= 0)
      ? 16 / 9
      : videoAspect.clamp(0.5, 2.4);
  var width = screenWidth;
  var height = width / aspect;
  final maxHeight = screenHeight * 0.62;
  if (height > maxHeight) {
    height = maxHeight;
    width = height * aspect;
  }
  return (width: width, height: height);
}

/// Device resolution target from shortest physical screen side:
/// 1280px-wide phone -> 1080, 800px -> 720, 2560px -> 2160.
int deviceTargetHeightFor(double shortestPx) {
  var target = 720;
  for (final q in kQualityOptions) {
    if (q <= shortestPx) target = q;
  }
  return target;
}


/// Parse catalogue runtime ("129 min", "2h 9m", "129") to minutes.
int? parseRuntimeMinutes(String? runtime) {
  if (runtime == null) return null;
  final t = runtime.trim().toLowerCase();
  if (t.isEmpty) return null;
  final hm = RegExp(r'(\d+)\s*h(?:ours?)?\s*(\d+)?').firstMatch(t);
  if (hm != null) {
    return int.parse(hm.group(1)!) * 60 +
        int.parse(hm.group(2) ?? '0');
  }
  final m = RegExp(r'(\d+)').firstMatch(t);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Expected full length for tiny-source detection. Movies use
/// catalogue runtime (default 80 min); episodes at least 15 min.
Duration expectedPlaybackDuration({String? type, String? runtime}) {
  final mins = parseRuntimeMinutes(runtime);
  if (mins != null && mins >= 10) return Duration(minutes: mins);
  return type == 'series'
      ? const Duration(minutes: 20)
      : const Duration(minutes: 80);
}

/// Total bytes from Content-Range ("bytes 0-2047/4310928") or
/// Content-Length. Null when unknown / "*".
int? probeTotalBytes(String? contentRange, String? contentLength) {
  final total = contentRange?.split('/').last.trim();
  final fromRange = total == null ? null : int.tryParse(total);
  if (fromRange != null && fromRange > 0) return fromRange;
  final fromLength = int.tryParse(contentLength?.trim() ?? '');
  return (fromLength != null && fromLength > 0) ? fromLength : null;
}

/// A trailer/sample/wrong endpoint served instead of the film:
/// Wardhere Astra log 2026-12-31, The Bodyguard via Comet was
/// 4,310,928 bytes / 120s with resume at 309s. Detect by tiny
/// total size or duration far below expected / resume point.
bool isTinyOrWrongSource({
  int? totalBytes,
  bool totalKnown = true,
  Duration duration = Duration.zero,
  required Duration expected,
  Duration resumeAt = Duration.zero,
}) {
  if (expected < const Duration(minutes: 15)) return false;
  // <25 MB cannot be a full movie/episode at any sane bitrate.
  if (totalBytes != null && totalBytes < 25 * 1024 * 1024) return true;
  // Huge file with wrong initial duration metadata (54.5 GB MP4
  // reporting 120s, Thunderbolts log) is NOT a trailer.
  if (totalBytes != null && totalBytes >= 25 * 1024 * 1024) {
    return false;
  }
  // Duration alone only rejects once probe total is known/failed;
  // caller defers while preflight is in flight.
  if (!totalKnown) return false;
  if (duration > Duration.zero &&
      duration < const Duration(minutes: 6) &&
      duration < expected ~/ 3) {
    return true;
  }
  // Resume well past the end of a short file = wrong source,
  // not a clamp-and-play case.
  if (duration > Duration.zero &&
      duration < const Duration(minutes: 15) &&
      resumeAt > duration + const Duration(seconds: 30)) {
    return true;
  }
  return false;
}

/// Clamp a resume/seek start inside a known duration. Unknown
/// duration keeps the start (tiny-source guard handles trailers).
Duration clampResumeStart(Duration startAt, Duration duration) {
  if (startAt <= Duration.zero) return Duration.zero;
  if (duration <= Duration.zero) return startAt;
  if (startAt >= duration) {
    final back = duration - const Duration(seconds: 10);
    return back > Duration.zero ? back : Duration.zero;
  }
  return startAt;
}

/// The engine not yet tried for this URL, or null when both tried.
PlayerEngine? untriedEngine(Set<PlayerEngine> tried) {
  for (final e in PlayerEngine.values) {
    if (!tried.contains(e)) return e;
  }
  return null;
}
