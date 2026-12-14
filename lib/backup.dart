import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'store.dart';

/// Backup export/import: a single JSON file carrying the same generic
/// payload as phone→TV import (providers, My List, history, Continue
/// Watching, Live TV URL, settings). Lets the user keep everything
/// across a reinstall. No account credentials are stored by the app.

String encodeBackup(Map<String, dynamic> payload) =>
    const JsonEncoder.withIndent('  ')
        .convert({...payload, 'exportedAt': DateTime.now().toIso8601String()});

/// Parses and validates a backup file's contents.
/// Throws [FormatException] if it is not a CineFinder backup.
Map<String, dynamic> decodeBackup(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw const FormatException('Not a CineFinder backup file');
  }
  final payload = Map<String, dynamic>.from(decoded);
  if (payload['app'] != 'cinefinder') {
    throw const FormatException('Not a CineFinder backup file');
  }
  return payload;
}

String backupFileName() {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'cinefinder-backup-${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}.json';
}

/// Saves the backup via the system save dialog.
/// Returns false if the user cancelled.
Future<bool> exportBackupToFile() async {
  final bytes = Uint8List.fromList(
      utf8.encode(encodeBackup(Store.instance.exportPayload())));
  final uri = await FilePicker.saveFile(
    fileName: backupFileName(),
    bytes: bytes,
    mimeType: 'application/json',
    dialogTitle: 'Save CineFinder backup',
  );
  return uri != null;
}

/// Picks a backup file and merges it into the store.
/// Returns merge counts, or null if the user cancelled.
Future<Map<String, int>?> importBackupFromFile() async {
  final file = await FilePicker.pickFile(
    dialogTitle: 'Choose CineFinder backup',
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  final path = file?.path;
  if (path == null) return null;
  final text = await File(path).readAsString();
  return Store.instance.mergePayload(decodeBackup(text));
}

String describeCounts(Map<String, int> counts) {
  final parts = <String>[
    if ((counts['providers'] ?? 0) > 0) '${counts['providers']} provider(s)',
    if ((counts['myList'] ?? 0) > 0) '${counts['myList']} My List title(s)',
    if ((counts['history'] ?? 0) > 0) '${counts['history']} history item(s)',
    if ((counts['continueWatching'] ?? 0) > 0)
      '${counts['continueWatching']} Continue Watching',
    if ((counts['liveTv'] ?? 0) > 0) 'Live TV playlist',
  ];
  return parts.isEmpty ? 'nothing new (already up to date)' : parts.join(', ');
}
