import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Real Chromecast (Google Cast SDK, Android + iOS) and AirPlay
/// (iOS AVPlayer external playback + route picker) support.
///
/// Honest format limits: the Default Media Receiver and AVPlayer
/// play HLS/MP4/MOV/WebM reliably. MKV/AVI/WMV often fail on the
/// receiver even though libmpv plays them locally — the UI warns
/// and suggests picking an MP4/HLS source instead. No fake button:
/// every control here is the native SDK button / route picker.
class CastSupport {
  static const channel = MethodChannel('cinefinder/cast');

  static String _path(String url) {
    final u = Uri.tryParse(url);
    return (u?.path ?? url).toLowerCase();
  }

  static String contentTypeFor(String url) {
    final p = _path(url);
    if (p.endsWith('.m3u8')) return 'application/x-mpegURL';
    if (p.endsWith('.mpd')) return 'application/dash+xml';
    if (p.endsWith('.mp4') || p.endsWith('.m4v')) return 'video/mp4';
    if (p.endsWith('.mov')) return 'video/quicktime';
    if (p.endsWith('.webm')) return 'video/webm';
    if (p.endsWith('.mkv')) return 'video/x-matroska';
    if (p.endsWith('.avi')) return 'video/x-msvideo';
    if (p.endsWith('.ts')) return 'video/mp2t';
    return 'video/mp4';
  }

  /// Formats Chromecast's Default Media Receiver plays reliably.
  static bool castFriendly(String url) {
    final p = _path(url);
    return p.endsWith('.m3u8') ||
        p.endsWith('.mpd') ||
        p.endsWith('.mp4') ||
        p.endsWith('.m4v') ||
        p.endsWith('.webm') ||
        p.endsWith('.mov');
  }

  /// Formats AVPlayer (AirPlay video) plays.
  static bool airPlayFriendly(String url) {
    final p = _path(url);
    return p.endsWith('.m3u8') ||
        p.endsWith('.mp4') ||
        p.endsWith('.m4v') ||
        p.endsWith('.mov');
  }

  static bool get isRemoteUrl {
    return true;
  }

  /// Queue media for the next/current Cast session. Native side
  /// loads it immediately if a session is connected, otherwise as
  /// soon as the user picks a device with the Cast button.
  static Future<bool> load({
    required String url,
    required String title,
    String? poster,
    Duration position = Duration.zero,
    List<Map<String, String>> subtitles = const [],
  }) async {
    try {
      final ok = await channel.invokeMethod<bool>('load', {
        'url': url,
        'title': title,
        'poster': poster,
        'positionMs': position.inMilliseconds,
        'contentType': contentTypeFor(url),
        'subtitles': subtitles,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Native session events: `casting` (device name) fires only when
  /// a session actually starts — that's when local playback pauses,
  /// never on picker open. `castFailed`/`castEnded` likewise.
  static void listen({
    void Function(String? device)? onCasting,
    void Function()? onFailed,
    void Function()? onEnded,
  }) {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'casting':
          onCasting?.call(call.arguments?.toString());
        case 'castFailed':
          onFailed?.call();
        case 'castEnded':
          onEnded?.call();
      }
      return null;
    });
  }

  static void stopListening() => channel.setMethodCallHandler(null);

  static Future<bool> showPicker() async {
    try {
      return await channel.invokeMethod<bool>('showPicker') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await channel.invokeMethod('stop');
    } catch (_) {}
  }

  /// iOS: present native AVPlayer (AirPlay-capable) for [url].
  static Future<bool> airPlay({
    required String url,
    required String title,
    Duration position = Duration.zero,
  }) async {
    try {
      final ok = await channel.invokeMethod<bool>('airPlay', {
        'url': url,
        'title': title,
        'positionMs': position.inMilliseconds,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Native Google Cast button (MediaRouteButton on Android,
/// GCKUICastButton on iOS). Opens the SDK device picker.
class CastButton extends StatelessWidget {
  const CastButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      width: 48,
      height: 48,
      child: Platform.isIOS
          ? const UiKitView(viewType: 'cinefinder/cast_button')
          : const AndroidView(viewType: 'cinefinder/cast_button'),
    );
  }
}

/// Native AirPlay route picker (AVRoutePickerView), iOS only.
class AirPlayButton extends StatelessWidget {
  const AirPlayButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !Platform.isIOS) return const SizedBox.shrink();
    return const SizedBox(
      width: 48,
      height: 48,
      child: UiKitView(viewType: 'cinefinder/airplay_button'),
    );
  }
}
