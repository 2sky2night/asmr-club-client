import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/services.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import '../models/music.dart';
import '../services/database_service.dart';
import '../services/diagnostics/diagnostic_logger.dart';

/// 播放模式枚举
enum PlayMode {
  singleLoop, // 单曲循环
  listOrder,  // 列表顺序播放
  listLoop,   // 列表循环播放
}

Future<PlayerProvider> initAudioService() async {
  final logger = DiagnosticLogger.instance;
  logger.info('playback.audio_service.init.start');
  try {
    final player = await AudioService.init(
      builder: () => PlayerProvider(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.example.asmr_club_client.channel.audio',
        androidNotificationChannelName: 'ASMR Club Playback',
        androidNotificationOngoing: true,
      ),
    );
    logger.info('playback.audio_service.init.succeeded');
    return player;
  } catch (error, stackTrace) {
    logger.error(
      'playback.audio_service.init.failed',
      error: error,
      stackTrace: stackTrace,
    );
    rethrow;
  }
}

/// 播放器状态管理类
class PlayerProvider extends BaseAudioHandler with ChangeNotifier {
  final AudioPlayer _audioPlayer = AudioPlayer();
  final DatabaseService _dbService = DatabaseService();

  List<Music> _playlist = [];
  int _currentIndex = -1;
  PlayMode _playMode = PlayMode.listLoop;
  bool _isImmersive = false;
  final List<StreamSubscription<dynamic>> _diagnosticSubscriptions = [];
  
  // 搜索相关状态
  String _searchKeyword = '';
  List<Music> _filteredPlaylist = [];

  // Getters
  AudioPlayer get audioPlayer => _audioPlayer;
  List<Music> get playlist => _playlist;
  int get currentIndex => _currentIndex;
  Music? get currentMusic => _currentIndex >= 0 && _currentIndex < _playlist.length ? _playlist[_currentIndex] : null;
  PlayMode get playMode => _playMode;
  bool get isImmersive => _isImmersive;
  bool get isPlaying => _audioPlayer.playing;
  
  // 搜索相关 Getters
  String get searchKeyword => _searchKeyword;
  List<Music> get displayPlaylist => _searchKeyword.isEmpty ? _playlist : _filteredPlaylist;

  PlayerProvider() {
    _initPlayer();
    loadPlaylist();
  }

  /// 初始化播放器监听
  void _initPlayer() {
    final logger = DiagnosticLogger.instance;
    logger.info('playback.player.init');
    _initAudioSessionDiagnostics(logger);
    
    // 1. 立即发送一个初始的 PlaybackState，确保通知栏通道被建立
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: AudioProcessingState.idle,
      playing: false,
      updatePosition: Duration.zero,
    ));

    _audioPlayer.playerStateStream.listen((state) {
      final current = currentMusic;
      logger.info(
        'playback.state',
        data: <String, Object?>{
          'processingState': state.processingState.name,
          'playing': state.playing,
          'index': _currentIndex,
          'mediaHash': logger.pathHash(current?.path),
          'positionMs': _audioPlayer.position.inMilliseconds,
          'durationMs': _audioPlayer.duration?.inMilliseconds,
        },
      );
      if (state.processingState == ProcessingState.completed) {
        _handleSongCompleted();
      }
      _updateMediaItem();
      
      playbackState.add(PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (state.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[state.processingState]!,
        playing: state.playing,
        updatePosition: _audioPlayer.position,
        bufferedPosition: _audioPlayer.bufferedPosition,
        speed: _audioPlayer.speed,
        queueIndex: _currentIndex,
      ));
      notifyListeners();
    }, onError: (Object error, StackTrace stackTrace) {
      logger.error(
        'playback.state_stream.failed',
        error: error,
        stackTrace: stackTrace,
      );
    });

    _audioPlayer.positionStream.listen((position) {
      playbackState.add(playbackState.value.copyWith(
        updatePosition: position,
      ));
    });
  }

  void _initAudioSessionDiagnostics(DiagnosticLogger logger) {
    Future<void> listen() async {
      try {
        final session = await AudioSession.instance;
        _diagnosticSubscriptions.add(
          session.interruptionEventStream.listen((event) {
            logger.info(
              'playback.audio_focus.interruption',
              data: <String, Object?>{
                'begin': event.begin,
                'type': event.type.name,
              },
            );
          }),
        );
        _diagnosticSubscriptions.add(
          session.becomingNoisyEventStream.listen((_) {
            logger.info('playback.route.becoming_noisy');
          }),
        );
        _diagnosticSubscriptions.add(
          session.devicesChangedEventStream.listen((event) {
            logger.info(
              'playback.route.devices_changed',
              data: <String, Object?>{
                'added': event.devicesAdded
                    .map((device) => device.type.name)
                    .toList(growable: false),
                'removed': event.devicesRemoved
                    .map((device) => device.type.name)
                    .toList(growable: false),
              },
            );
          }),
        );
        logger.info('playback.audio_session.diagnostics_ready');
      } catch (error, stackTrace) {
        logger.warning(
          'playback.audio_session.diagnostics_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    listen();
  }

  /// 更新系统媒体通知栏信息
  void _updateMediaItem() {
    if (_currentIndex >= 0 && _currentIndex < _playlist.length) {
      final music = _playlist[_currentIndex];
      DiagnosticLogger.instance.debug(
        'playback.media_item.updated',
        data: <String, Object?>{
          'mediaHash': DiagnosticLogger.instance.pathHash(music.path),
        },
      );
      final item = MediaItem(
        id: music.id.toString(),
        title: music.title,
        artist: music.author,
        artUri: music.coverUrl != null ? Uri.parse(music.coverUrl!) : null,
      );
      mediaItem.add(item);
      // 强制触发一次 playbackState 更新，确保通知栏刷新
      if (playbackState.value.playing) {
        playbackState.add(playbackState.value.copyWith(
          updatePosition: _audioPlayer.position,
        ));
      }
    }
  }

  /// 加载播放列表
  Future<void> loadPlaylist() async {
    final logger = DiagnosticLogger.instance;
    final watch = Stopwatch()..start();
    try {
      _playlist = await _dbService.getAllMusics();
      watch.stop();
      logger.info(
        'playback.playlist.loaded',
        data: <String, Object?>{
          'count': _playlist.length,
          'durationMs': watch.elapsedMilliseconds,
        },
      );
      notifyListeners();
    } catch (error, stackTrace) {
      logger.error(
        'playback.playlist.load_failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{'durationMs': watch.elapsedMilliseconds},
      );
      rethrow;
    }
  }

  /// 播放指定索引的音乐
  Future<void> playAt(int index) async {
    if (index < 0 || index >= _playlist.length) return;

    _currentIndex = index;
    final music = _playlist[index];
    final logger = DiagnosticLogger.instance;
    final mediaHash = logger.pathHash(music.path);
    logger.info(
      'playback.play_at.request',
      data: <String, Object?>{
        'index': index,
        'playlistLength': _playlist.length,
        'mediaHash': mediaHash,
        'playMode': _playMode.name,
      },
    );
    
    try {
      // 【核心修复】通过原生层获取可播放的 Uri
      String? uriString;
      try {
        logger.info(
          'playback.uri_resolve.start',
          data: <String, Object?>{'mediaHash': mediaHash},
        );
        uriString = await const MethodChannel('com.example.asmr_club_client/path_resolver')
            .invokeMethod<String>('getPlayableUri', {'path': music.path});
        logger.info(
          'playback.uri_resolve.completed',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'returned': uriString != null && uriString.isNotEmpty,
            'scheme': uriString == null || uriString.isEmpty
                ? null
                : Uri.tryParse(uriString)?.scheme,
          },
        );
      } catch (error, stackTrace) {
        logger.error(
          'playback.uri_resolve.failed',
          error: error,
          stackTrace: stackTrace,
          data: <String, Object?>{'mediaHash': mediaHash},
        );
      }

      if (uriString != null && uriString.isNotEmpty) {
        // 如果是 content:// URI，使用 AudioSource.uri
        final uri = Uri.parse(uriString);
        logger.info(
          'playback.source.set.start',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'sourceType': 'uri',
            'scheme': uri.scheme,
          },
        );
        final duration =
            await _audioPlayer.setAudioSource(AudioSource.uri(uri));
        logger.info(
          'playback.source.ready',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'sourceType': 'uri',
            'durationMs': duration?.inMilliseconds,
          },
        );
      } else {
        // 否则使用本地文件路径
        logger.info(
          'playback.source.set.start',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'sourceType': 'file',
          },
        );
        final duration = await _audioPlayer.setFilePath(music.path);
        logger.info(
          'playback.source.ready',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'sourceType': 'file',
            'durationMs': duration?.inMilliseconds,
          },
        );
      }
      
      logger.info(
        'playback.play.request',
        data: <String, Object?>{'mediaHash': mediaHash},
      );
      await _audioPlayer.play();
      logger.info(
        'playback.play.started',
        data: <String, Object?>{'mediaHash': mediaHash},
      );
    } catch (error, stackTrace) {
      logger.error(
        'playback.play_at.failed',
        message: '播放流程失败',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'mediaHash': mediaHash,
          'index': index,
          'playMode': _playMode.name,
        },
      );
    }
    notifyListeners();
  }

  /// 播放/暂停切换
  Future<void> togglePlayPause() async {
    DiagnosticLogger.instance.info(
      'playback.toggle_play_pause',
      data: <String, Object?>{
        'playing': _audioPlayer.playing,
        'index': _currentIndex,
      },
    );
    if (_audioPlayer.playing) {
      await _audioPlayer.pause();
    } else {
      if (_currentIndex == -1 && _playlist.isNotEmpty) {
        await playAt(0);
      } else {
        await _audioPlayer.play();
      }
    }
    notifyListeners();
  }

  /// 上一首
  Future<void> playPrevious() async {
    if (_playlist.isEmpty) return;
    
    int newIndex;
    if (_playMode == PlayMode.listOrder && _currentIndex == 0) {
      return; // 列表顺序播放且是第一首时不操作
    } else {
      newIndex = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    }
    await playAt(newIndex);
  }

  /// 下一首
  Future<void> playNext() async {
    if (_playlist.isEmpty) return;

    int newIndex;
    if (_playMode == PlayMode.listOrder && _currentIndex == _playlist.length - 1) {
      return; // 列表顺序播放且是最后一首时不操作
    } else {
      newIndex = (_currentIndex + 1) % _playlist.length;
    }
    await playAt(newIndex);
  }

  /// 切换播放模式
  void togglePlayMode() {
    switch (_playMode) {
      case PlayMode.singleLoop:
        _playMode = PlayMode.listOrder;
        _audioPlayer.setLoopMode(LoopMode.off);
        break;
      case PlayMode.listOrder:
        _playMode = PlayMode.listLoop;
        _audioPlayer.setLoopMode(LoopMode.all);
        break;
      case PlayMode.listLoop:
        _playMode = PlayMode.singleLoop;
        _audioPlayer.setLoopMode(LoopMode.one);
        break;
    }
    DiagnosticLogger.instance.info(
      'playback.mode.changed',
      data: <String, Object?>{'playMode': _playMode.name},
    );
    notifyListeners();
  }

  /// 处理歌曲播放完成
  void _handleSongCompleted() {
    DiagnosticLogger.instance.info(
      'playback.completed',
      data: <String, Object?>{
        'index': _currentIndex,
        'playMode': _playMode.name,
      },
    );
    if (_playMode == PlayMode.singleLoop) {
      _audioPlayer.seek(Duration.zero);
      _audioPlayer.play();
    } else if (_playMode == PlayMode.listLoop || _currentIndex < _playlist.length - 1) {
      playNext();
    }
  }

  /// 切换沉浸式模式
  void toggleImmersive(bool value) {
    DiagnosticLogger.instance.info(
      'playback.immersive.changed',
      data: <String, Object?>{'value': value},
    );
    _isImmersive = value;
    notifyListeners();
  }

  /// 搜索播放列表
  void searchPlaylist(String keyword) {
    _searchKeyword = keyword.trim();
    if (_searchKeyword.isEmpty) {
      _filteredPlaylist = [];
    } else {
      final lowerKeyword = _searchKeyword.toLowerCase();
      _filteredPlaylist = _playlist.where((music) {
        return music.title.toLowerCase().contains(lowerKeyword) ||
               music.author.toLowerCase().contains(lowerKeyword);
      }).toList();
    }
    DiagnosticLogger.instance.info(
      'playback.search.applied',
      data: <String, Object?>{
        'queryLength': _searchKeyword.length,
        'resultCount': _searchKeyword.isEmpty ? _playlist.length : _filteredPlaylist.length,
      },
    );
    notifyListeners();
  }

  /// 清空搜索
  void clearSearch() {
    _searchKeyword = '';
    _filteredPlaylist = [];
    notifyListeners();
  }

  @override
  Future<void> play() async {
    DiagnosticLogger.instance.info(
      'playback.control.play',
      data: <String, Object?>{'index': _currentIndex},
    );
    await _audioPlayer.play();
    playbackState.add(playbackState.value.copyWith(
      playing: true,
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.pause,
        MediaControl.skipToNext,
      ],
    ));
  }

  @override
  Future<void> pause() async {
    DiagnosticLogger.instance.info(
      'playback.control.pause',
      data: <String, Object?>{'index': _currentIndex},
    );
    await _audioPlayer.pause();
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.skipToNext,
      ],
    ));
  }

  @override
  Future<void> skipToNext() async {
    await playNext();
  }

  @override
  Future<void> skipToPrevious() async {
    await playPrevious();
  }

  @override
  void dispose() {
    DiagnosticLogger.instance.info('playback.player.dispose');
    for (final subscription in _diagnosticSubscriptions) {
      subscription.cancel();
    }
    _diagnosticSubscriptions.clear();
    _audioPlayer.dispose();
    super.dispose();
  }
}
