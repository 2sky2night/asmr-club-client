import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import 'diagnostic_logger.dart';

class DiagnosticReport {
  const DiagnosticReport({
    required this.id,
    required this.archive,
    required this.manifest,
    required this.logFileCount,
  });

  final String id;
  final File archive;
  final Map<String, Object?> manifest;
  final int logFileCount;

  int get sizeBytes => archive.existsSync() ? archive.lengthSync() : 0;
}

class DiagnosticUploadResult {
  const DiagnosticUploadResult({
    required this.success,
    required this.queued,
    required this.message,
    this.reportId,
  });

  final bool success;
  final bool queued;
  final String message;
  final String? reportId;
}

/// 负责生成诊断包、导出和用户主动触发的上传队列。
class DiagnosticService {
  DiagnosticService._();

  static final DiagnosticService instance = DiagnosticService._();
  static const String uploadUrl = String.fromEnvironment(
    'DIAGNOSTIC_UPLOAD_URL',
    defaultValue: '',
  );
  static const String uploadToken = String.fromEnvironment(
    'DIAGNOSTIC_UPLOAD_TOKEN',
    defaultValue: '',
  );
  static const int _maxUploadBytes = 30 * 1024 * 1024;
  static const String _reportAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  DiagnosticLogger get _logger => DiagnosticLogger.instance;

  bool get isUploadSupported => kDebugMode;

  bool get isUploadConfigured =>
      isUploadSupported && uploadUrl.trim().isNotEmpty;

  Future<DiagnosticReport> createReport({
    String? description,
    String? occurredAt,
  }) async {
    await _logger.initialize();
    final root = _logger.rootDirectory;
    if (root == null) {
      throw StateError('诊断日志尚未初始化');
    }

    final reportId = _generateReportId();
    final reportDirectory = Directory(p.join(root.path, 'reports', reportId));
    await reportDirectory.create(recursive: true);

    final packageInfo = await PackageInfo.fromPlatform();
    final now = DateTime.now();
    final copiedFiles = <_BundleLogFile>[];
    final logDirectories = <String, Directory>{
      'dart': Directory(p.join(root.path, 'dart')),
      'native': Directory(p.join(root.path, 'native')),
    };

    for (final entry in logDirectories.entries) {
      if (!await entry.value.exists()) continue;
      final files = await entry.value
          .list()
          .where((entity) => entity is File && entity.path.endsWith('.jsonl'))
          .cast<File>()
          .toList();
      files.sort(
        (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
      );
      for (final file in files) {
        copiedFiles.add(
          _BundleLogFile(
            archivePath: 'logs/${entry.key}/${p.basename(file.path)}',
            file: file,
          ),
        );
      }
    }

    final normalizedDescription = description?.trim();
    final normalizedOccurredAt = occurredAt?.trim();
    final manifest = <String, Object?>{
      'schemaVersion': 1,
      'reportId': reportId,
      'createdAt': now.toUtc().toIso8601String(),
      'sessionId': _logger.sessionId,
      if (normalizedDescription != null && normalizedDescription.isNotEmpty)
        'userDescription': _logger.sanitizeText(normalizedDescription),
      if (normalizedOccurredAt != null && normalizedOccurredAt.isNotEmpty)
        'userReportedTime': _logger.sanitizeText(normalizedOccurredAt),
      'app': <String, Object?>{
        'packageName': packageInfo.packageName,
        'version': packageInfo.version,
        'buildNumber': packageInfo.buildNumber,
      },
      'device': <String, Object?>{
        ..._logger.deviceInfo,
        'platform': Platform.operatingSystem,
        'platformVersion': _logger.sanitizeText(
          Platform.operatingSystemVersion,
        ),
        'locale': Platform.localeName,
        'timezoneOffsetMinutes': now.timeZoneOffset.inMinutes,
      },
      'logFiles': copiedFiles.map((file) => file.archivePath).toList(),
    };

    final summary = _buildSummary(
      reportId: reportId,
      now: now,
      packageInfo: packageInfo,
      description: normalizedDescription,
      occurredAt: normalizedOccurredAt,
      copiedFiles: copiedFiles,
    );

    final archive = Archive();
    void addText(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addText(
      'manifest.json',
      const JsonEncoder.withIndent('  ').convert(manifest),
    );
    addText('summary.txt', summary);
    for (final bundleFile in copiedFiles) {
      final bytes = await bundleFile.file.readAsBytes();
      archive.addFile(ArchiveFile(bundleFile.archivePath, bytes.length, bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw StateError('无法生成诊断包');
    }

    final archiveFile = File(
      p.join(reportDirectory.path, 'diagnostic-$reportId.zip'),
    );
    await archiveFile.writeAsBytes(encoded, flush: true);
    final manifestFile = File(p.join(reportDirectory.path, 'manifest.json'));
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest),
      flush: true,
    );
    final summaryFile = File(p.join(reportDirectory.path, 'summary.txt'));
    await summaryFile.writeAsString(summary, flush: true);

    final report = DiagnosticReport(
      id: reportId,
      archive: archiveFile,
      manifest: manifest,
      logFileCount: copiedFiles.length,
    );
    _logger.info(
      'diagnostics.report.created',
      data: <String, Object?>{
        'reportId': reportId,
        'sizeBytes': report.sizeBytes,
        'logFileCount': copiedFiles.length,
      },
    );
    return report;
  }

  Future<void> shareReport(DiagnosticReport report) async {
    await Share.shareXFiles(
      <XFile>[XFile(report.archive.path, mimeType: 'application/zip')],
      subject: 'ASMR Club 诊断日志 ${report.id}',
      text: 'ASMR Club 诊断日志 ${report.id}，请发送给开发者排查问题。',
    );
    _logger.info(
      'diagnostics.report.shared',
      data: <String, Object>{'reportId': report.id},
    );
  }

  Future<DiagnosticUploadResult> uploadReport(DiagnosticReport report) async {
    if (!isUploadSupported) {
      return const DiagnosticUploadResult(
        success: false,
        queued: false,
        message: '当前构建已禁用日志上传',
      );
    }

    if (!isUploadConfigured) {
      return const DiagnosticUploadResult(
        success: false,
        queued: false,
        message: '未配置上传地址，当前只能导出诊断包',
      );
    }

    await _enqueue(report);
    try {
      await _uploadArchive(
        reportId: report.id,
        archive: report.archive,
        manifest: report.manifest,
      );
      await _removePending(report.id);
      _logger.info(
        'diagnostics.upload.succeeded',
        data: <String, Object>{'reportId': report.id},
      );
      return DiagnosticUploadResult(
        success: true,
        queued: false,
        reportId: report.id,
        message: '上传成功，诊断码：${report.id}',
      );
    } catch (error, stackTrace) {
      _logger.warning(
        'diagnostics.upload.queued',
        message: '上传失败，已加入待上传队列',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{'reportId': report.id},
      );
      return DiagnosticUploadResult(
        success: false,
        queued: true,
        reportId: report.id,
        message: '当前无法上传，已保存在本机，应用下次启动或回到前台时会自动重试',
      );
    }
  }

  Future<int> pendingUploadCount() async {
    final outbox = await _outboxDirectory();
    if (!await outbox.exists()) return 0;
    return outbox
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.zip'))
        .length;
  }

  Future<void> retryPendingUploads() async {
    if (!isUploadConfigured) return;
    final outbox = await _outboxDirectory();
    if (!await outbox.exists()) return;

    final pending = await outbox
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.zip'))
        .cast<File>()
        .toList();
    for (final archive in pending) {
      final reportId = p.basenameWithoutExtension(archive.path);
      final manifestFile = File(p.join(outbox.path, '$reportId.json'));
      if (!await manifestFile.exists()) continue;

      try {
        final manifest = jsonDecode(await manifestFile.readAsString());
        await _uploadArchive(
          reportId: reportId,
          archive: archive,
          manifest: Map<String, Object?>.from(manifest as Map),
        );
        await _removePending(reportId);
        _logger.info(
          'diagnostics.upload.retry.succeeded',
          data: <String, Object>{'reportId': reportId},
        );
      } catch (error, stackTrace) {
        _logger.warning(
          'diagnostics.upload.retry.failed',
          error: error,
          stackTrace: stackTrace,
          data: <String, Object?>{'reportId': reportId},
        );
      }
    }
  }

  Future<void> discardPendingUploads() async {
    final outbox = await _outboxDirectory();
    if (await outbox.exists()) {
      await outbox.delete(recursive: true);
    }
    _logger.info('diagnostics.upload.queue.cleared');
  }

  Future<void> _enqueue(DiagnosticReport report) async {
    final outbox = await _outboxDirectory();
    await outbox.create(recursive: true);
    final target = File(p.join(outbox.path, '${report.id}.zip'));
    await report.archive.copy(target.path);
    final manifest = File(p.join(outbox.path, '${report.id}.json'));
    await manifest.writeAsString(jsonEncode(report.manifest), flush: true);
  }

  Future<void> _removePending(String reportId) async {
    final outbox = await _outboxDirectory();
    for (final extension in <String>['zip', 'json']) {
      final file = File(p.join(outbox.path, '$reportId.$extension'));
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<Directory> _outboxDirectory() async {
    final root = _logger.rootDirectory;
    if (root == null) {
      throw StateError('诊断日志尚未初始化');
    }
    return Directory(p.join(root.path, 'outbox'));
  }

  Future<void> _uploadArchive({
    required String reportId,
    required File archive,
    required Map<String, Object?> manifest,
  }) async {
    final bytes = await archive.readAsBytes();
    if (bytes.length > _maxUploadBytes) {
      throw StateError('诊断包超过上传大小限制');
    }

    final uri = _resolveUploadUri();
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw StateError('上传地址必须使用 http 或 https');
    }

    final boundary =
        '----asmr-club-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final body = BytesBuilder(copy: false);
    void addField(String name, String value) {
      body.add(utf8.encode('--$boundary\r\n'));
      body.add(
        utf8.encode('Content-Disposition: form-data; name="$name"\r\n\r\n'),
      );
      body.add(utf8.encode(value));
      body.add(utf8.encode('\r\n'));
    }

    addField('reportId', reportId);
    addField('metadata', jsonEncode(manifest));
    body.add(utf8.encode('--$boundary\r\n'));
    body.add(
      utf8.encode(
        'Content-Disposition: form-data; name="archive"; '
        'filename="diagnostic-$reportId.zip"\r\n',
      ),
    );
    body.add(utf8.encode('Content-Type: application/zip\r\n\r\n'));
    body.add(bytes);
    body.add(utf8.encode('\r\n--$boundary--\r\n'));

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 15);
    try {
      final request = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 20));
      request.headers.contentType = ContentType(
        'multipart',
        'form-data',
        parameters: <String, String>{'boundary': boundary},
      );
      request.headers.set('Accept', 'application/json');
      if (uploadToken.trim().isNotEmpty) {
        request.headers.set('X-Upload-Token', uploadToken.trim());
      }
      request.add(body.takeBytes());

      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final responseBody = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          '上传接口返回 ${response.statusCode}: ${_logger.sanitizeText(responseBody)}',
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  String _generateReportId() {
    final random = Random.secure();
    return List<String>.generate(
      12,
      (_) => _reportAlphabet[random.nextInt(_reportAlphabet.length)],
    ).join();
  }

  Uri _resolveUploadUri() {
    final uri = Uri.parse(uploadUrl.trim());
    if (uri.path.isEmpty || uri.path == '/') {
      return uri.replace(path: '/api/v1/reports');
    }
    return uri;
  }

  String _buildSummary({
    required String reportId,
    required DateTime now,
    required PackageInfo packageInfo,
    required String? description,
    required String? occurredAt,
    required List<_BundleLogFile> copiedFiles,
  }) {
    final buffer = StringBuffer()
      ..writeln('ASMR Club 诊断日志')
      ..writeln('诊断码: $reportId')
      ..writeln('生成时间: ${now.toLocal().toIso8601String()}')
      ..writeln('应用版本: ${packageInfo.version}+${packageInfo.buildNumber}')
      ..writeln(
        '设备: ${_logger.deviceInfo['manufacturer'] ?? ''} '
        '${_logger.deviceInfo['model'] ?? ''}',
      )
      ..writeln(
        'Android: ${_logger.deviceInfo['release'] ?? ''} '
        '(SDK ${_logger.deviceInfo['sdkInt'] ?? ''})',
      )
      ..writeln('会话 ID: ${_logger.sessionId}');
    if (description != null && description.isNotEmpty) {
      buffer.writeln('问题描述: ${_logger.sanitizeText(description)}');
    }
    if (occurredAt != null && occurredAt.isNotEmpty) {
      buffer.writeln('问题发生时间: ${_logger.sanitizeText(occurredAt)}');
    }
    buffer.writeln('日志文件: ${copiedFiles.length} 个');
    for (final file in copiedFiles) {
      buffer.writeln(
        '  - ${file.archivePath} (${file.file.lengthSync()} bytes)',
      );
    }
    buffer
      ..writeln()
      ..writeln('说明: 原始路径、音频标题、作者、搜索词和 URL 已在写入前脱敏。');
    return buffer.toString();
  }
}

class _BundleLogFile {
  const _BundleLogFile({required this.archivePath, required this.file});

  final String archivePath;
  final File file;
}
