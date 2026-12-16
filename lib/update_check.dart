import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kids.dart';
import 'tv.dart';
import 'widgets.dart';

/// Free in-app update notifier: checks the public GitHub releases
/// Atom feed (no API key, no rate-limit like the REST API) for a
/// newer android-v* / kids-v* / ios-v* release than the installed
/// version, then shows one glass dialog with a download link.
/// Throttled to one check per 12h; "Later" snoozes that version 24h.
class UpdateInfo {
  final String version; // e.g. 1.4.23
  final String tag; // e.g. android-v1.4.23
  final String downloadUrl;
  final String releaseUrl;
  const UpdateInfo(this.version, this.tag, this.downloadUrl, this.releaseUrl);
}

List<int> parseVersion(String v) => v
    .split('+')
    .first
    .split('.')
    .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
    .toList();

bool isNewerVersion(String candidate, String current) {
  final a = parseVersion(candidate);
  final b = parseVersion(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

String updateTagPrefix({required bool kids, required bool ios}) =>
    kids ? 'kids-v' : (ios ? 'ios-v' : 'android-v');

/// Highest version for [prefix] found in the releases Atom feed.
String? latestVersionInFeed(String feed, String prefix) {
  String? best;
  for (final m
      in RegExp('${RegExp.escape(prefix)}([0-9]+\\.[0-9]+\\.[0-9]+)')
          .allMatches(feed)) {
    final v = m.group(1)!;
    if (best == null || isNewerVersion(v, best)) best = v;
  }
  return best;
}

UpdateInfo buildUpdateInfo(String version, String prefix) {
  final tag = '$prefix$version';
  final releaseUrl =
      'https://github.com/libane25/CineFinder/releases/tag/$tag';
  final digits = version.replaceAll('.', '');
  // Established release asset naming: CineFinder-v1421.apk / .ipa.
  // Kids asset naming is not fixed, so link the release page there.
  final downloadUrl = switch (prefix) {
    'android-v' =>
      'https://github.com/libane25/CineFinder/releases/download/$tag/CineFinder-v$digits.apk',
    'ios-v' =>
      'https://github.com/libane25/CineFinder/releases/download/$tag/CineFinder-v$digits.ipa',
    _ => releaseUrl,
  };
  return UpdateInfo(version, tag, downloadUrl, releaseUrl);
}

const _feedUrl = 'https://github.com/libane25/CineFinder/releases.atom';
const _channel = MethodChannel('cinefinder/system');

Future<UpdateInfo?> checkForUpdate({bool force = false}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = prefs.getInt('updateLastCheck') ?? 0;
    if (!force && now - last < const Duration(hours: 12).inMilliseconds) {
      return null;
    }
    final res = await http
        .get(Uri.parse(_feedUrl), headers: {'User-Agent': 'CineFinder'})
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    await prefs.setInt('updateLastCheck', now);
    final prefix = updateTagPrefix(
        kids: kKidsMode, ios: defaultTargetPlatform == TargetPlatform.iOS);
    final latest = latestVersionInFeed(res.body, prefix);
    if (latest == null) return null;
    final current = (await PackageInfo.fromPlatform()).version;
    if (!isNewerVersion(latest, current)) return null;
    final dismissed = prefs.getString('updateDismissedVersion');
    final dismissedAt = prefs.getInt('updateDismissedAt') ?? 0;
    if (!force &&
        dismissed == latest &&
        now - dismissedAt < const Duration(hours: 24).inMilliseconds) {
      return null;
    }
    return buildUpdateInfo(latest, prefix);
  } catch (_) {
    return null; // never break startup over an update check
  }
}

Future<void> _snooze(String version) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('updateDismissedVersion', version);
    await prefs.setInt(
        'updateDismissedAt', DateTime.now().millisecondsSinceEpoch);
  } catch (_) {}
}

Future<void> _openDownload(BuildContext context, UpdateInfo info) async {
  var opened = false;
  try {
    opened =
        await _channel.invokeMethod<bool>('openUrl', info.downloadUrl) ??
            false;
  } catch (_) {
    opened = false; // iOS / no browser (some TV boxes)
  }
  if (!opened && context.mounted) {
    await Clipboard.setData(ClipboardData(text: info.downloadUrl));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Download link copied: ${info.downloadUrl}')));
    }
  }
}

/// Call once after the shell mounts; delays so home/focus settle first.
Future<void> maybeShowUpdateDialog(BuildContext context,
    {VoidCallback? onClosed}) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  final info = await checkForUpdate();
  if (info == null || !context.mounted) return;
  final tv = TvController.instance.isTv;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF16162A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      title: Row(children: [
        const Icon(Icons.system_update_alt, color: kAccent),
        const SizedBox(width: 10),
        Expanded(child: Text('Update available: v${info.version}')),
      ]),
      content: Text(
          'A new CineFinder version is ready. Download and install it '
          'over this one — your library and providers stay.\n\n'
          '${info.downloadUrl}'),
      actions: [
        TextButton(
          onPressed: () {
            _snooze(info.version);
            Navigator.pop(ctx);
          },
          child: const Text('Later'),
        ),
        FilledButton.icon(
          autofocus: tv,
          onPressed: () {
            Navigator.pop(ctx);
            _openDownload(context, info);
          },
          icon: const Icon(Icons.download),
          label: const Text('Download'),
        ),
      ],
    ),
  );
  onClosed?.call();
}
