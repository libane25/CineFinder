import 'dart:io';

import 'package:cinefinder/downloads.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ignore: unnecessary_overrides
class _RealHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  HttpOverrides.global = _RealHttp();
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late Directory tmp;

  setUp(() async {
    HttpOverrides.global = _RealHttp();
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('cf_dl_test');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final range = req.headers.value('range');
      var start = 0;
      if (range != null) {
        start = int.parse(range.replaceAll(RegExp(r'[^0-9]'), ''));
        req.response.statusCode = 206;
      }
      const total = 2 * 1024 * 1024;
      req.response.headers.contentLength = total - start;
      // Slow drip so pause/cancel land mid-transfer.
      for (var i = start; i < total; i += 16384) {
        req.response.add(List.filled(16384, 7));
        await req.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await req.response.close();
    });
    await DownloadManager.instance.init();
  });

  tearDown(() async {
    await DownloadManager.instance.pauseAll();
    DownloadManager.instance.tasks.clear();
    await server.close(force: true);
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('pause stops transfer, keeps partial, progress freezes', () async {
    final url = 'http://127.0.0.1:${server.port}/movie.mp4';
    final task = await DownloadManager.instance
        .start(url: url, fileName: 'pause-test.mp4');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(task.status, DownloadStatus.downloading);
    await DownloadManager.instance.pause(task)
        .timeout(const Duration(seconds: 5));
    expect(task.status, DownloadStatus.paused);
    final receivedAtPause = task.received;
    expect(receivedAtPause, greaterThan(0));
    expect(await File(task.path).exists(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(task.received, receivedAtPause,
        reason: 'no bytes after pause');
  });

  test('cancel stops transfer and deletes partial', () async {
    final url = 'http://127.0.0.1:${server.port}/movie2.mp4';
    final task = await DownloadManager.instance
        .start(url: url, fileName: 'cancel-test.mp4');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final path = task.path;
    await DownloadManager.instance.cancel(task)
        .timeout(const Duration(seconds: 5));
    expect(DownloadManager.instance.tasks.contains(task), isFalse);
    expect(await File(path).exists(), isFalse);
  });

  test('pauseAll (app backgrounded) pauses active download', () async {
    final url = 'http://127.0.0.1:${server.port}/movie3.mp4';
    final task = await DownloadManager.instance
        .start(url: url, fileName: 'bg-test.mp4');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await DownloadManager.instance.pauseAll()
        .timeout(const Duration(seconds: 5));
    expect(task.status, DownloadStatus.paused);
  });
}
