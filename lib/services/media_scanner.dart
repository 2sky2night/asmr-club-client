import 'package:flutter/services.dart';
import '../models/music.dart';
import 'database_service.dart';
import 'diagnostics/diagnostic_logger.dart';

/// 媒体扫描服务类
class MediaScanner {
  final DatabaseService _dbService = DatabaseService();
  static const platform = MethodChannel('com.example.asmr_club_client/path_resolver');

  /// 扫描 Bilibili 缓存目录 (主线程入口)
  Future<Map<String, int>> scanBilibiliCache(String directoryPath) async {
    final logger = DiagnosticLogger.instance;
    final scanWatch = Stopwatch()..start();
    final scanSession = 'scan-${DateTime.now().microsecondsSinceEpoch}';
    logger.info(
      'scan.start',
      data: <String, Object?>{
        'scanSession': scanSession,
        'rootHash': logger.pathHash(directoryPath),
      },
    );
    final List<Music> newMusics = [];
    
    try {
      // 【修复】直接在主线程调用原生方法，因为 MethodChannel 不能在 Isolate 中使用
      final nativeWatch = Stopwatch()..start();
      final List<dynamic>? nativeResults = await platform.invokeMethod('scanBilibiliCacheNative', {'path': directoryPath});
      nativeWatch.stop();
      logger.info(
        'scan.native.completed',
        data: <String, Object?>{
          'scanSession': scanSession,
          'itemCount': nativeResults?.length ?? 0,
          'durationMs': nativeWatch.elapsedMilliseconds,
        },
      );
      
      if (nativeResults != null) {
        for (var index = 0; index < nativeResults.length; index++) {
          try {
            final Map<dynamic, dynamic> data = nativeResults[index];
            newMusics.add(Music(
              title: data['title'] as String? ?? '未知标题',
              path: data['path'] as String,
              coverUrl: data['cover'] as String?,
              author: data['author'] as String? ?? '本地音乐',
            ));
          } catch (error, stackTrace) {
            logger.error(
              'scan.mapping.failed',
              error: error,
              stackTrace: stackTrace,
              data: <String, Object?>{
                'scanSession': scanSession,
                'itemIndex': index,
              },
            );
            rethrow;
          }
        }
      }
      logger.info(
        'scan.native.mapped',
        data: <String, Object?>{
          'scanSession': scanSession,
          'mappedCount': newMusics.length,
        },
      );
    } catch (error, stackTrace) {
      logger.error(
        'scan.failed',
        message: '原生扫描或结果转换失败',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{'scanSession': scanSession},
      );
      return {'success': 0, 'failed': 0};
    }
    
    // 在主线程中执行数据库去重和写入
    int successCount = 0;
    int failedCount = 0;
    int duplicateCount = 0;
    
    try {
      final List<Music> musicsToInsert = [];
      final dedupWatch = Stopwatch()..start();
      for (final music in newMusics) {
        final exists = await _dbService.isMusicExists(music.path);
        if (!exists) {
          musicsToInsert.add(music);
        } else {
          duplicateCount += 1;
        }
      }
      dedupWatch.stop();
      logger.info(
        'scan.dedup.completed',
        data: <String, Object?>{
          'scanSession': scanSession,
          'inputCount': newMusics.length,
          'duplicateCount': duplicateCount,
          'insertCandidateCount': musicsToInsert.length,
          'durationMs': dedupWatch.elapsedMilliseconds,
        },
      );
      
      if (musicsToInsert.isNotEmpty) {
        final insertWatch = Stopwatch()..start();
        await _dbService.insertMusics(musicsToInsert);
        insertWatch.stop();
        successCount = musicsToInsert.length;
        logger.info(
          'scan.import.completed',
          data: <String, Object?>{
            'scanSession': scanSession,
            'insertedCount': successCount,
            'durationMs': insertWatch.elapsedMilliseconds,
          },
        );
      }
    } catch (error, stackTrace) {
      failedCount = newMusics.length - successCount;
      logger.error(
        'scan.import.failed',
        message: '扫描结果去重或数据库写入失败',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'scanSession': scanSession,
          'inputCount': newMusics.length,
          'duplicateCount': duplicateCount,
          'successCount': successCount,
          'failedCount': failedCount,
        },
      );
    }

    scanWatch.stop();
    logger.info(
      'scan.completed',
      data: <String, Object?>{
        'scanSession': scanSession,
        'successCount': successCount,
        'duplicateCount': duplicateCount,
        'failedCount': failedCount,
        'durationMs': scanWatch.elapsedMilliseconds,
      },
    );
    return {'success': successCount, 'failed': failedCount};
  }

}
