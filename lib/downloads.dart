import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum DownloadStatus { downloading, paused, failed, completed }

class DownloadTask {
  final String id;
  String name;
  final String url;
  String path;
  int total; // bytes, 0 = unknown
  int received;
  DownloadStatus status;
  double speedBps = 0;
  String? poster;
  String? metaId;
  String? metaType;
  String? error;

  DownloadTask({
    required this.id,
    required this.name,
    required this.url,
    required this.path,
    this.total = 0,
    this.received = 0,
    this.status = DownloadStatus.paused,
    this.poster,
    this.metaId,
    this.metaType,
    this.error,
  });

  double get progress => total > 0 ? (received / total).clamp(0.0, 1.0) : 0;

  Duration? get eta {
    if (status != DownloadStatus.downloading || speedBps <= 0 || total <= 0) {
      return null;
    }
    final remaining = total - received;
    if (remaining <= 0) return Duration.zero;
    return Duration(seconds: (remaining / speedBps).round());
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'path': path,
        'total': total,
        'received': received,
        'status': status.name,
        'poster': poster,
        'metaId': metaId,
        'metaType': metaType,
      };

  factory DownloadTask.fromJson(Map<String, dynamic> j) {
    var status = DownloadStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => DownloadStatus.paused,
    );
    // A task that was downloading when the app died resumes as paused.
    if (status == DownloadStatus.downloading) status = DownloadStatus.paused;
    return DownloadTask(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? 'Download',
      url: j['url']?.toString() ?? '',
      path: j['path']?.toString() ?? '',
      total: (j['total'] as num?)?.toInt() ?? 0,
      received: (j['received'] as num?)?.toInt() ?? 0,
      status: status,
      poster: j['poster']?.toString(),
      metaId: j['metaId']?.toString(),
      metaType: j['metaType']?.toString(),
    );
  }
}

/// In-app direct-stream downloader with working pause / resume / cancel.
///
/// Pause cancels the HTTP stream and keeps the partial file; resume sends
/// `Range: bytes=<received>-` and appends (restarting cleanly if the server
/// ignores Range and answers 200). Cancel stops the stream and deletes the
/// partial file. State is persisted so paused downloads survive relaunch.
class DownloadManager extends ChangeNotifier with WidgetsBindingObserver {
  static final DownloadManager instance = DownloadManager._();
  DownloadManager._();

  static const _channel = MethodChannel('cinefinder/system');

  final List<DownloadTask> tasks = [];
  final Map<String, StreamSubscription<List<int>>> _subs = {};
  final Map<String, IOSink> _sinks = {};
  final Map<String, http.Client> _clients = {};
  final Map<String, Completer<void>> _completers = {};
  final Map<String, Future<void>> _runFutures = {};
  bool _initialized = false;
  DateTime _lastServiceSync = DateTime.fromMillisecondsSinceEpoch(0);
  bool _serviceRunning = false;
  Directory? _dir;
  int freeBytes = 0;
  Timer? _notifyTimer;

  List<DownloadTask> get active =>
      tasks.where((t) => t.status != DownloadStatus.completed).toList();
  List<DownloadTask> get completed =>
      tasks.where((t) => t.status == DownloadStatus.completed).toList();

  Future<Directory> _downloadsDir() async {
    if (_dir != null) return _dir!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/Downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      final id = call.arguments?.toString();
      final task = tasks.where((t) => t.id == id).firstOrNull;
      if (task == null) return null;
      if (call.method == 'downloadPause') await pause(task);
      if (call.method == 'downloadCancel') await cancel(task);
      return null;
    });
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('downloads');
    if (raw != null && raw.isNotEmpty) {
      try {
        tasks.addAll((jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => DownloadTask.fromJson(Map<String, dynamic>.from(e))));
      } catch (_) {}
    }
    // Reconcile with disk: real partial size wins, missing files drop out
    // (completed) or reset (partial).
    final dir = await _downloadsDir();
    final known = tasks.map((t) => t.path).toSet();
    for (final t in List.of(tasks)) {
      final f = File(t.path);
      if (await f.exists()) {
        final len = await f.length();
        if (t.status == DownloadStatus.completed) {
          t.received = len;
          t.total = len;
        } else {
          t.received = len;
        }
      } else if (t.status == DownloadStatus.completed) {
        tasks.remove(t);
      } else {
        t.received = 0;
      }
    }
    // Adopt orphan video files already in the folder.
    await for (final e in dir.list()) {
      if (e is File && !known.contains(e.path) && _isVideo(e.path)) {
        final len = await e.length();
        if (len > 1024 * 1024) {
          tasks.add(DownloadTask(
            id: 'file-${e.path.hashCode}',
            name: e.path.split('/').last,
            url: '',
            path: e.path,
            total: len,
            received: len,
            status: DownloadStatus.completed,
          ));
        }
      }
    }
    await _persist();
    await refreshFreeSpace();
    notifyListeners();
  }

  /// iOS suspension safety: when app leaves foreground, pause every
  /// transfer immediately so no network/wakelock drains battery in
  /// background. Partial files kept, resume is manual (Range).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android: foreground service keeps downloads running in background.
    // iOS/other: auto-pause to protect battery (no background transfer).
    if (Platform.isAndroid) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      pauseAll();
    }
  }

  /// Android foreground service: runs ONLY while a download is active,
  /// stops immediately on pause/complete/cancel (no idle battery drain).
  void _syncService({bool force = false}) {
    if (!Platform.isAndroid) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastServiceSync).inMilliseconds < 1000) {
      return;
    }
    _lastServiceSync = now;
    final active =
        tasks.where((t) => t.status == DownloadStatus.downloading).toList();
    if (active.isEmpty) {
      if (_serviceRunning) {
        _serviceRunning = false;
        _channel.invokeMethod('stopDownloadService').catchError((_) => null);
      }
      return;
    }
    final t = active.first;
    final pct = t.total > 0 ? (t.progress * 100).round() : -1;
    final extra = active.length > 1 ? ' (+${active.length - 1} more)' : '';
    _serviceRunning = true;
    _channel.invokeMethod('startDownloadService', {
      'id': t.id,
      'title': t.name,
      'text': pct >= 0
          ? '$pct% · ${formatBytes(t.received)} / ${formatBytes(t.total)}$extra'
          : '${formatBytes(t.received)} downloaded$extra',
      'percent': pct,
    }).catchError((_) => null);
  }

  Future<void> pauseAll() async {
    for (final t in List.of(tasks)) {
      if (t.status == DownloadStatus.downloading) await pause(t);
    }
  }

  bool _isVideo(String p) =>
      RegExp(r'\.(mp4|mkv|mov|webm|avi|m4v|ts)$', caseSensitive: false)
          .hasMatch(p);

  Future<void> refreshFreeSpace() async {
    try {
      freeBytes = await _channel.invokeMethod<int>('getFreeBytes') ?? 0;
    } catch (_) {
      freeBytes = 0;
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'downloads', jsonEncode(tasks.map((t) => t.toJson()).toList()));
  }

  void _throttledNotify() {
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 400), () {
      notifyListeners();
      _persist();
    });
  }

  static String sanitize(String name) {
    var n = name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_').trim();
    if (n.isEmpty) n = 'video.mp4';
    if (!_isVideoStatic(n)) n = '$n.mp4';
    return n;
  }

  static bool _isVideoStatic(String p) =>
      RegExp(r'\.(mp4|mkv|mov|webm|avi|m4v|ts)$', caseSensitive: false)
          .hasMatch(p);

  /// Starts (or returns the existing) download for [url].
  Future<DownloadTask> start({
    required String url,
    required String fileName,
    String? poster,
    String? metaId,
    String? metaType,
  }) async {
    for (final t in tasks) {
      if (t.url == url && t.status != DownloadStatus.completed) {
        if (t.status != DownloadStatus.downloading) await resume(t);
        return t;
      }
    }
    final dir = await _downloadsDir();
    var name = sanitize(fileName);
    var path = '${dir.path}/$name';
    var n = 2;
    while (await File(path).exists() || tasks.any((t) => t.path == path)) {
      final dot = name.lastIndexOf('.');
      final base = dot > 0 ? name.substring(0, dot) : name;
      final ext = dot > 0 ? name.substring(dot) : '';
      path = '${dir.path}/$base ($n)$ext';
      n++;
    }
    final task = DownloadTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: path.split('/').last,
      url: url,
      path: path,
      poster: poster,
      metaId: metaId,
      metaType: metaType,
    );
    tasks.insert(0, task);
    await _persist();
    notifyListeners();
    _launch(task);
    return task;
  }

  void _launch(DownloadTask task) {
    if (_runFutures.containsKey(task.id)) return;
    final future = _run(task);
    _runFutures[task.id] = future;
    unawaited(future.whenComplete(() => _runFutures.remove(task.id)));
  }

  Future<void> _run(DownloadTask task) async {
    task.status = DownloadStatus.downloading;
    _syncService(force: true);
    task.error = null;
    task.speedBps = 0;
    notifyListeners();

    final file = File(task.path);
    var existing = await file.exists() ? await file.length() : 0;
    task.received = existing;

    final client = http.Client();
    _clients[task.id] = client;
    try {
      final request = http.Request('GET', Uri.parse(task.url));
      request.headers['User-Agent'] = 'CineFinder/1.0 (Android)';
      if (existing > 0) request.headers['Range'] = 'bytes=$existing-';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (task.status != DownloadStatus.downloading) {
        // Paused/cancelled while waiting for headers: drop response.
        await response.stream.drain<void>().timeout(
            const Duration(seconds: 2), onTimeout: () {});
        return;
      }

      if (response.statusCode == 416 && existing > 0) {
        // Range not satisfiable: file is already complete.
        task.total = existing;
        task.received = existing;
        await _finish(task);
        return;
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final append = existing > 0 && response.statusCode == 206;
      if (!append) existing = 0;
      final contentLength = response.contentLength ?? 0;
      task.total = contentLength > 0 ? existing + contentLength : task.total;
      task.received = existing;

      final sink =
          file.openWrite(mode: append ? FileMode.append : FileMode.write);
      _sinks[task.id] = sink;

      var lastBytes = task.received;
      var sinceFlush = 0;
      var lastTime = DateTime.now();
      final done = Completer<void>();
      _completers[task.id] = done;
      unawaited(sink.done.then((_) {}, onError: (Object e) {
        if (!done.isCompleted) done.completeError(e);
      }));
      _subs[task.id] = response.stream.listen(
        (chunk) {
          sink.add(chunk);
          sinceFlush += chunk.length;
          if (sinceFlush >= 4 * 1024 * 1024) {
            sinceFlush = 0;
            _subs[task.id]?.pause();
            sink.flush().whenComplete(() {
              if (task.status == DownloadStatus.downloading) {
                _subs[task.id]?.resume();
              }
            });
          }
          task.received += chunk.length;
          final now = DateTime.now();
          final dt = now.difference(lastTime).inMilliseconds;
          if (dt >= 500) {
            final inst = (task.received - lastBytes) * 1000 / dt;
            task.speedBps =
                task.speedBps == 0 ? inst : task.speedBps * 0.6 + inst * 0.4;
            lastBytes = task.received;
            lastTime = now;
          }
          _throttledNotify();
          _syncService();
        },
        onError: (Object e) {
          if (!done.isCompleted) done.completeError(e);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
      _completers.remove(task.id);
      await _closeIo(task);
      if (task.status == DownloadStatus.downloading) {
        if (task.total > 0 && task.received < task.total) {
          // Stream ended early: keep partial, mark paused for resume.
          task.status = DownloadStatus.paused;
          task.error = 'Connection ended early — resume to continue';
        } else {
          await _finish(task);
          return;
        }
      }
    } catch (e) {
      await _closeIo(task);
      if (task.status == DownloadStatus.downloading) {
        task.status = DownloadStatus.failed;
        task.error = e.toString();
      }
    } finally {
      _clients.remove(task.id)?.close();
      task.speedBps = 0;
      _syncService(force: true);
      await _persist();
      await refreshFreeSpace();
      notifyListeners();
    }
  }

  Future<void> _finish(DownloadTask task) async {
    await _closeIo(task);
    final f = File(task.path);
    if (await f.exists()) {
      task.received = await f.length();
      task.total = task.received;
    }
    task.status = DownloadStatus.completed;
    _syncService(force: true);
    task.error = null;
    await _persist();
    notifyListeners();
  }

  Future<void> _closeIo(DownloadTask task) async {
    final sub = _subs.remove(task.id);
    if (sub != null) await sub.cancel();
    final sink = _sinks.remove(task.id);
    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
    }
  }

  /// Pauses: stops the stream immediately, keeps the partial file.
  Future<void> pause(DownloadTask task) async {
    if (task.status != DownloadStatus.downloading) return;
    task.status = DownloadStatus.paused;
    _syncService(force: true);
    task.speedBps = 0;
    final done = _completers.remove(task.id);
    if (done != null && !done.isCompleted) done.complete();
    _clients.remove(task.id)?.close();
    await _closeIo(task);
    await _runFutures[task.id]
        ?.timeout(const Duration(seconds: 3), onTimeout: () {});
    final f = File(task.path);
    if (await f.exists()) task.received = await f.length();
    await _persist();
    notifyListeners();
  }

  /// Resumes with a Range request from the partial file size.
  Future<void> resume(DownloadTask task) async {
    if (task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.completed ||
        task.url.isEmpty) {
      return;
    }
    _launch(task);
  }

  /// Cancels: stops the stream and deletes the partial file.
  Future<void> cancel(DownloadTask task) async {
    task.status = DownloadStatus.paused; // stop _run from marking failed
    _syncService(force: true);
    final done = _completers.remove(task.id);
    if (done != null && !done.isCompleted) done.complete();
    _clients.remove(task.id)?.close();
    await _closeIo(task);
    await _runFutures[task.id]
        ?.timeout(const Duration(seconds: 3), onTimeout: () {});
    tasks.remove(task);
    try {
      final f = File(task.path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    await _persist();
    await refreshFreeSpace();
    notifyListeners();
  }

  Future<void> deleteCompleted(DownloadTask task) async {
    tasks.remove(task);
    try {
      final f = File(task.path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    await _persist();
    await refreshFreeSpace();
    notifyListeners();
  }
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[i]}';
}

String formatSpeed(double bps) =>
    bps <= 0 ? '' : '${formatBytes(bps.round())}/s';

String formatEta(Duration? d) {
  if (d == null) return '';
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m left';
  if (d.inMinutes > 0) return '${d.inMinutes}m ${d.inSeconds % 60}s left';
  return '${d.inSeconds}s left';
}
