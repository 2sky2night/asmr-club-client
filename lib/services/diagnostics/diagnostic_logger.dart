import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum DiagnosticLevel { debug, info, warning, error, fatal }

/// 本地优先的诊断日志记录器。
///
/// Dart 与原生日志分文件写入，避免跨运行时竞争同一个文件。所有日志在写入前
/// 都会经过统一清洗，调用方不应再传入原始路径、媒体标题或用户搜索词。
class DiagnosticLogger {
  DiagnosticLogger._();

  static final DiagnosticLogger instance = DiagnosticLogger._();
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.example.asmr_club_client/path_resolver',
  );
  static const int _maxFileBytes = 2 * 1024 * 1024;
  static const int _maxTotalBytes = 10 * 1024 * 1024;

  Future<void>? _initialization;
  Directory? _rootDirectory;
  Directory? _logDirectory;
  IOSink? _sink;
  File? _currentFile;
  int _currentBytes = 0;
  int _part = 0;
  String? _salt;
  String? _sessionId;
  int _sequence = 0;
  Map<String, Object?> _deviceInfo = const {};
  Future<void> _writeQueue = Future<void>.value();

  bool get isInitialized =>
      _rootDirectory != null && _logDirectory != null && _sink != null;
  Directory? get rootDirectory => _rootDirectory;
  Directory? get logDirectory => _logDirectory;
  String get sessionId => _sessionId ?? 'uninitialized';
  Map<String, Object?> get deviceInfo =>
      Map<String, Object?>.unmodifiable(_deviceInfo);

  Future<void> initialize() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final root = Directory(p.join(supportDirectory.path, 'diagnostics'));
      final logDirectory = Directory(p.join(root.path, 'dart'));
      await logDirectory.create(recursive: true);

      _rootDirectory = root;
      _logDirectory = logDirectory;
      _salt = await _loadOrCreateSalt(File(p.join(root.path, 'salt.txt')));
      _sessionId = _randomHex(8);
      final sessionId = _sessionId!;
      _openSink();
      await _cleanupOldFiles();

      try {
        await _nativeChannel.invokeMethod<void>(
          'setDiagnosticSessionId',
          <String, Object>{'sessionId': sessionId},
        );
        final nativeInfo = await _nativeChannel
            .invokeMapMethod<String, dynamic>('getDiagnosticDeviceInfo');
        if (nativeInfo != null) {
          _deviceInfo = Map<String, Object?>.from(nativeInfo);
        }
      } catch (_) {
        // 原生通道不可用时仍保留 Dart 日志能力。
      }

      log(
        'diagnostics.session.start',
        data: <String, Object?>{
          'device': _deviceInfo,
          'dartVersion': Platform.version,
        },
      );
    } catch (error, stackTrace) {
      debugPrint('诊断日志初始化失败: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  void log(
    String event, {
    DiagnosticLevel level = DiagnosticLevel.info,
    String? message,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) {
    if (!isInitialized) return;

    final record = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'sessionId': sessionId,
      'seq': ++_sequence,
      'level': level.name,
      'event': event,
      if (message != null) 'message': sanitizeText(message),
      if (error != null) 'error': sanitizeText(error.toString()),
      if (stackTrace != null) 'stack': sanitizeText(stackTrace.toString()),
      if (data != null && data.isNotEmpty) 'data': _sanitizeValue(data),
    };

    _writeQueue = _writeQueue
        .then((_) => _append(record))
        .catchError((Object _) {});
  }

  void debug(String event, {Map<String, Object?>? data}) =>
      log(event, level: DiagnosticLevel.debug, data: data);

  void info(String event, {String? message, Map<String, Object?>? data}) =>
      log(event, level: DiagnosticLevel.info, message: message, data: data);

  void warning(
    String event, {
    String? message,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => log(
    event,
    level: DiagnosticLevel.warning,
    message: message,
    error: error,
    stackTrace: stackTrace,
    data: data,
  );

  void error(
    String event, {
    String? message,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => log(
    event,
    level: DiagnosticLevel.error,
    message: message,
    error: error,
    stackTrace: stackTrace,
    data: data,
  );

  Future<void> flush() => _writeQueue;

  Future<void> close() async {
    await flush();
    try {
      await _sink?.flush();
      await _sink?.close();
    } catch (_) {}
    _sink = null;
  }

  String? pathHash(String? value) {
    if (value == null || value.isEmpty) return null;
    final digest = sha256.convert(utf8.encode('${_salt ?? ''}|$value'));
    return digest.toString().substring(0, 16);
  }

  String sanitizeText(String input) {
    var text = input;
    text = text.replaceAll(
      RegExp(r'''content://[^\s,;)"']+'''),
      '<content-uri>',
    );
    text = text.replaceAll(RegExp(r'''https?://[^\s,;)"']+'''), '<url>');
    text = text.replaceAll(RegExp(r'''[A-Za-z]:\\[^\s,;)"']+'''), '<path>');
    text = text.replaceAll(
      RegExp(r'''/(?:storage|sdcard|data|proc|sys|dev)/[^\s,;)"']+'''),
      '<path>',
    );
    return text;
  }

  Future<void> _append(Map<String, Object?> record) async {
    if (!isInitialized) return;
    if (_currentBytes >= _maxFileBytes) {
      await _sink?.flush();
      await _sink?.close();
      _part += 1;
      _openSink();
      await _cleanupOldFiles();
    }

    final line = '${jsonEncode(record)}\n';
    _currentBytes += utf8.encode(line).length;
    _sink!.write(line);
    await _sink!.flush();
  }

  void _openSink() {
    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}-'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}';
    final file = File(
      p.join(
        _logDirectory!.path,
        'dart-$stamp-${_sessionId ?? 'unknown'}-$_part.jsonl',
      ),
    );
    _currentFile = file;
    _currentBytes = file.existsSync() ? file.lengthSync() : 0;
    _sink = file.openWrite(mode: FileMode.append);
  }

  Future<void> _cleanupOldFiles() async {
    final directory = _logDirectory;
    if (directory == null || !await directory.exists()) return;

    final files = await directory
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.jsonl'))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));

    var total = files.fold<int>(0, (sum, file) => sum + file.lengthSync());
    for (final file in files) {
      if (total <= _maxTotalBytes) break;
      if (_currentFile != null && file.path == _currentFile!.path) continue;
      try {
        final size = file.lengthSync();
        await file.delete();
        total -= size;
      } catch (_) {}
    }
  }

  Future<String> _loadOrCreateSalt(File file) async {
    try {
      if (await file.exists()) {
        final existing = (await file.readAsString()).trim();
        if (existing.isNotEmpty) return existing;
      }
      await file.parent.create(recursive: true);
      final salt = _randomHex(24);
      try {
        await file.create(exclusive: true);
        await file.writeAsString(salt, flush: true);
        return salt;
      } on FileSystemException {
        final existing = (await file.readAsString()).trim();
        return existing.isEmpty ? salt : existing;
      }
    } catch (_) {
      return _randomHex(24);
    }
  }

  Object? _sanitizeValue(Object? value) {
    if (value == null || value is num || value is bool) return value;
    if (value is String) return sanitizeText(value);
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          entry.key.toString(): _sanitizeValue(entry.value),
      };
    }
    if (value is Iterable) {
      return value.map(_sanitizeValue).toList(growable: false);
    }
    return sanitizeText(value.toString());
  }

  String _randomHex(int byteCount) {
    final random = Random.secure();
    return List<String>.generate(
      byteCount,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
