import 'package:flutter/material.dart';

import '../services/diagnostics/diagnostic_logger.dart';
import '../services/diagnostics/diagnostic_service.dart';

/// 用户主动导出或上传诊断日志的页面。
class DiagnosticPage extends StatefulWidget {
  const DiagnosticPage({super.key});

  @override
  State<DiagnosticPage> createState() => _DiagnosticPageState();
}

class _DiagnosticPageState extends State<DiagnosticPage> {
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _occurredAtController = TextEditingController();
  bool _busy = false;
  int _pendingCount = 0;
  String? _lastReportId;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _refreshPending();
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    _occurredAtController.dispose();
    super.dispose();
  }

  Future<void> _refreshPending() async {
    final count = await DiagnosticService.instance.pendingUploadCount();
    if (!mounted) return;
    setState(() {
      _pendingCount = count;
    });
  }

  Future<void> _exportReport() async {
    await _runWithReport(
      confirmLabel: '分享诊断包',
      action: (report) async {
        await DiagnosticService.instance.shareReport(report);
        if (!mounted) return;
        setState(() {
          _lastReportId = report.id;
          _statusMessage = '诊断包已生成并打开分享面板';
        });
      },
    );
  }

  Future<void> _uploadReport() async {
    if (!DiagnosticService.instance.isUploadConfigured) {
      setState(() {
        _statusMessage = '未配置上传地址，请先使用导出功能，或配置 DIAGNOSTIC_UPLOAD_URL';
      });
      return;
    }

    await _runWithReport(
      confirmLabel: '确认上传',
      action: (report) async {
        final result = await DiagnosticService.instance.uploadReport(report);
        if (!mounted) return;
        setState(() {
          _lastReportId = report.id;
          _statusMessage = result.message;
        });
        await _refreshPending();
        if (!mounted) return;
        if (result.success || result.queued) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(result.success ? '上传成功' : '已加入待上传队列'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('请把下面的诊断码提供给开发者：'),
                  const SizedBox(height: 8),
                  SelectableText(
                    report.id,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(result.message),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('知道了'),
                ),
              ],
            ),
          );
        }
      },
    );
  }

  Future<void> _runWithReport({
    required String confirmLabel,
    required Future<void> Function(DiagnosticReport report) action,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = '正在整理诊断日志...';
    });
    try {
      final report = await DiagnosticService.instance.createReport(
        description: _descriptionController.text,
        occurredAt: _occurredAtController.text,
      );
      if (!mounted) return;
      final confirmed = await _showPreview(report, confirmLabel);
      if (!mounted) return;
      if (confirmed == true) {
        await action(report);
      } else if (mounted) {
        setState(() {
          _statusMessage = '已取消，本次诊断包不会上传';
        });
      }
    } catch (error, stackTrace) {
      DiagnosticLogger.instance.error(
        'diagnostics.page.action.failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _statusMessage = '生成诊断包失败，请稍后重试';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<bool?> _showPreview(DiagnosticReport report, String confirmLabel) {
    final sizeText = _formatBytes(report.sizeBytes);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认诊断内容'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('诊断码：${report.id}'),
              const SizedBox(height: 8),
              Text('日志文件：${report.logFileCount} 个，诊断包约 $sizeText'),
              const SizedBox(height: 12),
              const Text(
                '诊断包只包含应用运行日志、应用版本和设备信息。原始路径、音频标题、作者、搜索词和 URL 已在写入前脱敏。',
              ),
              const SizedBox(height: 12),
              const Text(
                '导出只会在本机生成文件；上传需要你点击确认后才会发送。',
                style: TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _retryPending() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = '正在重试待上传任务...';
    });
    await DiagnosticService.instance.retryPendingUploads();
    await _refreshPending();
    if (mounted) {
      setState(() {
        _busy = false;
        _statusMessage = _pendingCount == 0
            ? '待上传任务已处理'
            : '仍有 $_pendingCount 个诊断包等待网络恢复';
      });
    }
  }

  Future<void> _clearPending() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空待上传任务'),
        content: const Text('确定删除本机所有尚未上传的诊断包吗？已上传成功的记录不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await DiagnosticService.instance.discardPendingUploads();
    await _refreshPending();
    if (mounted) {
      setState(() {
        _statusMessage = '待上传任务已清空';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final uploadSupported = DiagnosticService.instance.isUploadSupported;
    final uploadConfigured = DiagnosticService.instance.isUploadConfigured;
    return Scaffold(
      appBar: AppBar(title: const Text('诊断日志')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本应用不会自动收集或上传日志',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '只有你主动导出或确认上传时，诊断日志才会离开本机。日志保存在应用私有目录中，默认保留最近 7 天，按大小自动滚动。',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _descriptionController,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: '问题描述（可选）',
              hintText: '例如：扫描后播放列表没有显示，或播放时提示失败',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _occurredAtController,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: '问题发生的大致时间（可选）',
              hintText: '例如：今天 14:30，或刚才播放第二首时',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _exportReport,
            icon: const Icon(Icons.ios_share),
            label: const Text('导出诊断日志'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy || !uploadConfigured ? null : _uploadReport,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('上传诊断日志'),
          ),
          if (!uploadSupported)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '日志上传仅在 debug 调试构建中启用，当前版本已禁用。',
                style: TextStyle(color: Colors.grey),
              ),
            )
          else if (!uploadConfigured)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '当前构建未配置上传地址，可以使用导出功能，或通过 DIAGNOSTIC_UPLOAD_URL 构建参数启用上传。',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          const SizedBox(height: 16),
          if (uploadSupported && _pendingCount > 0)
            Card(
              child: ListTile(
                leading: const Icon(Icons.schedule_send_outlined),
                title: Text('待上传诊断包：$_pendingCount 个'),
                subtitle: const Text('已同意上传但尚未发送，应用下次启动或回到前台时会重试'),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    TextButton(
                      onPressed: _busy ? null : _retryPending,
                      child: const Text('重试'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _clearPending,
                      child: const Text('清空'),
                    ),
                  ],
                ),
              ),
            ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _statusMessage!,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          if (_lastReportId != null) ...[
            const SizedBox(height: 16),
            const Text('最近一次诊断码'),
            const SizedBox(height: 4),
            SelectableText(
              _lastReportId!,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
