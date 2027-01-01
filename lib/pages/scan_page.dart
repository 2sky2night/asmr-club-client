import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../services/media_scanner.dart';
import '../models/music.dart';
import '../services/diagnostics/diagnostic_logger.dart';
import 'directory_picker_page.dart';

enum ScanStatus { idle, scanning, completed }

/// 媒体扫描页面
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  String? _selectedDirectory;
  String _scanType = 'bilibili';
  ScanStatus _status = ScanStatus.idle;
  final MediaScanner _scanner = MediaScanner();
  static const platform = MethodChannel(
    'com.example.asmr_club_client/path_resolver',
  );
  static const scanEventChannel = EventChannel(
    'com.example.asmr_club_client/scan_progress',
  );

  List<Music> _foundMusics = [];
  int _successCount = 0;
  int _failedCount = 0;

  Future<void> _selectDirectory() async {
    final logger = DiagnosticLogger.instance;
    logger.info('scan.page.permission.check');

    try {
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        logger.warning('scan.page.directory_picker.unsupported_platform');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('当前平台暂不支持目录扫描')));
        }
        return;
      }

      final Map<String, dynamic>? storageInfo = await platform
          .invokeMapMethod<String, dynamic>('getStorageAccessInfo');
      final bool requiresAllFilesAccess =
          storageInfo?['requiresAllFilesAccess'] == true;
      logger.info(
        'scan.page.directory_picker.mode',
        data: <String, Object?>{
          'requiresAllFilesAccess': requiresAllFilesAccess,
          'hasAllFilesAccess': storageInfo?['hasAllFilesAccess'] == true,
        },
      );

      if (requiresAllFilesAccess) {
        var status = await Permission.manageExternalStorage.status;
        if (!status.isGranted) {
          logger.info('scan.page.all_files_access.request');
          status = await Permission.manageExternalStorage.request();
        }
        if (!status.isGranted) {
          logger.warning(
            'scan.page.all_files_access.denied',
            data: <String, Object?>{'permissionStatus': status.toString()},
          );
          if (mounted) {
            await _showAllFilesAccessDialog();
          }
          return;
        }
        logger.info('scan.page.all_files_access.granted');
        if (!mounted) return;

        final roots = _parseStorageRoots(storageInfo?['roots']);
        if (roots.isEmpty) {
          logger.warning('scan.page.directory_picker.no_roots');
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('没有可访问的存储目录')));
          return;
        }
        logger.info('scan.page.directory_picker.browser.open');
        final String? path = await Navigator.of(context).push<String>(
          MaterialPageRoute<String>(
            builder: (_) => DirectoryPickerPage(roots: roots),
          ),
        );
        await _applySelectedDirectory(path, logger, clearSavedDirectory: true);
        return;
      }

      var status = await Permission.storage.status;
      if (!status.isGranted) {
        status = await Permission.storage.request();
        if (!status.isGranted) {
          logger.warning(
            'scan.page.permission.denied',
            data: <String, Object?>{'permissionStatus': status.toString()},
          );
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('需要存储权限才能扫描文件')));
          }
          return;
        }
      }

      logger.info('scan.page.directory_picker.start');
      final String? path = await platform.invokeMethod('selectDirectory');
      await _applySelectedDirectory(path, logger);
    } on PlatformException catch (error, stackTrace) {
      logger.error(
        'scan.page.directory_picker.failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择目录失败: ${error.message ?? error.code}')),
        );
      }
    }
  }

  Future<void> _applySelectedDirectory(
    String? path,
    DiagnosticLogger logger, {
    bool clearSavedDirectory = false,
  }) async {
    if (path != null && path.isNotEmpty) {
      logger.info(
        'scan.page.directory_picker.selected',
        data: <String, Object?>{'rootHash': logger.pathHash(path)},
      );
      if (clearSavedDirectory) {
        try {
          await platform.invokeMethod('clearSavedDirectory');
        } on PlatformException catch (error) {
          logger.warning(
            'scan.page.directory_picker.clear_saf_failed',
            error: error,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _selectedDirectory = path;
      });
    } else {
      logger.info('scan.page.directory_picker.cancelled');
    }
  }

  List<DirectoryRoot> _parseStorageRoots(Object? rawRoots) {
    final roots = <DirectoryRoot>[];
    if (rawRoots is List) {
      for (final item in rawRoots) {
        if (item is Map) {
          final path = item['path'];
          final label = item['label'];
          if (path is String && path.isNotEmpty) {
            roots.add(
              DirectoryRoot(
                path: path,
                label: label is String && label.isNotEmpty ? label : '存储目录',
              ),
            );
          }
        }
      }
    }
    return roots;
  }

  Future<void> _showAllFilesAccessDialog() async {
    final goToSettings = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('需要所有文件访问权限'),
        content: const Text(
          'Android 11 及以上系统限制了系统文件选择器访问 Android/data 等目录。请开启“所有文件访问权限”后返回应用重新选择目录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
    if (goToSettings != true || !mounted) return;
    final status = await Permission.manageExternalStorage.request();
    if (status.isGranted && mounted) {
      await _selectDirectory();
    }
  }

  Future<void> _startScan() async {
    if (_selectedDirectory == null) {
      DiagnosticLogger.instance.warning('scan.page.start_without_directory');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先选择扫描目录')));
      return;
    }

    setState(() {
      _status = ScanStatus.scanning;
      _foundMusics.clear();
      _successCount = 0;
      _failedCount = 0;
    });
    final logger = DiagnosticLogger.instance;
    logger.info(
      'scan.page.start',
      data: <String, Object?>{'rootHash': logger.pathHash(_selectedDirectory)},
    );

    // 监听实时进度
    final subscription = scanEventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is Map<dynamic, dynamic>) {
          final music = Music(
            title: event['title'] as String? ?? '未知标题',
            path: event['path'] as String,
            coverUrl: event['cover'] as String?,
            author: event['author'] as String? ?? '本地音乐',
          );
          setState(() {
            _foundMusics.add(music);
          });
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        logger.error(
          'scan.page.progress_stream.failed',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );

    try {
      // 触发原生扫描
      final result = await _scanner.scanBilibiliCache(_selectedDirectory!);

      await subscription.cancel();
      logger.info(
        'scan.page.completed',
        data: <String, Object?>{
          'successCount': result['success'] ?? 0,
          'failedCount': result['failed'] ?? 0,
          'progressEventCount': _foundMusics.length,
        },
      );

      if (mounted) {
        setState(() {
          _successCount = result['success'] ?? 0;
          _failedCount = result['failed'] ?? 0;
          _status = ScanStatus.completed;
        });
      }
    } catch (error, stackTrace) {
      logger.error('scan.page.failed', error: error, stackTrace: stackTrace);
      await subscription.cancel();
      if (mounted) {
        setState(() {
          _status = ScanStatus.idle;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('扫描出错: $error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _status != ScanStatus.scanning,
      child: Scaffold(
        appBar: AppBar(title: const Text('媒体扫描')),
        body: Padding(padding: const EdgeInsets.all(16.0), child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    switch (_status) {
      case ScanStatus.idle:
        return _buildIdleView();
      case ScanStatus.scanning:
        return _buildScanningView();
      case ScanStatus.completed:
        return _buildCompletedView();
    }
  }

  Widget _buildIdleView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('扫描目录:', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 8),
        InkWell(
          onTap: _selectDirectory,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _selectedDirectory ?? '点击选择目录',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.folder),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        const Text('音乐类型:', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: _scanType,
          items: const [
            DropdownMenuItem(value: 'bilibili', child: Text('Bilibili 缓存视频')),
            DropdownMenuItem(value: 'normal', child: Text('普通音乐 (暂不支持)')),
          ],
          onChanged: (val) {
            if (val == 'normal') {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('普通音乐类型暂未支持')));
              return;
            }
            setState(() {
              _scanType = val!;
            });
          },
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        const Spacer(),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: _startScan,
            child: const Text('开始扫描'),
          ),
        ),
      ],
    );
  }

  Widget _buildScanningView() {
    return Column(
      children: [
        const SpinKitFadingCircle(color: Colors.blue, size: 30.0),
        const SizedBox(height: 16),
        Text(
          '已发现 ${_foundMusics.length} 个音频文件',
          style: const TextStyle(fontSize: 16),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: ListView.builder(
            reverse: true,
            itemCount: _foundMusics.length,
            itemBuilder: (context, index) {
              // 倒序展示：最新发现的在最上面
              final music = _foundMusics[_foundMusics.length - 1 - index];
              return ListTile(
                leading: const Icon(Icons.music_note, size: 20),
                title: Text(
                  music.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  music.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                dense: true,
                visualDensity: VisualDensity.compact,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCompletedView() {
    return Column(
      children: [
        Card(
          color: Colors.green.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                const Icon(Icons.check_circle, color: Colors.green, size: 48),
                const SizedBox(height: 8),
                Text(
                  '成功导入: $_successCount 条',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (_failedCount > 0)
                  Text(
                    '跳过/失败: $_failedCount 条',
                    style: const TextStyle(color: Colors.grey),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: ListView.builder(
            itemCount: _foundMusics.length,
            itemBuilder: (context, index) {
              final music = _foundMusics[index];
              return ListTile(
                leading: const Icon(Icons.music_note),
                title: Text(
                  music.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  music.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                dense: true,
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('完成并返回'),
          ),
        ),
      ],
    );
  }
}
