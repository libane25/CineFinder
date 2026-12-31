import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../cast.dart';
import '../kids.dart';
import '../media3_player.dart';
import '../models.dart';
import '../playback_settings.dart';
import '../store.dart';
import '../tv.dart';
import '../widgets.dart';

class _Cue {
  final Duration start;
  final Duration end;
  final String text;
  const _Cue(this.start, this.end, this.text);
}

/// Fullscreen hybrid player: native Media3 (ExoPlayer) primary on
/// Android/TV for smoothness, media_kit/libmpv fallback for MKV/ASS/
/// errors and always on iOS. Same controls either engine: tap controls,
/// seek, ±10s, speed, aspect modes, brightness/volume swipes, embedded
/// + external subtitles with size/delay, quality switch, resume, PiP,
/// autoplay-next, TV remote.

/// Aspect-ratio picker. Scrollable and compact so every alternative
/// (Auto/Fit/Fill/Stretch/16:9/4:3) is reachable in landscape, where the
/// old fixed Column sheet cut the list off below the screen edge.
class AspectRatioSheet extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelected;
  const AspectRatioSheet(
      {super.key, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              minTileHeight: 44,
              title: Text('Aspect ratio',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            ),
            for (final mode in kAspectModes)
              ListTile(
                autofocus: TvController.instance.isTv && mode == selected,
                selected: TvController.instance.isTv && mode == selected,
                dense: true,
                visualDensity: VisualDensity.compact,
                minTileHeight: 44,
                title: Text(mode),
                subtitle: mode == 'Auto'
                    ? const Text('Matches this phone automatically')
                    : null,
                trailing: mode == selected
                    ? const Icon(Icons.check, color: kAccent)
                    : null,
                onTap: () => onSelected(mode),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }
}

class PlayerScreen extends StatefulWidget {
  final String url;
  final String title;
  final MetaItem? meta;
  final String? episodeId;
  final int startPositionSec;
  final List<SubtitleOption> subtitleOptions;
  final List<Episode> episodes;
  final String? providerName;
  final String? streamQuality;
  final Map<String, String> headers;
  final String? filenameHint;
  final String? streamHint;
  final List<StreamItem> alternatives;

  const PlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.meta,
    this.episodeId,
    this.startPositionSec = 0,
    this.subtitleOptions = const [],
    this.episodes = const [],
    this.providerName,
    this.streamQuality,
    this.headers = const {},
    this.filenameHint,
    this.streamHint,
    this.alternatives = const [],
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('cinefinder/system');
  static const _aspectModes = kAspectModes;
  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  // media_kit is created lazily, only when the fallback engine runs.
  Player? _player;
  VideoController? _controller;
  final List<StreamSubscription<dynamic>> _subs = [];
  final Media3Controller _media3 = Media3Controller();
  PlayerEngine _engine = PlayerEngine.mediaKit;
  bool _forceMediaKit = false; // ASS subtitle / Media3 error fallback
  bool _forceMedia3 = false; // media_kit stall fallback
  Timer? _stallTimer;
  // Engines already tried for the current URL; watchdog/error
  // fallback swaps to the untried engine, then next source.
  final Set<PlayerEngine> _triedEngines = {};
  int _autoSourceFallbacks = 0;
  int _attemptId = 0;
  final Set<String> _tinyRejectedUrls = {};
  Duration _attemptStartAt = Duration.zero;
  final Map<String, int?> _probeTotals = {};
  final Set<String> _preflightDone = {};
  Duration _rawDuration = Duration.zero;
  bool _audioErrorHopped = false;
  bool _userPaused = false;
  bool _playbackFailed = false;
  DateTime? _attemptOpenedAt;
  // Copyable diagnostic log (host only, never token URL/headers).
  final List<String> _playbackLog = [];
  final Stopwatch _logClock = Stopwatch()..start();
  List<EmbeddedTrack> _audioTracks = const [];
  List<EmbeddedTrack> _subtitleTracks = const [];
  final Map<String, AudioTrack> _kitAudioById = {};
  final Map<String, SubtitleTrack> _kitSubById = {};
  String? _pendingEmbeddedSubKey;

  bool _showControls = true;
  bool _tvMenuMode = false; // TV: Up focuses top-bar buttons (quality/subs)
  // One node per top-bar stop (back first), Left/Right move exactly
  // one stop in menu mode instead of geometric traversal landing
  // on seek buttons/slider or nowhere visible.
  final List<FocusNode> _tvMenuNodes = [];
  FocusNode _menuNode(int i) {
    while (_tvMenuNodes.length <= i) {
      _tvMenuNodes.add(FocusNode());
    }
    return _tvMenuNodes[i];
  }

  bool _playing = false;
  bool _buffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _rate = 1.0;
  String _aspect = 'Auto';
  String? _lastMedia3Aspect;
  bool _portrait = false; // vertical (true) vs horizontal player
  double _brightness = 0.6;
  bool _brightnessTouched = false; // swipe set a window override
  double? _videoAspect;
  String? _selectedAudioId;
  bool _userPickedAudio = false;
  double _volume = 100;
  String? _indicator;
  Timer? _hideTimer;
  Timer? _indicatorTimer;
  Timer? _saveTimer;

  late String _url;
  late String _title;
  String? _episodeId;
  late List<SubtitleOption> _subtitleOptions;
  String? _providerName;
  String? _streamQuality;
  Map<String, String> _headers = const {};
  String? _filenameHint;
  String? _streamHint;
  Duration? _pendingSeek;
  String? _switchFromUrl;
  Duration _switchFromPosition = Duration.zero;
  bool _appliedTrackPrefs = false;
  bool _externalAssActive = false;

  // Netflix-style next-episode state: stream prefetched near the
  // end, teaser card in the credits, Play-next anytime.
  late List<StreamItem> _alternatives;
  // Kids auto-fallback: URLs already tried for this episode and how
  // many automatic source hops were used (capped, no loop).
  final Set<String> _triedUrls = {};
  Episode? _nextEpisode; // episode the resolved stream belongs to
  StreamItem? _nextStream;
  List<StreamItem> _nextAlternatives = const [];
  List<SubtitleOption> _nextSubs = const [];
  bool _resolvingNext = false;
  String? _nextError;
  bool _teaserVisible = false;
  bool _teaserDismissed = false; // per episode; also stops autoplay
  bool _completed = false;
  bool _playNextWhenReady = false;
  final FocusNode _teaserPlayNode = FocusNode();
  final FocusNode _teaserDismissNode = FocusNode();

  Episode? get _upNext => nextEpisodeAfter(widget.episodes, _episodeId);

  // Session choices retained across episodes (and quality switches):
  // audio language/label and subtitle off/embedded/provider choice.
  // Quality retention lives in _streamQuality/_providerName plus the
  // retained-height stream pick.
  String? _sessionAudioLanguage;
  String? _sessionAudioLabel;
  bool _sessionSubtitleOff = false;
  String? _sessionSubtitleLanguage;
  String? _sessionSubtitleLabel;
  bool _sessionSubtitleIsProvider = false;

  List<_Cue> _cues = const [];
  String? _subtitleLabel;
  double _subtitleSize = 20;
  double _subtitleDelay = 0; // seconds, + = subtitles later

  @override
  void initState() {
    super.initState();
    _aspect = _aspectModes.contains(Store.instance.aspectMode)
        ? Store.instance.aspectMode
        : 'Auto';
    _url = widget.url;
    _title = widget.title;
    _episodeId = widget.episodeId;
    _subtitleOptions = widget.subtitleOptions;
    _providerName = widget.providerName;
    _streamQuality = widget.streamQuality;
    _headers = widget.headers;
    _filenameHint = widget.filenameHint;
    _streamHint = widget.streamHint;
    _alternatives = widget.alternatives;
    _triedUrls.add(widget.url);
    _portrait = !TvController.instance.isTv && Store.instance.playerPortrait;
    WidgetsBinding.instance.addObserver(this);
    // Pause local playback only once a Cast session really starts.
    CastSupport.listen(
      onCasting: (device) {
        if (!mounted) return;
        _pause();
        _showIndicator(device == null ? 'Casting' : 'Casting to $device');
      },
      onFailed: () {
        if (mounted) _showIndicator('Chromecast connection failed');
      },
    );
    _applyOrientation();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WakelockPlus.enable();

    _media3.state.addListener(_onMedia3State);
    _media3.onTracks = (audio, subtitle) {
      if (_engine != PlayerEngine.media3 || !mounted) return;
      _audioTracks = audio;
      _subtitleTracks = subtitle;
      for (final t in audio) {
        if (t.selected) _selectedAudioId = t.id;
      }
      _applyTrackPrefs();
    };
    _media3.onError = (message, position) {
      if (!mounted || _engine != PlayerEngine.media3) return;
      // Smooth engine failed (codec/container): fall back to libmpv
      // at the same position instead of showing a dead player.
      _switchFromUrl = null;
      final msg =
          message.length > 90 ? '${message.substring(0, 90)}…' : message;
      _log('Media3 error at ${position.inSeconds}s: $message');
      if (_handleUnsupportedAudio(message)) {
        return;
      } else if (!_triedEngines.contains(PlayerEngine.mediaKit)) {
        _showIndicator('Media3 error: $msg — switching player…');
        _switchToMediaKit(at: position);
      } else {
        _playbackDeadEnd('Media3 error: $message');
      }
    };
    _media3.onVideoSize = (w, h) {
      if (mounted && w > 0 && h > 0) {
        setState(() => _videoAspect = w / h);
      }
    };
    _media3.onCompleted = () {
      if (_engine == PlayerEngine.media3) _onCompleted();
    };

    if (TvController.instance.isTv) {
      HardwareKeyboard.instance.addHandler(_onTvHardwareKey);
    }
    _openCurrent(
        startAt: widget.startPositionSec > 5
            ? Duration(seconds: widget.startPositionSec)
            : Duration.zero);
    _loadSessionSubtitle();
    _scheduleHide();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _save();
      _onPositionTick();
    });
  }

  /// Lock to the chosen axis (both directions within it), so the
  /// player supports vertical and horizontal viewing.
  void _applyOrientation() {
    SystemChrome.setPreferredOrientations(_portrait
        ? [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]
        : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  }

  void _toggleOrientation() {
    setState(() => _portrait = !_portrait);
    Store.instance.setPlayerPortrait(_portrait);
    _applyOrientation();
    _showIndicator(_portrait ? 'Vertical' : 'Horizontal');
    _scheduleHide();
  }

  /// Hand brightness back to the system. Without this the window
  /// override sticks to the whole app and Android refuses system
  /// brightness changes ("controlled by CineFinder").
  void _resetBrightness() {
    if (!_brightnessTouched) return;
    _brightnessTouched = false;
    _channel.invokeMethod('setBrightness', -1).catchError((_) => null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app (home/PiP/recents) and coming back both return
    // brightness to the system slider; swipe again to re-set it.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.resumed) {
      _resetBrightness();
    }
  }

  void _onMedia3State() {
    if (!mounted || _engine != PlayerEngine.media3) return;
    final st = _media3.state.value;
    final changed = st.playing != _playing ||
        st.buffering != _buffering ||
        (st.duration > Duration.zero && st.duration != _duration);
    _playing = st.playing;
    // STATE_IDLE/READY before metadata reports buffering=false;
    // keep Loading visible until duration/progress is real.
    _buffering = st.buffering ||
        (st.duration == Duration.zero && !_completed && !_userPaused);
    _position = st.position;
    if (st.duration > Duration.zero) {
      if (st.duration != _rawDuration) {
        _log('media3 duration=${st.duration.inSeconds}s '
            'buffered=${st.buffered.inSeconds}s pos=${st.position.inSeconds}s');
      }
      _rawDuration = st.duration;
      _checkDurationMismatch(st.duration);
      _duration = _trustedDuration(st.duration);
    }
    // Rebuilding the whole player tree 2-4x/sec (controls, sheets,
    // platform-view overlay) stutters video on weak TV hardware.
    // Only rebuild when something visible can change: controls up,
    // play/buffer flip, or external subtitle cue timing.
    _onPositionTick();
    if (changed || _showControls || _cues.isNotEmpty) {
      setState(() {});
    }
  }

  /// Create media_kit (libmpv) on first fallback/iOS use.
  void _ensureMediaKit() {
    if (_player != null) return;
    final player = Player();
    _player = player;
    _controller = VideoController(player,
        configuration: VideoControllerConfiguration(
          // auto-safe refuses some 4K HEVC on TV -> software decode
          // lag. mediacodec-copy forces hardware decode when mpv is
          // the fallback engine.
          // Android: force hardware decode in fallback too;
          // auto-safe refuses some 4K HEVC -> software/error.
          hwdec: Platform.isAndroid ? 'mediacodec-copy' : null,
        ));
    _subs.add(player.stream.playing.listen((v) {
      if (mounted && _engine == PlayerEngine.mediaKit) {
        setState(() => _playing = v);
      }
    }));
    _subs.add(player.stream.buffering.listen((v) {
      if (mounted && _engine == PlayerEngine.mediaKit) {
        setState(() =>
            _buffering = v || (_duration == Duration.zero && !_userPaused));
      }
    }));
    _subs.add(player.stream.position.listen((v) {
      if (!mounted || _engine != PlayerEngine.mediaKit) return;
      final secondChanged = v.inSeconds != _position.inSeconds;
      _position = v;
      if (secondChanged) _onPositionTick();
      if (secondChanged && (_showControls || _cues.isNotEmpty)) {
        setState(() {});
      }
    }));
    _subs.add(player.stream.duration.listen((v) async {
      if (_engine != PlayerEngine.mediaKit) return;
      if (v != _rawDuration && v > Duration.zero) {
        _log('mediaKit duration=${v.inSeconds}s pos=${_position.inSeconds}s');
      }
      _rawDuration = v;
      _checkDurationMismatch(v);
      if (mounted) setState(() => _duration = _trustedDuration(v));
      if (_pendingSeek != null && v > Duration.zero) {
        final target = _pendingSeek!;
        _pendingSeek = null;
        _switchFromUrl = null;
        await player.seek(clampResumeStart(target, v));
      }
    }));
    _subs.add(player.stream.error.listen((e) {
      if (!mounted || _engine != PlayerEngine.mediaKit) return;
      if (_switchFromUrl != null) {
        final back = _switchFromUrl!;
        _switchFromUrl = null;
        setState(() => _url = back);
        _forceMediaKit = false;
        _openCurrent(startAt: _switchFromPosition);
        _showIndicator('Quality switch failed — back to previous source');
      } else if (_handleUnsupportedAudio('$e')) {
        return;
      } else if (Platform.isAndroid &&
          !_triedEngines.contains(PlayerEngine.media3)) {
        _log('media_kit error: $e — switching to Media3');
        _showIndicator('Switching player…');
        _openEngine(PlayerEngine.media3, reason: 'media_kit error');
      } else {
        _log('media_kit error: $e');
        _playbackDeadEnd('media_kit error: $e');
      }
    }));
    _subs.add(player.stream.tracks.listen(_onKitTracks));
    _subs.add(player.stream.track.listen((track) {
      if (mounted && _engine == PlayerEngine.mediaKit) {
        _selectedAudioId = track.audio.id;
      }
    }));
    _subs.add(player.stream.completed.listen((done) {
      if (done && _engine == PlayerEngine.mediaKit) _onCompleted();
    }));
  }

  void _log(String msg) {
    final t = (_logClock.elapsedMilliseconds / 1000).toStringAsFixed(1);
    _playbackLog.add('[$t s] $msg');
    if (_playbackLog.length > 120) _playbackLog.removeAt(0);
  }

  String get _logText => [
        'CineFinder playback log',
        'title: $_title',
        'provider: ${_providerName ?? Uri.tryParse(_url)?.host ?? '?'} '
            'quality: ${_streamQuality ?? '?'}',
        'stream: ${sanitizeStreamUrlForLog(_url, filenameHint: _filenameHint)}',
        'filename: ${(_filenameHint == null || _filenameHint!.isEmpty) ? '(unknown)' : _filenameHint} '
            'ext: ${streamContainerExt(_url, filenameHint: _filenameHint)}',
        'headers: ${_headers.keys.join(', ')}',
        ..._playbackLog,
      ].join('\n');

  void _showPlaybackLog() {
    _log('log opened: engine=${_engine.name} playing=$_playing '
        'buffering=$_buffering pos=${_position.inSeconds}s '
        'dur=${_duration.inSeconds}s');
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.92),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                const Expanded(
                  child: Text('Playback log',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _logText));
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                          content: Text('Log copied — paste it in chat')));
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy log'),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
              Flexible(
                child: SingleChildScrollView(
                  child: SelectableText(_logText,
                      style: const TextStyle(fontSize: 12.5, height: 1.45)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Both engines failed/stalled on this URL: hop to the next
  /// untried direct source (cap 3), else stop with Log visible.
  bool _autoNextSource(String why, {Duration? startAt}) {
    if (_autoSourceFallbacks >= 3) return false;
    final ranked = rankKidsStreams(_alternatives,
        targetHeight: 1080, isTv: TvController.instance.isTv);
    for (final cand in ranked) {
      final url = cand.url;
      if (!cand.isDirect || url == null || _triedUrls.contains(url)) {
        continue;
      }
      _triedUrls.add(url);
      _autoSourceFallbacks++;
      _log('auto next source ($why): ${cand.providerName} '
          '${cand.qualityLabel} '
          '${sanitizeStreamUrlForLog(url, filenameHint: cand.routingFileNameHint)}');
      final at = startAt ?? _position;
      setState(() {
        _url = url;
        _providerName = cand.providerName;
        _streamQuality = cand.quality ?? cand.qualityLabel;
        _headers = cand.requestHeaders;
        _filenameHint = cand.routingFileNameHint;
        _streamHint = '${cand.name ?? ''} ${cand.title ?? ''}';
        _appliedTrackPrefs = false;
        _externalAssActive = false;
        _cues = const [];
        _subtitleLabel = null;
        _buffering = true;
        _duration = Duration.zero;
      });
      _forceMediaKit = false;
      _forceMedia3 = false;
      _triedEngines.clear();
      _audioErrorHopped = false;
      _rawDuration = Duration.zero;
      _playbackFailed = false;
      _openCurrent(startAt: at, reason: 'auto next source');
      _loadSessionSubtitle();
      _showIndicator('Trying another source…');
      return true;
    }
    return false;
  }

  Duration get _expectedDuration => expectedPlaybackDuration(
      type: widget.meta?.type, runtime: widget.meta?.runtime);

  /// Trailer/sample/wrong endpoint (e.g. 4.3 MB, 120s for a film,
  /// resume 309s): stop this URL, hop next source from 0, or fail
  /// clearly. Never clamp-and-play the trailer.
  bool _rejectTinySource(String why) {
    if (!_tinyRejectedUrls.add(_url)) return true;
    _log('TINY/WRONG SOURCE rejected: $why '
        'expected=${_expectedDuration.inMinutes}min '
        'provider=${_providerName ?? Uri.tryParse(_url)?.host ?? '?'} '
        'quality=${_streamQuality ?? '?'} '
        'filename=${_filenameHint ?? '(unknown)'}');
    _stallTimer?.cancel();
    _media3.stop();
    _player?.pause();
    if (_autoNextSource('tiny/wrong source: $why',
        startAt: Duration.zero)) {
      _showIndicator('Wrong source (trailer/sample) — trying another…');
      return true;
    }
    setState(() {
      _playbackFailed = true;
      _buffering = false;
      _playing = false;
      _showControls = true;
    });
    _showIndicator(
        'Wrong source: trailer/sample only — go back, pick another source');
    return true;
  }

  void _checkDurationMismatch(Duration duration) {
    if (duration <= Duration.zero || widget.meta == null) return;
    final total = _probeTotals[_url];
    if (total != null && total >= 25 * 1024 * 1024) {
      // Huge file, short reported duration = bad metadata, not a
      // trailer. Log once per attempt, keep playing.
      if (_rawDuration != duration) {
        _log('duration metadata suspect: dur=${duration.inSeconds}s '
            'total=$total bytes expected=${_expectedDuration.inMinutes}min '
            '— ignoring duration, not tiny source');
      }
      return;
    }
    if (!_preflightDone.contains(_url) && _url.startsWith('http')) {
      return; // defer until probe total known/failed
    }
    if (isTinyOrWrongSource(
        totalBytes: total,
        duration: duration,
        expected: _expectedDuration,
        resumeAt: _attemptStartAt)) {
      _rejectTinySource(
          'duration=${duration.inSeconds}s total=${total ?? '?'} '
          'resume=${_attemptStartAt.inSeconds}s');
    }
  }

  /// Duration to trust for UI/save/teaser: a short duration on a
  /// huge file is metadata noise, treat as unknown.
  Duration _trustedDuration(Duration raw) {
    final total = _probeTotals[_url];
    if (widget.meta != null &&
        total != null &&
        total >= 25 * 1024 * 1024 &&
        raw > Duration.zero &&
        raw < _expectedDuration ~/ 3) {
      return Duration.zero;
    }
    return raw;
  }

  void _playbackDeadEnd(String why) {
    _log('FAILED both engines: $why — tap Log, copy, send');
    _probeStream(_url, _engine);
    if (_autoNextSource(why)) return;
    setState(() {
      _playbackFailed = true;
      _buffering = false;
      _showControls = true;
    });
    _showIndicator('Playback failed — tap Log (top) and copy it');
  }

  /// Open [_url] on the right engine, preserving position/rate/volume.
  void _openCurrent(
      {Duration startAt = Duration.zero, String reason = 'open'}) {
    startAt = clampResumeStart(startAt, _duration);
    _attemptStartAt = startAt;
    final attempt = ++_attemptId;
    _engine = _forceMediaKit
        ? PlayerEngine.mediaKit
        : _forceMedia3
            ? PlayerEngine.media3
            : playerEngineFor(_url,
                isAndroid: Platform.isAndroid,
                isTv: TvController.instance.isTv,
                filenameHint: _filenameHint,
                streamHint: '$_streamQuality $_streamHint');
    _triedEngines.add(_engine);
    _attemptOpenedAt = DateTime.now();
    _userPaused = false;
    _log(
        'open ($reason) engine=${_engine.name} '
        'routing=${playerEngineReason(_url, isAndroid: Platform.isAndroid, isTv: TvController.instance.isTv, filenameHint: _filenameHint, streamHint: '$_streamQuality $_streamHint')} '
        'provider=${_providerName ?? Uri.tryParse(_url)?.host ?? '?'} '
        'quality=${_streamQuality ?? '?'} '
        'filename=${(_filenameHint == null || _filenameHint!.isEmpty) ? '(unknown)' : _filenameHint} '
        'host=${sanitizeStreamUrlForLog(_url, filenameHint: _filenameHint)} '
        'start=${startAt.inSeconds}s tried=${_triedEngines.map((e) => e.name).join(',')}');
    _preflightProbe(attempt);
    _armStallWatchdog(startAt);
    _audioTracks = const [];
    _subtitleTracks = const [];
    _selectedAudioId = null;
    _videoAspect = null;
    _buffering = true;
    if (startAt > Duration.zero) _position = startAt;
    final store = Store.instance;
    if (_engine == PlayerEngine.media3) {
      _player?.pause();
      _media3.open(
        _url,
        startAt: startAt,
        // Adaptive (HLS/DASH) cap on TV; single-track 4K still plays
        // (Media3 exceeds constraints when nothing else exists).
        maxVideoHeight: TvController.instance.isTv ? 1080 : null,
        headers: _effectiveHeaders,
        filenameHint: _filenameHint,
        audioLanguage: store.audioLanguage,
        subtitleLanguage: store.subtitleLanguage == kNoLanguage
            ? null
            : store.subtitleLanguage,
      );
      _lastMedia3Aspect = _aspect == 'Auto' ? 'Fit' : _aspect;
      _media3.setAspect(_lastMedia3Aspect!);
      _media3.setRate(_rate);
      _media3.setVolume(_volume / 100);
    } else {
      _media3.stop();
      _ensureMediaKit();
      _pendingSeek = startAt > Duration.zero ? startAt : null;
      _player!.open(Media(_url, httpHeaders: _effectiveHeaders));
      _player!.setRate(_rate);
      _player!.setVolume(_volume);
    }
    if (mounted) setState(() {});
  }

  /// Add-on proxy headers plus the same UA the downloader uses
  /// (download played while stream sat black: redirect endpoints
  /// treat mpv/ExoPlayer default UAs differently).
  Map<String, String> get _effectiveHeaders {
    if (!_url.startsWith('http')) return const {};
    final hasUa = _headers.keys.any((k) => k.toLowerCase() == 'user-agent');
    return {
      if (!hasUa) 'User-Agent': 'CineFinder/1.0 (Android)',
      ..._headers,
    };
  }

  /// Concurrent range probe for movie/episode http sources: a
  /// tiny total (trailer/sample) is rejected in ~1s instead of
  /// stalling 10s seeking past its end. Probe failure never
  /// blocks playback.
  Future<void> _preflightProbe(int attempt) async {
    final url = _url;
    if (widget.meta == null || !url.startsWith('http')) return;
    final ext = streamContainerExt(url, filenameHint: _filenameHint);
    if (ext == '.m3u8' || ext == '.mpd') return;
    try {
      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(url))
          ..headers.addAll(_effectiveHeaders)
          ..headers['Range'] = 'bytes=0-2047';
        final resp =
            await client.send(req).timeout(const Duration(seconds: 5));
        await resp.stream
            .drain<void>()
            .timeout(const Duration(seconds: 3), onTimeout: () {});
        if (!mounted || attempt != _attemptId || _url != url) return;
        final total = probeTotalBytes(resp.headers['content-range'],
            resp.headers['content-length']);
        _probeTotals[url] = total;
        _preflightDone.add(url);
        _log('preflight: HTTP ${resp.statusCode} '
            'type=${resp.headers['content-type'] ?? '?'} '
            'total=${total ?? '?'} bytes');
        if (total != null &&
            isTinyOrWrongSource(
                totalBytes: total,
                expected: _expectedDuration,
                resumeAt: _attemptStartAt)) {
          _rejectTinySource('total=$total bytes');
        } else if (_rawDuration > Duration.zero) {
          _checkDurationMismatch(_rawDuration);
          if (mounted) {
            setState(() => _duration = _trustedDuration(_rawDuration));
          }
        }
      } finally {
        client.close();
      }
    } catch (e) {
      _preflightDone.add(url);
      if (mounted && attempt == _attemptId && _url == url) {
        _log('preflight failed (ignored): $e');
        if (_rawDuration > Duration.zero) {
          _checkDurationMismatch(_rawDuration);
        }
      }
    }
  }

  /// No-progress watchdog (10s): black 00:00 / Loading forever
  /// with no error. Fires on position not advancing even when
  /// duration already loaded (old version required duration==0
  /// and only ever swapped engine once, so Astra could sit dead).
  /// Swap to the untried engine; both tried -> probe + next
  /// source / Log button dead-end. Re-arms per attempt.
  void _armStallWatchdog(Duration startAt) {
    _stallTimer?.cancel();
    if (!_url.startsWith('http') || !Platform.isAndroid) return;
    final openedUrl = _url;
    final openedEngine = _engine;
    _stallTimer = Timer(const Duration(seconds: 10), () {
      if (!mounted || _url != openedUrl || _engine != openedEngine) return;
      if (_completed) return;
      final stalled = playbackAttemptStalled(
        position: _position,
        startAt: startAt,
        duration: _duration,
        buffering: _buffering,
        playing: _playing,
        userPaused: _userPaused,
      );
      _log('watchdog ${openedEngine.name}: stalled=$stalled '
          'pos=${_position.inSeconds}s dur=${_duration.inSeconds}s '
          'buffering=$_buffering playing=$_playing');
      if (!stalled) return;
      _probeStream(openedUrl, openedEngine);
      final other = untriedEngine(_triedEngines);
      if (other != null) {
        _showIndicator('Not loading — switching player…');
        _openEngine(other, at: startAt, reason: 'stall watchdog');
      } else {
        _playbackDeadEnd('${openedEngine.name} stalled 10s, both tried');
      }
    });
  }

  /// Probe the stream like the downloader (range GET, same
  /// headers); result goes to the playback log (status/type/host
  /// only) so Copy log separates HTTP/debrid failure from
  /// engine/codec stall.
  Future<void> _probeStream(String url, PlayerEngine engine) async {
    try {
      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(url))
          ..headers.addAll(_effectiveHeaders)
          ..headers['Range'] = 'bytes=0-2047';
        final resp =
            await client.send(req).timeout(const Duration(seconds: 10));
        await resp.stream
            .drain<void>()
            .timeout(const Duration(seconds: 5), onTimeout: () {});
        final type = resp.headers['content-type'] ?? '?';
        final host = resp.request?.url.host ?? Uri.parse(url).host;
        final len = resp.headers['content-range'] ??
            resp.headers['content-length'] ??
            '?';
        _log('probe ${engine.name}: HTTP ${resp.statusCode} '
            'type=$type host=$host range/len=$len');
        if (!mounted || _url != url) return;
        _showIndicator(
            'Stream HTTP ${resp.statusCode} · $type · $host · ${engine.name} stalled');
      } finally {
        client.close();
      }
    } catch (e) {
      _log('probe ${engine.name} failed: $e');
      if (!mounted || _url != url) return;
      final msg = '$e';
      _showIndicator(
          'Stream probe failed: ${msg.length > 90 ? '${msg.substring(0, 90)}…' : msg}');
    }
  }

  void _openEngine(PlayerEngine engine,
      {Duration? at, String reason = 'engine switch'}) {
    _forceMediaKit = engine == PlayerEngine.mediaKit;
    _forceMedia3 = engine == PlayerEngine.media3;
    _appliedTrackPrefs = false;
    _openCurrent(startAt: at ?? _position, reason: reason);
  }

  /// Unsupported-audio (TrueHD/Atmos) failure: select a compatible
  /// track if one exists, else hop next source when alternatives
  /// remain (both engines failed it on Astra), else other engine.
  bool _handleUnsupportedAudio(String message) {
    if (!isUnsupportedAudioError(message,
        streamHint: '$_streamHint $_filenameHint')) {
      return false;
    }
    _log('unsupported audio: $message');
    final compatible = _audioTracks
        .where((t) => !isIncompatibleAudioCodec(t.codec, t.label))
        .toList();
    if (compatible.isNotEmpty && !_audioErrorHopped) {
      _audioErrorHopped = true;
      _log('selecting compatible audio: ${compatible.first.codec} '
          '${compatible.first.label ?? ''}');
      _selectAudioTrack(compatible.first);
      _openEngine(_engine, reason: 'compatible audio retry');
      return true;
    }
    final hasAlternative = _alternatives.any((c) =>
        c.isDirect && c.url != null && !_triedUrls.contains(c.url));
    if (hasAlternative && _autoSourceFallbacks < 3) {
      _showIndicator('TrueHD/Atmos unsupported — trying another source…');
      return _autoNextSource('unsupported audio');
    }
    return false;
  }

  /// Fall back to libmpv (ASS subtitles / Media3 error), same position.
  void _switchToMediaKit({Duration? at}) =>
      _openEngine(PlayerEngine.mediaKit, at: at, reason: 'switch mediaKit');

  void _play() {
    if (_engine == PlayerEngine.media3) {
      _media3.play();
    } else {
      _player?.play();
    }
  }

  void _pause() {
    if (_engine == PlayerEngine.media3) {
      _media3.pause();
    } else {
      _player?.pause();
    }
  }

  Future<void> _seekTo(Duration target) async {
    final t = target < Duration.zero ? Duration.zero : target;
    if (_engine == PlayerEngine.media3) {
      await _media3.seek(t);
    } else {
      await _player?.seek(t);
    }
  }

  void _selectAudioTrack(EmbeddedTrack track) {
    _selectedAudioId = track.id;
    if (_engine == PlayerEngine.media3) {
      _media3.setAudioTrack(track.id);
    } else {
      final raw = _kitAudioById[track.id];
      if (raw != null) _player?.setAudioTrack(raw);
    }
  }

  /// Null = embedded subtitles off (external cue overlay unaffected).
  void _selectSubtitleTrack(EmbeddedTrack? track) {
    if (_engine == PlayerEngine.media3) {
      _media3.setSubtitleTrack(track?.id);
    } else if (track == null) {
      _player?.setSubtitleTrack(SubtitleTrack.no());
    } else {
      final raw = _kitSubById[track.id];
      if (raw != null) _player?.setSubtitleTrack(raw);
    }
  }

  int get _seekStep => Store.instance.seekSeconds;

  void _onKitTracks(Tracks tracks) {
    if (_engine != PlayerEngine.mediaKit) return;
    final audio =
        tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final subs =
        tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    _kitAudioById
      ..clear()
      ..addEntries(audio.map((t) => MapEntry(t.id, t)));
    _kitSubById
      ..clear()
      ..addEntries(subs.map((t) => MapEntry(t.id, t)));
    _audioTracks = [
      for (final t in audio)
        EmbeddedTrack(
            id: t.id,
            language: t.language,
            label: t.title,
            codec: t.codec,
            channels: t.channelscount ?? t.audiochannels,
            bitrate: t.bitrate)
    ];
    final video = tracks.video
        .where((t) => t.id != 'auto' && t.id != 'no' && (t.w ?? 0) > 0)
        .firstOrNull;
    if (video != null && (video.h ?? 0) > 0) {
      _videoAspect = video.w! / video.h!;
    }
    _subtitleTracks = [
      for (final t in subs)
        EmbeddedTrack(
            id: t.id, language: t.language, label: t.title, codec: t.codec)
    ];
    _applyTrackPrefs();
  }

  /// Auto-pick the best audio (preferred language, then channels/
  /// bitrate/codec) whenever track info arrives or improves, until
  /// the user picks one manually in the audio menu. Subtitle prefs
  /// apply once. Embedded ASS/SSA is rendered by libmpv directly.
  void _applyTrackPrefs() {
    final audio = _audioTracks;
    if (audio.isNotEmpty) {
      _log('audio tracks: ${audio.map((t) => '${t.codec ?? '?'}${isIncompatibleAudioCodec(t.codec, t.label) ? '(incompatible)' : ''}').join(', ')}');
    }
    final subs = _subtitleTracks;
    final store = Store.instance;
    if (audio.isNotEmpty) {
      // A track the user picked this session (e.g. Swedish 5.1 in
      // episode 1) is retained: exact label first, then best quality
      // in that language. Otherwise best audio in preferred language.
      int? ai;
      if (_userPickedAudio && _sessionAudioLabel != null) {
        final exact = audio.indexWhere((t) => t.label == _sessionAudioLabel);
        if (exact >= 0) ai = exact;
      }
      ai ??= pickBestAudioTrackIndex(
        [
          for (final t in audio)
            (
              id: t.id,
              language: t.language,
              title: t.label,
              codec: t.codec,
              channels: t.channels,
              bitrate: t.bitrate
            )
        ],
        _sessionAudioLanguage ?? store.audioLanguage,
      );
      if (ai != null && audio[ai].id != _selectedAudioId) {
        _selectAudioTrack(audio[ai]);
      }
    }
    if (_appliedTrackPrefs) return;
    if (audio.isEmpty && subs.isEmpty) return;
    _appliedTrackPrefs = true;
    // A subtitle picked in the menu before an engine switch wins.
    final pending = _pendingEmbeddedSubKey;
    if (pending != null) {
      _pendingEmbeddedSubKey = null;
      for (final t in subs) {
        if ('${t.label}|${t.language}|${t.codec}' == pending) {
          _selectSubtitleTrack(t);
          if (mounted) setState(() => _subtitleLabel = t.label ?? 'Embedded');
          return;
        }
      }
    }
    if (_sessionSubtitleOff || _sessionSubtitleIsProvider) {
      // User turned subtitles off, or a provider subtitle is being
      // loaded for this episode: keep embedded ones off (no doubling,
      // and Off stays Off across episodes).
      _selectSubtitleTrack(null);
      return;
    }
    if (_externalAssActive || _cues.isNotEmpty) {
      // External subtitles are showing; keep embedded ones off so
      // they never double up.
      _selectSubtitleTrack(null);
      return;
    }
    final subPref = _sessionSubtitleLanguage ?? store.subtitleLanguage;
    if (subPref == kNoLanguage) {
      _selectSubtitleTrack(null);
    } else {
      final si = pickPreferredTrackIndex(
        [
          for (final t in subs) (id: t.id, language: t.language, title: t.label)
        ],
        subPref,
      );
      if (si != null) {
        // Styled ASS/SSA belongs on libmpv, not Media3.
        final codec = (subs[si].codec ?? '').toLowerCase();
        if (_engine == PlayerEngine.media3 &&
            (codec.contains('ass') || codec.contains('ssa'))) {
          _pendingEmbeddedSubKey =
              '${subs[si].label}|${subs[si].language}|${subs[si].codec}';
          _switchToMediaKit();
          return;
        }
        _selectSubtitleTrack(subs[si]);
        if (mounted) {
          setState(
              () => _subtitleLabel = subs[si].label ?? languageLabel(subPref));
        }
      }
      // No match: keep player default.
    }
  }

  Future<void> _loadSubtitleOption(SubtitleOption opt) async {
    try {
      if (isAssSubtitle(opt.url)) {
        // Styled ASS/SSA renders on libmpv only.
        _externalAssActive = true;
        if (_engine == PlayerEngine.media3) _switchToMediaKit();
        _ensureMediaKit();
        await _player!
            .setSubtitleTrack(SubtitleTrack.uri(opt.url, title: opt.label));
        if (!mounted) return;
        setState(() {
          _cues = const [];
          _subtitleLabel = opt.label;
          _externalAssActive = true;
        });
        _showIndicator('Subtitles: ${opt.label}');
        return;
      }
      final res = await http.get(Uri.parse(opt.url));
      await _loadSubtitleText(
          utf8.decode(res.bodyBytes, allowMalformed: true), opt.label);
    } catch (_) {
      _showIndicator('Could not load subtitles');
    }
  }

  /// Load the subtitle for this episode: the provider subtitle the
  /// user chose last episode (same language), else the preferred
  /// language. Explicit Off and embedded choices load nothing here.
  void _loadSessionSubtitle() {
    if (_sessionSubtitleOff) return;
    if (_sessionSubtitleLanguage != null && !_sessionSubtitleIsProvider) {
      return; // embedded track, applied in _applyTrackPrefs
    }
    final pref = _sessionSubtitleLanguage ?? Store.instance.subtitleLanguage;
    if (pref == kNoLanguage) return;
    for (final opt in _subtitleOptions) {
      if (opt.label == _sessionSubtitleLabel ||
          trackMatchesLanguage(opt.lang, opt.label, pref)) {
        _sessionSubtitleIsProvider = true;
        _sessionSubtitleLanguage = pref;
        _loadSubtitleOption(opt);
        return;
      }
    }
  }

  /// Prefetch + teaser timing, called on position ticks. Cheap:
  /// only setState when the teaser actually appears.
  void _onPositionTick() {
    if (!mounted || _completed) return;
    final next = _upNext;
    if (next == null) return;
    if (shouldPrefetchNext(_position, _duration) &&
        _nextEpisode?.id != next.id &&
        !_resolvingNext) {
      _resolveNext(next);
    }
    if (!_teaserVisible &&
        !_teaserDismissed &&
        shouldShowNextTeaser(_position, _duration)) {
      setState(() => _teaserVisible = true);
      _focusTeaserOnTv();
    }
  }

  void _focusTeaserOnTv() {
    if (!TvController.instance.isTv || _tvMenuMode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _teaserVisible) _teaserPlayNode.requestFocus();
    });
  }

  void _onCompleted() {
    _save();
    _completed = true;
    final next = _upNext;
    if (next == null) return;
    if (Store.instance.autoplayNext && !_teaserDismissed) {
      // Credits already ended: go straight to the next episode
      // (stream was prefetched), no extra countdown wait.
      _goNextEpisode();
      return;
    }
    if (!_teaserDismissed && mounted) {
      setState(() => _teaserVisible = true);
      _focusTeaserOnTv();
      if (_nextEpisode?.id != next.id && !_resolvingNext) {
        _resolveNext(next);
      }
    }
  }

  /// Next-episode button / teaser Play / autoplay: instant when the
  /// prefetch landed, otherwise resolve now and play when ready.
  void _goNextEpisode() {
    final next = _upNext;
    if (next == null) return;
    if (_nextEpisode?.id == next.id && _nextStream != null) {
      _playNext();
      return;
    }
    _playNextWhenReady = true;
    if (mounted) {
      setState(() {
        _teaserVisible = true;
        _teaserDismissed = false;
      });
    }
    _showIndicator('Finding next episode…');
    if (!_resolvingNext) _resolveNext(next);
  }

  int? get _currentQualityHeight {
    for (final a in _alternatives) {
      if (a.url == _url && a.qualityHeight != null) return a.qualityHeight;
    }
    final m = RegExp(r'(2160|1440|1080|720|480|360)')
        .firstMatch(_streamQuality ?? '');
    return m == null ? null : int.parse(m.group(1)!);
  }

  Future<void> _resolveNext(Episode next) async {
    if (_resolvingNext) return;
    _resolvingNext = true;
    final mq = MediaQuery.of(context);
    if (mounted) setState(() => _nextError = null);
    try {
      final providers =
          Store.instance.providers.where((p) => p.hasStreams).toList();
      final results = await Future.wait([
        for (final p in providers)
          Api.streams(p, widget.meta?.type ?? 'series', next.id)
              .catchError((_) => <StreamItem>[]),
      ]);
      final rawAll = results.expand((s) => s).toList();
      // Kids next episode: same device ranking + fallback order.
      final all = kKidsMode
          ? rankKidsStreams(rawAll,
              targetHeight: kidsTargetHeight(
                preferredHeight: Store.instance.preferredQuality,
                isTv: TvController.instance.isTv,
                displayHeightPx: mq.size.height * mq.devicePixelRatio,
              ),
              isTv: TvController.instance.isTv,
              audioLanguage: Store.instance.audioLanguage)
          : rawAll;
      final best = kKidsMode
          ? (all.isEmpty ? null : all.first)
          : pickBestStream(
              all,
              providerName: _providerName,
              quality: _streamQuality,
              preferredHeight: effectivePreferredQuality(
                  Store.instance.preferredQuality,
                  isTv: TvController.instance.isTv),
              // Retain the quality actually being watched (manual 4K
              // included) instead of dropping back to the setting.
              retainedHeight: _currentQualityHeight,
            );
      final subProviders =
          Store.instance.providers.where((p) => p.hasSubtitles).toList();
      final subs = await Future.wait([
        for (final p in subProviders)
          Api.subtitles(p, widget.meta?.type ?? 'series', next.id)
              .catchError((_) => <SubtitleOption>[]),
      ]);
      if (!mounted || _upNext?.id != next.id) return;
      setState(() {
        _resolvingNext = false;
        _nextEpisode = next;
        _nextStream = best;
        _nextAlternatives = all;
        _nextSubs = subs.expand((s) => s).toList();
        if (best == null) {
          _nextError = 'No direct stream found for the next episode.';
          _playNextWhenReady = false;
          _teaserVisible = true;
        }
      });
      if (best != null && _playNextWhenReady) {
        _playNextWhenReady = false;
        _playNext();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolvingNext = false;
        _nextError = 'Could not load streams for the next episode.';
        _playNextWhenReady = false;
        _teaserVisible = true;
      });
    }
  }

  void _dismissTeaser() {
    setState(() {
      _teaserDismissed = true;
      _teaserVisible = false;
      _playNextWhenReady = false;
    });
  }

  void _playNext() {
    final next = _nextEpisode;
    final stream = _nextStream;
    if (next == null || stream?.url == null) return;
    _save();
    setState(() {
      _url = stream!.url!;
      _episodeId = next.id;
      _title =
          '${widget.meta?.name ?? _title} · S${next.season} E${next.number}';
      _subtitleOptions = _nextSubs;
      _alternatives = _nextAlternatives;
      _triedUrls
        ..clear()
        ..add(stream.url!);
      _providerName = stream.providerName;
      _streamQuality = stream.quality ?? stream.qualityLabel;
      _headers = stream.requestHeaders;
      _filenameHint = stream.routingFileNameHint;
      _streamHint = '${stream.name ?? ''} ${stream.title ?? ''}';
      _nextEpisode = null;
      _nextStream = null;
      _nextAlternatives = const [];
      _nextError = null;
      _teaserVisible = false;
      _teaserDismissed = false;
      _completed = false;
      _playNextWhenReady = false;
      _appliedTrackPrefs = false;
      _externalAssActive = false;
      _cues = const [];
      _subtitleLabel = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _showControls = true;
    });
    _forceMediaKit = false;
    _forceMedia3 = false;
    _triedEngines.clear();
    _playbackFailed = false;
    _openCurrent();
    _loadSessionSubtitle();
    _scheduleHide();
  }

  void _save() {
    final meta = widget.meta;
    if (meta == null || _duration.inSeconds <= 0) return;
    if (isTinyOrWrongSource(
        duration: _duration, expected: _expectedDuration)) return;
    Store.instance.saveProgress(ContinueEntry(
      id: meta.id,
      type: meta.type,
      name: meta.name,
      poster: meta.poster,
      background: meta.background,
      positionSec: _position.inSeconds,
      durationSec: _duration.inSeconds,
      streamUrl: _url.startsWith('http') ? _url : null,
      episodeId: _episodeId,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      genres: meta.genres,
      certification: meta.certification,
      providerName: _providerName,
      streamQuality: _streamQuality,
      filenameHint: _filenameHint,
      runtime: meta.runtime,
    ));
  }

  @override
  void dispose() {
    CastSupport.stopListening();
    WidgetsBinding.instance.removeObserver(this);
    _resetBrightness();
    HardwareKeyboard.instance.removeHandler(_onTvHardwareKey);
    for (final n in _tvMenuNodes) {
      n.dispose();
    }
    _save();
    _hideTimer?.cancel();
    _indicatorTimer?.cancel();
    _saveTimer?.cancel();
    _stallTimer?.cancel();
    _teaserPlayNode.dispose();
    _teaserDismissNode.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _media3.state.removeListener(_onMedia3State);
    _media3.stop();
    _media3.dispose();
    _player?.dispose();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing) setState(() => _showControls = false);
    });
  }

  void _showIndicator(String text) {
    if (!mounted) return;
    setState(() => _indicator = text);
    _indicatorTimer?.cancel();
    _indicatorTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _indicator = null);
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    await _seekTo(_position + Duration(seconds: seconds));
    _showIndicator(seconds > 0 ? '+${seconds}s' : '${seconds}s');
  }

  String _resolvedAspect(double screenAspect) => resolvedAspectMode(_aspect,
      videoAspect: _videoAspect, screenAspect: screenAspect);

  BoxFit _fitFor(double screenAspect) =>
      switch (_resolvedAspect(screenAspect)) {
        'Fill' => BoxFit.cover,
        'Stretch' => BoxFit.fill,
        _ => BoxFit.contain,
      };

  double? get _aspectRatio => switch (_aspect) {
        '16:9' => 16 / 9,
        '4:3' => 4 / 3,
        _ => null,
      };

  String? get _currentCue {
    if (_cues.isEmpty) return null;
    final t =
        _position - Duration(milliseconds: (_subtitleDelay * 1000).round());
    for (final cue in _cues) {
      if (t >= cue.start && t <= cue.end) return cue.text;
      if (cue.start > t) break;
    }
    return null;
  }

  Future<void> _loadSubtitleText(String text, String label) async {
    if (!mounted) return;
    final cues = _parseSubtitles(text);
    setState(() {
      _cues = cues;
      _subtitleLabel = label;
      _externalAssActive = false;
    });
    if (cues.isNotEmpty) _selectSubtitleTrack(null);
    _showIndicator(
        cues.isEmpty ? 'No cues in subtitle file' : 'Subtitles: $label');
  }

  List<_Cue> _parseSubtitles(String text) {
    final cues = <_Cue>[];
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = normalized.split(RegExp(r'\n\s*\n'));
    final timeRe = RegExp(
        r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})');
    Duration parse(Match m, int o) => Duration(
          hours: int.parse(m.group(o)!),
          minutes: int.parse(m.group(o + 1)!),
          seconds: int.parse(m.group(o + 2)!),
          milliseconds: int.parse(m.group(o + 3)!.padRight(3, '0')),
        );
    for (final block in blocks) {
      final m = timeRe.firstMatch(block);
      if (m == null) continue;
      final lines = block
          .split('\n')
          .where((l) => !timeRe.hasMatch(l) && int.tryParse(l.trim()) == null)
          .map((l) => l.replaceAll(RegExp(r'<[^>]+>'), '').trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;
      cues.add(_Cue(parse(m, 1), parse(m, 5), lines.join('\n')));
    }
    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  Future<void> _pickSubtitleFile() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['srt', 'vtt', 'ass', 'ssa'],
      );
      final path = file?.path;
      if (path == null) return;
      final label = path.split('/').last;
      if (isAssSubtitle(label)) {
        // libmpv/libass renders styled ASS/SSA natively.
        _externalAssActive = true;
        if (_engine == PlayerEngine.media3) _switchToMediaKit();
        _ensureMediaKit();
        await _player!.setSubtitleTrack(SubtitleTrack.uri(path, title: label));
        if (!mounted) return;
        setState(() {
          _cues = const [];
          _subtitleLabel = label;
          _externalAssActive = true;
        });
        _showIndicator('Subtitles: $label');
        return;
      }
      final text = await File(path).readAsString();
      await _loadSubtitleText(text, label);
    } catch (e) {
      _showIndicator('Could not read subtitle file');
    }
  }

  void _subtitleMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sheetSetState) => SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const ListTile(
                  title: Text('Subtitles',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              ListTile(
                autofocus: TvController.instance.isTv && _cues.isEmpty,
                selected: TvController.instance.isTv && _cues.isEmpty,
                leading: const SettingsIcon(Icons.subtitles_off_rounded),
                title: const Text('Off'),
                trailing: _cues.isEmpty ? const Icon(Icons.check) : null,
                onTap: () {
                  setState(() {
                    _cues = const [];
                    _subtitleLabel = null;
                    _externalAssActive = false;
                    _sessionSubtitleOff = true;
                    _sessionSubtitleLanguage = null;
                    _sessionSubtitleLabel = null;
                    _sessionSubtitleIsProvider = false;
                  });
                  _selectSubtitleTrack(null);
                  Navigator.pop(ctx);
                },
              ),
              for (final track in _subtitleTracks)
                ListTile(
                  leading: const SettingsIcon(Icons.closed_caption_rounded),
                  title: Text(track.label ??
                      (track.language == null
                          ? 'Embedded subtitle'
                          : languageLabel(normalizeLanguage(track.language) ??
                              track.language!))),
                  subtitle: track.codec == null
                      ? null
                      : Text(track.codec!.toUpperCase()),
                  trailing:
                      track.selected && _cues.isEmpty && !_externalAssActive
                          ? const Icon(Icons.check)
                          : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _cues = const [];
                      _subtitleLabel = track.label ?? 'Embedded';
                      _externalAssActive = false;
                      _sessionSubtitleOff = false;
                      _sessionSubtitleLanguage =
                          normalizeLanguage(track.language);
                      _sessionSubtitleLabel = track.label;
                      _sessionSubtitleIsProvider = false;
                    });
                    final codec = (track.codec ?? '').toLowerCase();
                    if (_engine == PlayerEngine.media3 &&
                        (codec.contains('ass') || codec.contains('ssa'))) {
                      _pendingEmbeddedSubKey =
                          '${track.label}|${track.language}|${track.codec}';
                      _switchToMediaKit();
                    } else {
                      _selectSubtitleTrack(track);
                    }
                  },
                ),
              for (final opt in _subtitleOptions)
                ListTile(
                  leading: const SettingsIcon(Icons.subtitles_rounded),
                  title: Text(opt.label),
                  trailing: _subtitleLabel == opt.label
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () async {
                    Navigator.pop(ctx);
                    setState(() {
                      _sessionSubtitleOff = false;
                      _sessionSubtitleLanguage = normalizeLanguage(opt.lang) ??
                          _sessionSubtitleLanguage;
                      _sessionSubtitleLabel = opt.label;
                      _sessionSubtitleIsProvider = true;
                    });
                    await _loadSubtitleOption(opt);
                  },
                ),
              ListTile(
                leading: const SettingsIcon(Icons.folder_open_rounded),
                title: const Text('Load subtitle file (.srt/.vtt/.ass)…'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickSubtitleFile();
                },
              ),
              const Divider(),
              ListTile(
                title: Text('Text size: ${_subtitleSize.round()}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.remove),
                      onPressed: () {
                        setState(() =>
                            _subtitleSize = (_subtitleSize - 2).clamp(12, 34));
                        sheetSetState(() {});
                      }),
                  IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: () {
                        setState(() =>
                            _subtitleSize = (_subtitleSize + 2).clamp(12, 34));
                        sheetSetState(() {});
                      }),
                ]),
              ),
              ListTile(
                title: Text(
                    'Delay: ${_subtitleDelay >= 0 ? '+' : ''}${_subtitleDelay.toStringAsFixed(1)}s'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.remove),
                      onPressed: () {
                        setState(() => _subtitleDelay -= 0.5);
                        sheetSetState(() {});
                      }),
                  IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: () {
                        setState(() => _subtitleDelay += 0.5);
                        sheetSetState(() {});
                      }),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  String _audioTrackTitle(EmbeddedTrack t) {
    final lang = normalizeLanguage(t.language);
    final parts = <String>[
      if (t.label != null && t.label!.isNotEmpty) t.label!,
      if (lang != null) languageLabel(lang),
    ];
    return parts.isEmpty ? 'Audio track' : parts.join(' · ');
  }

  String? _audioTrackSubtitle(EmbeddedTrack t) {
    final parts = <String>[
      if (t.codec != null) t.codec!.toUpperCase(),
      if ((t.channels ?? 0) >= 8)
        '7.1'
      else if ((t.channels ?? 0) >= 6)
        '5.1'
      else if ((t.channels ?? 0) == 2)
        'Stereo'
      else if ((t.channels ?? 0) > 0)
        '${t.channels}ch',
      if ((t.bitrate ?? 0) > 0) '${(t.bitrate! / 1000).round()} kbps',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Manual audio choice; auto best-audio already ran, this is only
  /// for overriding it.
  void _audioMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.92),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  minTileHeight: 44,
                  title: Text('Audio',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              for (final track in _audioTracks)
                ListTile(
                  autofocus: TvController.instance.isTv &&
                      track.id == _selectedAudioId,
                  selected: TvController.instance.isTv &&
                      track.id == _selectedAudioId,
                  leading: const SettingsIcon(Icons.audiotrack_rounded),
                  title: Text(_audioTrackTitle(track)),
                  subtitle: _audioTrackSubtitle(track) == null
                      ? null
                      : Text(_audioTrackSubtitle(track)!),
                  trailing: track.id == _selectedAudioId
                      ? const Icon(Icons.check, color: kAccent)
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _userPickedAudio = true;
                    _sessionAudioLanguage = normalizeLanguage(track.language);
                    _sessionAudioLabel = track.label;
                    _selectAudioTrack(track);
                    setState(() {});
                    _showIndicator('Audio: ${_audioTrackTitle(track)}');
                  },
                ),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
    );
  }

  List<StreamItem> get _qualityOptions =>
      qualityOptionsFor(_alternatives, providerName: _providerName);

  void _switchQuality(StreamItem stream) {
    if (stream.url == null || stream.url == _url) return;
    _triedUrls.add(stream.url!);
    _switchFromUrl = _url;
    _switchFromPosition = _position;
    _save();
    setState(() {
      _url = stream.url!;
      _providerName = stream.providerName;
      _streamQuality = stream.quality ?? stream.qualityLabel;
      _headers = stream.requestHeaders;
      _filenameHint = stream.routingFileNameHint;
      _streamHint = '${stream.name ?? ''} ${stream.title ?? ''}';
      _appliedTrackPrefs = false;
      _externalAssActive = false;
      _cues = const [];
      _subtitleLabel = null;
      _buffering = true;
      // New quality must carry into the next episode too: drop the
      // prefetched pick so it re-resolves at the retained height.
      _nextEpisode = null;
      _nextStream = null;
    });
    _forceMediaKit = false;
    _forceMedia3 = false;
    _triedEngines.clear();
    _playbackFailed = false;
    _openCurrent(startAt: _switchFromPosition);
    _loadSessionSubtitle();
    _onPositionTick();
    _showIndicator('Quality: ${stream.qualityLabel}');
    _scheduleHide();
  }

  Future<void> _startCast() async {
    if (!CastSupport.castFriendly(_url)) {
      _showIndicator('Chromecast: MKV may fail — MP4/HLS source works best');
    }
    final subs = [
      for (final sub in _subtitleOptions)
        if (sub.url.toLowerCase().contains('.vtt'))
          {'label': sub.label, 'url': sub.url, 'lang': sub.lang ?? 'en'}
    ];
    final ok = await CastSupport.load(
      url: _url,
      title: _title,
      poster: widget.meta?.poster ?? widget.meta?.background,
      position: _position,
      subtitles: subs,
    );
    if (!mounted) return;
    if (!ok) {
      _showIndicator('Chromecast unavailable');
      return;
    }
    // Don't pause yet: film keeps playing until a device is picked
    // and the session starts (`casting` event pauses it then).
    final pickerShown = await CastSupport.showPicker();
    if (!mounted) return;
    if (!pickerShown) {
      _showIndicator('No Chromecast found — same Wi-Fi as the TV?');
    }
  }

  Future<void> _startAirPlay() async {
    if (!CastSupport.airPlayFriendly(_url)) {
      _showIndicator(
          'AirPlay needs MP4/HLS — pick that source, or mirror screen');
      return;
    }
    _pause();
    final ok = await CastSupport.airPlay(
        url: _url, title: _title, position: _position);
    if (!mounted) return;
    _showIndicator(ok
        ? 'AirPlay: tap AirPlay icon, pick Apple TV'
        : 'AirPlay unavailable');
  }

  void _qualityMenu() {
    final options = _qualityOptions;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.92),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  minTileHeight: 44,
                  title: Text('Quality',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              for (final s in options)
                ListTile(
                  // Land on the current quality, visibly selected,
                  // instead of focus starting nowhere/first row.
                  autofocus: TvController.instance.isTv && s.url == _url,
                  selected: TvController.instance.isTv && s.url == _url,
                  leading: const SettingsIcon(Icons.high_quality_rounded),
                  title: Text(s.qualityLabel),
                  subtitle: Text(s.headline),
                  trailing: s.url == _url
                      ? const Icon(Icons.check, color: kAccent)
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _switchQuality(s);
                  },
                ),
              ListTile(
                leading: const SettingsIcon(Icons.list_rounded),
                title: const Text('All sources'),
                subtitle: const Text('Back to the source list'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _aspectMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => AspectRatioSheet(
        selected: _aspect,
        onSelected: (mode) {
          setState(() => _aspect = mode);
          Store.instance.setAspectMode(mode);
          final size = MediaQuery.of(context).size;
          final resolved = _resolvedAspect(size.width / size.height);
          _lastMedia3Aspect = resolved;
          _media3.setAspect(resolved);
          Navigator.pop(ctx);
          _showIndicator(
              mode == 'Auto' ? 'Aspect: Auto ($resolved)' : 'Aspect: $mode');
        },
      ),
    );
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  /// Top-bar controls: quality, aspect, speed, subtitles, rotation
  /// (vertical/horizontal toggle) and PiP.
  List<Widget> _playerTopControls() {
    var i = 1; // node 0 is the back button
    FocusNode next() => _menuNode(i++);
    return [
      TextButton.icon(
        focusNode: next(),
        onPressed: _showPlaybackLog,
        icon: const Icon(Icons.bug_report_outlined,
            size: 18, color: Colors.white),
        label: const Text('Log',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      ),
      if (_qualityOptions.length > 1)
        TextButton(
          focusNode: next(),
          onPressed: _qualityMenu,
          child: Text(_streamQuality ?? _qualityOptions.first.qualityLabel,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w800)),
        ),
      TextButton(
        focusNode: next(),
        onPressed: _aspectMenu,
        child: Text(_aspect, style: const TextStyle(color: Colors.white)),
      ),
      TextButton(
        focusNode: next(),
        onPressed: () {
          final i = (_rates.indexOf(_rate) + 1) % _rates.length;
          setState(() => _rate = _rates[i]);
          if (_engine == PlayerEngine.media3) {
            _media3.setRate(_rate);
          } else {
            _player?.setRate(_rate);
          }
          _showIndicator('Speed $_rate×');
        },
        child: Text('$_rate×', style: const TextStyle(color: Colors.white)),
      ),
      if (_audioTracks.length > 1)
        IconButton(
          focusNode: next(),
          icon: const Icon(Icons.audiotrack_outlined),
          tooltip: 'Audio',
          onPressed: _audioMenu,
        ),
      IconButton(
        focusNode: next(),
        icon: const Icon(Icons.subtitles_outlined),
        tooltip: 'Subtitles',
        onPressed: _subtitleMenu,
      ),
      if (!TvController.instance.isTv)
        IconButton(
          focusNode: next(),
          icon: Icon(_portrait
              ? Icons.stay_current_landscape_outlined
              : Icons.stay_current_portrait_outlined),
          tooltip: _portrait ? 'Horizontal' : 'Vertical',
          onPressed: _toggleOrientation,
        ),
      if (_upNext != null)
        IconButton(
          focusNode: next(),
          icon: const Icon(Icons.skip_next_rounded),
          tooltip: 'Next episode',
          onPressed: _goNextEpisode,
        ),
      if (!TvController.instance.isTv) ...[
        // Queues current media, then opens the native device picker.
        IconButton(
          focusNode: next(),
          icon: const Icon(Icons.cast_rounded),
          tooltip: 'Chromecast this video',
          onPressed: _startCast,
        ),
        if (Platform.isIOS)
          IconButton(
            focusNode: next(),
            icon: const Icon(Icons.airplay_rounded),
            tooltip: 'AirPlay this video',
            onPressed: _startAirPlay,
          ),
      ],
      IconButton(
        focusNode: next(),
        icon: const Icon(Icons.picture_in_picture_alt_outlined),
        tooltip: 'Picture-in-picture',
        onPressed: () async {
          try {
            await _channel.invokeMethod('enterPip');
          } catch (_) {
            _showIndicator('Picture-in-picture unavailable');
          }
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cue = _currentCue;
    final screen = MediaQuery.of(context).size;
    final screenAspect = screen.width / screen.height;
    final resolvedAspect = _resolvedAspect(screenAspect);
    if (_engine == PlayerEngine.media3 && _lastMedia3Aspect != resolvedAspect) {
      _lastMedia3Aspect = resolvedAspect;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _media3.setAspect(resolvedAspect);
      });
    }
    // Vertical: video fits the full width in its own aspect box,
    // centered, controls below it — never the tall cropped fill.
    final portraitLayout =
        !TvController.instance.isTv && screen.height > screen.width;
    final videoBox = portraitVideoBox(
      screenWidth: screen.width,
      screenHeight: screen.height,
      videoAspect: _aspectRatio ?? _videoAspect,
    );
    final videoTop = (screen.height - videoBox.height) / 2 - 40;
    final videoBottom = videoTop + videoBox.height;
    final maxMs = _duration.inMilliseconds.toDouble();
    final posMs =
        _position.inMilliseconds.toDouble().clamp(0.0, maxMs > 0 ? maxMs : 1.0);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onRemoteKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onDoubleTapDown: (details) {
            final w = MediaQuery.of(context).size.width;
            _seekBy(details.globalPosition.dx < w / 2 ? -_seekStep : _seekStep);
          },
          onVerticalDragUpdate: (details) {
            final w = MediaQuery.of(context).size.width;
            final delta = -details.delta.dy / 220;
            if (details.globalPosition.dx < w / 2) {
              _brightness = (_brightness + delta).clamp(0.02, 1.0);
              _brightnessTouched = true;
              _channel
                  .invokeMethod('setBrightness', _brightness)
                  .catchError((_) => null);
              _showIndicator('Brightness ${(_brightness * 100).round()}%');
            } else {
              _volume = (_volume + delta * 100).clamp(0, 100);
              if (_engine == PlayerEngine.media3) {
                _media3.setVolume(_volume / 100);
              } else {
                _player?.setVolume(_volume);
              }
              _showIndicator('Volume ${_volume.round()}%');
            }
          },
          child: Stack(fit: StackFit.expand, children: [
            if (portraitLayout)
              Positioned(
                top: videoTop,
                left: (screen.width - videoBox.width) / 2,
                width: videoBox.width,
                height: videoBox.height,
                child: _engine == PlayerEngine.media3
                    ? Media3View(controller: _media3)
                    : _controller == null
                        ? const SizedBox.shrink()
                        : Video(
                            controller: _controller!,
                            fit: _fitFor(screenAspect),
                            aspectRatio: _aspectRatio,
                            controls: NoVideoControls,
                          ),
              )
            else if (_engine == PlayerEngine.media3)
              _aspectRatio == null
                  ? Media3View(controller: _media3)
                  : Center(
                      child: AspectRatio(
                        aspectRatio: _aspectRatio!,
                        child: Media3View(controller: _media3),
                      ),
                    )
            else if (_controller != null)
              Video(
                controller: _controller!,
                fit: _fitFor(screenAspect),
                aspectRatio: _aspectRatio,
                controls: NoVideoControls,
              ),
            if (cue != null)
              Positioned(
                left: 24,
                right: 24,
                bottom: portraitLayout
                    ? screen.height - videoBottom + 12
                    : _showControls
                        ? 96
                        : 36,
                child: Text(
                  cue,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: _subtitleSize,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    shadows: const [
                      Shadow(
                          color: Colors.black,
                          blurRadius: 6,
                          offset: Offset(0, 1)),
                      Shadow(color: Colors.black, blurRadius: 2),
                    ],
                  ),
                ),
              ),
            if (_indicator != null)
              Center(
                child: Glass(
                  radius: 999,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Text(_indicator!,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            if (_teaserVisible && _upNext != null)
              Positioned(
                right: 24,
                bottom: portraitLayout ? 150 : 104,
                child: AnimatedSlide(
                  offset: Offset.zero,
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOut,
                  child: Glass(
                    radius: 20,
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: 320,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(children: [
                            if (_upNext!.thumbnail != null) ...[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: CachedNetworkImage(
                                  imageUrl: _upNext!.thumbnail!,
                                  width: 96,
                                  height: 54,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) =>
                                      const SizedBox(width: 96, height: 54),
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Up next',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13)),
                                  const SizedBox(height: 2),
                                  Text(
                                    'S${_upNext!.season} E${_upNext!.number} · ${_upNext!.title}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          Text(
                            _nextError ??
                                (_resolvingNext || _playNextWhenReady
                                    ? 'Finding stream…'
                                    : _completed
                                        ? 'Ready'
                                        : Store.instance.autoplayNext
                                            ? 'Playing when this episode ends'
                                            : 'Tap Play next when ready'),
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.75)),
                          ),
                          const SizedBox(height: 12),
                          Row(children: [
                            FilledButton.icon(
                              focusNode: _teaserPlayNode,
                              onPressed: _goNextEpisode,
                              icon: const Icon(Icons.skip_next_rounded),
                              label: const Text('Play next'),
                            ),
                            const SizedBox(width: 10),
                            TextButton(
                              focusNode: _teaserDismissNode,
                              onPressed: _dismissTeaser,
                              child: const Text('Watch credits',
                                  style: TextStyle(color: Colors.white)),
                            ),
                            if (_nextError != null)
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Choose stream',
                                    style: TextStyle(color: Colors.white)),
                              ),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: _showControls ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.65),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.75),
                      ],
                      stops: const [0, 0.25, 0.7, 1],
                    ),
                  ),
                  child: SafeArea(
                    child: Column(children: [
                      // Narrow (vertical) screens get the controls on
                      // their own scrollable row so nothing overflows
                      // or gets cut off; wide screens keep one row.
                      LayoutBuilder(builder: (ctx, constraints) {
                        final back = IconButton(
                          focusNode: _menuNode(0),
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () => Navigator.pop(context),
                        );
                        final title = Expanded(
                          child: Text(_title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 16)),
                        );
                        if (constraints.maxWidth >= 620) {
                          return Row(
                              children: [back, title, ..._playerTopControls()]);
                        }
                        return Column(children: [
                          Row(children: [back, title]),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(children: _playerTopControls()),
                          ),
                        ]);
                      }),
                      if (portraitLayout)
                        SizedBox(
                            height: (videoBottom - 110)
                                .clamp(0.0, screen.height * 0.62))
                      else
                        const Spacer(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            iconSize: 40,
                            icon: const Icon(Icons.replay_10),
                            tooltip: 'Back 10 seconds',
                            onPressed: () => _seekBy(-10),
                          ),
                          const SizedBox(width: 28),
                          Container(
                            decoration: BoxDecoration(
                              color: kAccent.withValues(alpha: 0.9),
                              shape: BoxShape.circle,
                            ),
                            child: IconButton(
                              iconSize: 44,
                              icon: Icon(
                                  _playing ? Icons.pause : Icons.play_arrow),
                              onPressed: _togglePlay,
                            ),
                          ),
                          const SizedBox(width: 28),
                          IconButton(
                            iconSize: 40,
                            icon: const Icon(Icons.forward_10),
                            tooltip: 'Forward 10 seconds',
                            onPressed: () => _seekBy(10),
                          ),
                          if (_upNext != null) ...[
                            const SizedBox(width: 20),
                            IconButton(
                              iconSize: 40,
                              icon: const Icon(Icons.skip_next_rounded),
                              tooltip: 'Next episode',
                              onPressed: _goNextEpisode,
                            ),
                          ],
                        ],
                      ),
                      const Spacer(),
                      if (TvController.instance.isTv)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            _tvMenuMode
                                ? '◀ ▶ choose · OK select · ▼ back'
                                : _teaserVisible
                                    ? '◀ ▶ choose · OK select · Back watch credits'
                                    : 'OK play/pause · ◀ ▶ seek · ▲ menu',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.75)),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Row(children: [
                          Text(_fmt(_position),
                              style: const TextStyle(fontSize: 12.5)),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: kAccent,
                                thumbColor: Colors.white,
                                trackHeight: 3.5,
                              ),
                              child: Slider(
                                value: maxMs > 0 ? posMs : 0,
                                max: maxMs > 0 ? maxMs : 1,
                                onChanged: (v) =>
                                    _seekTo(Duration(milliseconds: v.round())),
                              ),
                            ),
                          ),
                          Text(_fmt(_duration),
                              style: const TextStyle(fontSize: 12.5)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            // Loading on TOP of controls/play-pause (was behind them).
            if (_buffering)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 18),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: kAccent),
                          SizedBox(height: 10),
                          Text('Loading…',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700)),
                          SizedBox(height: 4),
                          Text('Stuck? Tap Log (top), Copy log',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  void _togglePlay() {
    // Explicit play()/pause() from known state: playOrPause() could
    // no-op against a stale mpv state after buffering/seek on TV.
    if (_playing) {
      _userPaused = true;
      _log('user pause at ${_position.inSeconds}s');
      _pause();
    } else if (_playbackFailed ||
        (_duration == Duration.zero &&
            _attemptOpenedAt != null &&
            DateTime.now().difference(_attemptOpenedAt!) >
                const Duration(seconds: 10))) {
      // Play button on a dead/not-loading stream retries fresh
      // (both engines available again) instead of no-op play().
      _log('play button retry (failed=$_playbackFailed)');
      _triedEngines.clear();
      _forceMediaKit = false;
      _forceMedia3 = false;
      _playbackFailed = false;
      _buffering = true;
      _openCurrent(startAt: _position, reason: 'play button retry');
    } else {
      _userPaused = false;
      _play();
    }
    if (!_showControls) setState(() => _showControls = true);
    _scheduleHide();
  }

  /// TV remote at hardware level, BEFORE focus traversal/buttons.
  ///
  /// Old bug: with controls visible, OK activated whichever button had
  /// focus (back/seek/slider), so after pausing you could not resume
  /// with OK. Now OK/media always toggles play-pause, arrows always
  /// seek, up/down volume, Back hides controls first then exits.
  /// Menus (bottom sheets) are routes above this screen; while one is
  /// open its focus scope is current and we let keys through.
  bool _onTvHardwareKey(KeyEvent event) {
    if (!mounted || event is KeyUpEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (event.logicalKey == LogicalKeyboardKey.mediaTrackNext) {
      if (event is! KeyRepeatEvent) _goNextEpisode();
      return true;
    }
    // Teaser focused: Left/Right move Play next <-> Watch credits,
    // OK activates the focused button, Back dismisses the teaser
    // (and stops autoplay) instead of leaving the player.
    if (_teaserVisible &&
        (_teaserPlayNode.hasFocus || _teaserDismissNode.hasFocus)) {
      final k = event.logicalKey;
      if (k == LogicalKeyboardKey.arrowLeft) {
        _teaserPlayNode.requestFocus();
        return true;
      }
      if (k == LogicalKeyboardKey.arrowRight) {
        _teaserDismissNode.requestFocus();
        return true;
      }
      if (k == LogicalKeyboardKey.goBack ||
          k == LogicalKeyboardKey.browserBack ||
          k == LogicalKeyboardKey.escape) {
        _dismissTeaser();
        return true;
      }
      if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.space ||
          k == LogicalKeyboardKey.gameButtonA) {
        return false; // activate focused teaser button
      }
      if (k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowDown) {
        return true; // stay on the teaser
      }
    }
    if (_tvMenuMode) {
      final k = event.logicalKey;
      if (k == LogicalKeyboardKey.goBack ||
          k == LogicalKeyboardKey.browserBack ||
          k == LogicalKeyboardKey.escape ||
          k == LogicalKeyboardKey.arrowDown) {
        setState(() => _tvMenuMode = false);
        return true;
      }
      if (k == LogicalKeyboardKey.arrowLeft ||
          k == LogicalKeyboardKey.arrowRight) {
        final attached = _tvMenuNodes.where((n) => n.context != null).toList();
        final cur = attached.indexWhere((n) => n.hasFocus);
        final delta = k == LogicalKeyboardKey.arrowRight ? 1 : -1;
        final target =
            cur < 0 ? 0 : (cur + delta).clamp(0, attached.length - 1);
        if (attached.isNotEmpty) attached[target].requestFocus();
        return true;
      }
      if (k == LogicalKeyboardKey.arrowUp) return true; // stay in menu
      return false; // OK/Enter activates the focused button
    }
    final key = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (!repeat) _togglePlay();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      _play();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      _pause();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(key == LogicalKeyboardKey.mediaFastForward ? 30 : _seekStep);
      if (!_showControls) setState(() => _showControls = true);
      _scheduleHide();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(key == LogicalKeyboardKey.mediaRewind ? -30 : -_seekStep);
      if (!_showControls) setState(() => _showControls = true);
      _scheduleHide();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      // Focus the top bar (quality / aspect / speed / subtitles).
      setState(() {
        _showControls = true;
        _tvMenuMode = true;
      });
      _hideTimer?.cancel();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _menuNode(0).requestFocus());
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _hideTimer?.cancel();
      setState(() => _showControls = false);
      return true;
    }
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.escape) {
      if (_showControls && _playing) {
        _hideTimer?.cancel();
        setState(() => _showControls = false);
        return true;
      }
      return false; // let system Back pop the player
    }
    return false;
  }

  KeyEventResult _onRemoteKey(FocusNode node, KeyEvent event) {
    // TV keys are handled by _onTvHardwareKey; this only covers
    // non-TV hardware keyboards.
    if (TvController.instance.isTv) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.space) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}
