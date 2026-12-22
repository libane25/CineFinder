import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kids.dart';
import 'models.dart';
import 'playback_settings.dart';

/// Local persistence: My List, history, Continue Watching, providers, M3U.
class Store extends ChangeNotifier {
  static final Store instance = Store._();
  Store._();

  late SharedPreferences _prefs;
  bool ready = false;

  List<MetaItem> myList = [];
  List<MetaItem> history = [];
  List<ContinueEntry> continueWatching = [];
  List<Provider> providers = [];
  String m3uUrl = '';
  String aspectMode = 'Auto';
  bool playerPortrait = false; // vertical player orientation
  String tvMode = 'auto'; // auto | on | off
  String audioLanguage = 'en';
  String subtitleLanguage = kNoLanguage;
  bool autoplayNext = true;
  int seekSeconds = 10;
  int preferredQuality = 1080;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    myList = kidsFilter(_readMetas('myList'));
    history = kidsFilter(_readMetas('history'));
    continueWatching = _readList('continueWatching')
        .map((j) => ContinueEntry.fromJson(j))
        .where((e) => !kKidsMode || isKidsSafeContinue(e))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    providers =
        _readList('providers').map((j) => Provider.fromJson(j)).toList();
    m3uUrl = _prefs.getString('m3uUrl') ?? '';
    // New key: Auto is the default now; old saved Fit was the old default.
    aspectMode = _prefs.getString('aspectModeV2') ?? 'Auto';
    if (!kAspectModes.contains(aspectMode)) aspectMode = 'Auto';
    playerPortrait = _prefs.getBool('playerPortrait') ?? false;
    tvMode = _prefs.getString('tvMode') ?? 'auto';
    if (!const {'auto', 'on', 'off'}.contains(tvMode)) tvMode = 'auto';
    audioLanguage = _prefs.getString('audioLanguage') ?? 'en';
    if (!isValidLanguageCode(audioLanguage)) audioLanguage = 'en';
    subtitleLanguage = _prefs.getString('subtitleLanguage') ?? kNoLanguage;
    if (!isValidLanguageCode(subtitleLanguage, allowNone: true)) {
      subtitleLanguage = kNoLanguage;
    }
    autoplayNext = _prefs.getBool('autoplayNext') ?? true;
    seekSeconds = parseSeekSeconds(_prefs.getInt('seekSeconds'));
    preferredQuality = parsePreferredQuality(_prefs.getInt('preferredQuality'));
    ready = true;
    notifyListeners();
  }

  List<Map<String, dynamic>> _readList(String key) {
    final raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<MetaItem> _readMetas(String key) =>
      _readList(key).map(MetaItem.fromJson).toList();

  Future<void> _save(String key, List<Map<String, dynamic>> value) =>
      _prefs.setString(key, jsonEncode(value));

  bool inMyList(String id) => myList.any((m) => m.id == id);

  Future<void> toggleMyList(MetaItem item) async {
    if (inMyList(item.id)) {
      myList.removeWhere((m) => m.id == item.id);
    } else {
      myList.insert(0, item);
    }
    await _save('myList', myList.map((m) => m.toJson()).toList());
    notifyListeners();
  }

  Future<void> addHistory(MetaItem item) async {
    history.removeWhere((m) => m.id == item.id);
    history.insert(0, item);
    if (history.length > 60) history = history.sublist(0, 60);
    await _save('history', history.map((m) => m.toJson()).toList());
    notifyListeners();
  }

  Future<void> clearHistory() async {
    history = [];
    await _save('history', const []);
    notifyListeners();
  }

  ContinueEntry? continueFor(String id) {
    for (final e in continueWatching) {
      if (e.id == id) return e;
    }
    return null;
  }

  Future<void> saveProgress(ContinueEntry entry) async {
    // Finished (or barely started) titles drop off Continue Watching.
    continueWatching.removeWhere((e) => e.id == entry.id);
    if (entry.positionSec > 20 && entry.progress < 0.95) {
      continueWatching.insert(0, entry);
    }
    await _save(
        'continueWatching', continueWatching.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  Future<void> removeContinue(String id) async {
    continueWatching.removeWhere((e) => e.id == id);
    await _save(
        'continueWatching', continueWatching.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  Future<void> addProvider(Provider p) async {
    providers.removeWhere((e) => e.manifestUrl == p.manifestUrl);
    providers.add(p);
    await _save('providers', providers.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  Future<void> removeProvider(Provider p) async {
    providers.removeWhere((e) => e.manifestUrl == p.manifestUrl);
    await _save('providers', providers.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  Future<void> setM3uUrl(String url) async {
    m3uUrl = url.trim();
    await _prefs.setString('m3uUrl', m3uUrl);
    notifyListeners();
  }

  Future<void> setAspectMode(String mode) async {
    aspectMode = mode;
    await _prefs.setString('aspectModeV2', mode);
  }

  Future<void> setPlayerPortrait(bool portrait) async {
    playerPortrait = portrait;
    await _prefs.setBool('playerPortrait', portrait);
  }

  Future<void> setTvMode(String mode) async {
    tvMode = mode;
    await _prefs.setString('tvMode', mode);
    notifyListeners();
  }

  Future<void> setAudioLanguage(String code) async {
    if (!isValidLanguageCode(code)) return;
    audioLanguage = code;
    await _prefs.setString('audioLanguage', code);
    notifyListeners();
  }

  Future<void> setSubtitleLanguage(String code) async {
    if (!isValidLanguageCode(code, allowNone: true)) return;
    subtitleLanguage = code;
    await _prefs.setString('subtitleLanguage', code);
    notifyListeners();
  }

  Future<void> setAutoplayNext(bool value) async {
    autoplayNext = value;
    await _prefs.setBool('autoplayNext', value);
    notifyListeners();
  }

  Future<void> setPreferredQuality(int height) async {
    preferredQuality = parsePreferredQuality(height);
    await _prefs.setInt('preferredQuality', preferredQuality);
    notifyListeners();
  }

  Future<void> setSeekSeconds(int seconds) async {
    seekSeconds = parseSeekSeconds(seconds);
    await _prefs.setInt('seekSeconds', seekSeconds);
    notifyListeners();
  }

  /// Everything phone→TV import carries. Generic settings only —
  /// no account credentials are stored by the app.
  Map<String, dynamic> exportPayload() => {
        'app': 'cinefinder',
        'v': 1,
        'providers': providers.map((e) => e.toJson()).toList(),
        'myList': myList.map((e) => e.toJson()).toList(),
        'history': history.map((e) => e.toJson()).toList(),
        'continueWatching': continueWatching.map((e) => e.toJson()).toList(),
        'm3uUrl': m3uUrl,
        'settings': {
          'aspectMode': aspectMode,
          'playerPortrait': playerPortrait,
          'audioLanguage': audioLanguage,
          'subtitleLanguage': subtitleLanguage,
          'autoplayNext': autoplayNext,
          'seekSeconds': seekSeconds,
          'preferredQuality': preferredQuality,
        },
      };

  /// Merge an imported payload: union by id / manifest URL, newest
  /// Continue Watching entry wins. Returns per-category counts added.
  Future<Map<String, int>> mergePayload(Map<String, dynamic> payload) async {
    List<Map<String, dynamic>> listOf(String key) =>
        (payload[key] is List ? payload[key] as List : const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
    final counts = <String, int>{
      'providers': 0,
      'myList': 0,
      'history': 0,
      'continueWatching': 0,
      'liveTv': 0,
    };

    for (final j in listOf('providers')) {
      final provider = Provider.fromJson(j);
      if (provider.manifestUrl.isEmpty) continue;
      if (!providers.any((e) => e.manifestUrl == provider.manifestUrl)) {
        providers.add(provider);
        counts['providers'] = counts['providers']! + 1;
      }
    }
    for (final j in listOf('myList')) {
      final item = MetaItem.fromJson(j);
      if (item.id.isNotEmpty &&
          !inMyList(item.id) &&
          (!kKidsMode || isKidsSafe(item))) {
        myList.add(item);
        counts['myList'] = counts['myList']! + 1;
      }
    }
    for (final j in listOf('history')) {
      final item = MetaItem.fromJson(j);
      if (item.id.isNotEmpty &&
          !history.any((e) => e.id == item.id) &&
          (!kKidsMode || isKidsSafe(item))) {
        history.add(item);
        counts['history'] = counts['history']! + 1;
      }
    }
    if (history.length > 60) history = history.sublist(0, 60);
    for (final j in listOf('continueWatching')) {
      final entry = ContinueEntry.fromJson(j);
      if (kKidsMode && !isKidsSafeContinue(entry)) continue;
      final existing = continueFor(entry.id);
      if (existing == null) {
        continueWatching.add(entry);
        counts['continueWatching'] = counts['continueWatching']! + 1;
      } else if (entry.updatedAt > existing.updatedAt) {
        continueWatching.removeWhere((e) => e.id == entry.id);
        continueWatching.add(entry);
        counts['continueWatching'] = counts['continueWatching']! + 1;
      }
    }
    continueWatching.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final incomingM3u = (payload['m3uUrl'] ?? '').toString().trim();
    if (!kKidsMode && incomingM3u.isNotEmpty && incomingM3u != m3uUrl) {
      m3uUrl = incomingM3u;
      await _prefs.setString('m3uUrl', m3uUrl);
      counts['liveTv'] = 1;
    }
    final settings = payload['settings'];
    if (settings is Map) {
      if (const {'Fit', 'Fill', 'Stretch', '16:9', '4:3'}
          .contains(settings['aspectMode'])) {
        await setAspectMode(settings['aspectMode'] as String);
      }
      if (settings['playerPortrait'] is bool) {
        await setPlayerPortrait(settings['playerPortrait'] as bool);
      }
      if (isValidLanguageCode(settings['audioLanguage']?.toString())) {
        await setAudioLanguage(settings['audioLanguage'].toString());
      }
      if (isValidLanguageCode(settings['subtitleLanguage']?.toString(),
          allowNone: true)) {
        await setSubtitleLanguage(settings['subtitleLanguage'].toString());
      }
      if (settings['autoplayNext'] is bool) {
        await setAutoplayNext(settings['autoplayNext'] as bool);
      }
      if (settings.containsKey('preferredQuality')) {
        await setPreferredQuality(parsePreferredQuality(
            settings['preferredQuality'],
            fallback: preferredQuality));
      }
      if (settings.containsKey('seekSeconds')) {
        await setSeekSeconds(
            parseSeekSeconds(settings['seekSeconds'], fallback: seekSeconds));
      }
    }

    await _save('providers', providers.map((e) => e.toJson()).toList());
    await _save('myList', myList.map((e) => e.toJson()).toList());
    await _save('history', history.map((e) => e.toJson()).toList());
    await _save(
        'continueWatching', continueWatching.map((e) => e.toJson()).toList());
    notifyListeners();
    return counts;
  }
}
