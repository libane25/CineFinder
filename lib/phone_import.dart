import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'store.dart';
import 'widgets.dart';

/// Phone → TV settings import over the local network.
///
/// The TV starts a one-time HTTP server (random token + 6-digit code,
/// 5-minute expiry, single use) and shows a QR code. The phone scans it
/// (or types IP + port + code) and POSTs its exported providers / Live TV
/// / My List / history / Continue Watching / settings, which the TV merges
/// generically. Nothing leaves the LAN and no account login is involved.
class ImportSession {
  final HttpServer server;
  final String host;
  final String token;
  final String code;
  final DateTime expiresAt;
  bool used = false;

  ImportSession(this.server, this.host, this.token, this.code, this.expiresAt);

  int get port => server.port;
  String get qrData => jsonEncode({
        'app': 'cinefinder-import',
        'v': 1,
        'host': host,
        'port': port,
        'token': token,
        'code': code,
      });
}

String _randomToken() {
  final r = Random.secure();
  return List.generate(24, (_) => r.nextInt(256))
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

Future<String> _lanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false);
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (ip.startsWith('192.168.') ||
            ip.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
          return ip;
        }
      }
    }
    for (final iface in interfaces) {
      if (iface.addresses.isNotEmpty) return iface.addresses.first.address;
    }
  } catch (_) {}
  return '127.0.0.1';
}

/// Starts the one-time import server. [onImported] receives merge counts.
Future<ImportSession> startImportServer(
    void Function(Map<String, int> counts) onImported) async {
  final token = _randomToken();
  final code = (100000 + Random.secure().nextInt(900000)).toString();
  final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
  final session = ImportSession(server, await _lanAddress(), token, code,
      DateTime.now().add(const Duration(minutes: 5)));

  Timer(const Duration(minutes: 5), () async {
    if (!session.used) await server.close(force: true);
  });

  server.listen((request) async {
    Future<void> reply(int status, Map<String, dynamic> body) async {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    }

    if (session.used || DateTime.now().isAfter(session.expiresAt)) {
      await reply(410, {'ok': false, 'error': 'expired'});
      return;
    }
    if (request.method == 'GET' && request.uri.path == '/ping') {
      await reply(200, {'ok': true, 'app': 'cinefinder'});
      return;
    }
    if (request.method != 'POST' || request.uri.path != '/import') {
      await reply(404, {'ok': false});
      return;
    }
    // QR sends token+code; manual entry sends the 6-digit code only.
    final givenToken = request.uri.queryParameters['token'] ?? '';
    if (request.uri.queryParameters['code'] != code ||
        (givenToken.isNotEmpty && givenToken != token)) {
      await reply(403, {'ok': false, 'error': 'bad code'});
      return;
    }
    try {
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > 2 * 1024 * 1024) {
          await reply(413, {'ok': false, 'error': 'too large'});
          return;
        }
      }
      final payload = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final counts = await Store.instance.mergePayload(payload);
      session.used = true;
      await reply(200, {'ok': true, 'counts': counts});
      onImported(counts);
      await server.close(force: true);
    } catch (e) {
      await reply(400, {'ok': false, 'error': '$e'});
    }
  });
  return session;
}

Future<Map<String, int>> sendToTv({
  required String host,
  required int port,
  required String token,
  required String code,
}) async {
  final uri =
      Uri.http('$host:$port', '/import', {'token': token, 'code': code});
  final res = await http
      .post(uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(Store.instance.exportPayload()))
      .timeout(const Duration(seconds: 15));
  final body = jsonDecode(res.body) as Map<String, dynamic>;
  if (res.statusCode != 200 || body['ok'] != true) {
    throw Exception(body['error'] ?? 'TV rejected the import');
  }
  return (body['counts'] as Map)
      .map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
}

String countsText(Map<String, int> c) =>
    '${c['providers'] ?? 0} providers · ${c['myList'] ?? 0} saved · '
    '${c['continueWatching'] ?? 0} continue watching'
    '${(c['liveTv'] ?? 0) > 0 ? ' · Live TV playlist' : ''}';

/// TV side: QR + code, waits for the phone.
class ReceiveFromPhoneScreen extends StatefulWidget {
  const ReceiveFromPhoneScreen({super.key});

  @override
  State<ReceiveFromPhoneScreen> createState() => _ReceiveFromPhoneScreenState();
}

class _ReceiveFromPhoneScreenState extends State<ReceiveFromPhoneScreen> {
  ImportSession? _session;
  Map<String, int>? _done;
  String? _error;
  Timer? _ticker;
  int _secondsLeft = 300;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final session = await startImportServer((counts) {
        if (mounted) setState(() => _done = counts);
      });
      if (!mounted) {
        await session.server.close(force: true);
        return;
      }
      setState(() => _session = session);
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _secondsLeft =
            session.expiresAt.difference(DateTime.now()).inSeconds);
        if (_secondsLeft <= 0) _ticker?.cancel();
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not start: $e');
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _session?.server.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Receive from phone'),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 110, 24, 40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_done != null) ...[
              const Icon(Icons.check_circle,
                  color: Color(0xFF16A34A), size: 72),
              const SizedBox(height: 16),
              const Text('Imported from your phone',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(countsText(_done!),
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 16)),
              const SizedBox(height: 24),
              FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done')),
            ] else if (_error != null)
              Text(_error!, style: const TextStyle(fontSize: 16))
            else if (s == null)
              const CircularProgressIndicator(color: kAccent)
            else if (_secondsLeft <= 0) ...[
              const Text('Code expired',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 16),
              FilledButton(
                  autofocus: true,
                  onPressed: () {
                    setState(() {
                      _session = null;
                      _secondsLeft = 300;
                    });
                    _start();
                  },
                  child: const Text('New code')),
            ] else ...[
              const Text('Scan with CineFinder on your phone',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                  'Library → Send to TV. Same Wi-Fi network. '
                  'Providers, Live TV, My List and Continue Watching transfer.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 15)),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24)),
                child: QrImageView(data: s.qrData, size: 240),
              ),
              const SizedBox(height: 20),
              Text('Code  ${s.code}',
                  style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 6)),
              const SizedBox(height: 6),
              Text(
                  '${s.host} : ${s.port}   ·   expires in '
                  '${(_secondsLeft ~/ 60)}:${(_secondsLeft % 60).toString().padLeft(2, '0')}',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 15)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Phone side: scan the TV QR or type IP + port + code.
class SendToTvScreen extends StatefulWidget {
  const SendToTvScreen({super.key});

  @override
  State<SendToTvScreen> createState() => _SendToTvScreenState();
}

class _SendToTvScreenState extends State<SendToTvScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController();
  final _code = TextEditingController();
  bool _scanning = false;
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send(String host, int port, String token, String code) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final counts =
          await sendToTv(host: host, port: port, token: token, code: code);
      if (mounted) {
        setState(() => _status = 'Sent ✓  ${countsText(counts)}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status =
            'Could not reach the TV. Same Wi-Fi? Code still valid?\n$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onScan(String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['app'] != 'cinefinder-import') return;
      setState(() => _scanning = false);
      _send(j['host'].toString(), (j['port'] as num).toInt(),
          j['token'].toString(), j['code'].toString());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_scanning) {
      return Scaffold(
        appBar: glassAppBar(context, 'Scan TV code'),
        body: MobileScanner(
          onDetect: (capture) {
            for (final barcode in capture.barcodes) {
              final raw = barcode.rawValue;
              if (raw != null) {
                _onScan(raw);
                break;
              }
            }
          },
        ),
      );
    }
    final store = Store.instance;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Send to TV'),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            18, MediaQuery.of(context).padding.top + 84, 18, 60),
        children: [
          Text(
            'On the TV open Library → Receive from phone, then scan its '
            'QR code. This sends ${store.providers.length} providers, '
            '${store.myList.length} saved titles, Continue Watching and '
            'your Live TV playlist over your Wi-Fi.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : () => setState(() => _scanning = true),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan TV QR code'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 22),
            child: Row(children: [
              Expanded(child: Divider()),
              Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('or type it')),
              Expanded(child: Divider()),
            ]),
          ),
          Row(children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _host,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'TV address', hintText: '192.168.1.50'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _port,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Port'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Code'),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            'Address, port and code are shown under the QR code on the TV.',
            style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55), fontSize: 12.5),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _send(
                    _host.text.trim(),
                    int.tryParse(_port.text.trim()) ?? 0,
                    '',
                    _code.text.trim()),
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Send'),
          ),
          if (_status != null) ...[
            const SizedBox(height: 20),
            Text(_status!, style: const TextStyle(fontSize: 15)),
          ],
        ],
      ),
    );
  }
}
