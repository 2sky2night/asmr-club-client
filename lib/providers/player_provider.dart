import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/services.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import '../models/music.dart';
import '../models/playlist.dart';
import '../models/playback_snapshot.dart';
import '../services/database_service.dart';
import '../services/diagnostics/diagnostic_logger.dart';
import '../services/playback_state_store.dart';

export '../models/playback_snapshot.dart' show PlayMode;

Future<PlayerProvider> initAudioService() async {
  final logger = DiagnosticLogger.instance;
  logger.info('playback.audio_service.init.start');
  try {
    final player = await AudioService.init(
      builder: () => PlayerProvider(),
      config: const AudioServiceConfig(
        androidNotificationChannelId:
            'com.example.asmr_club_client.channel.audio',
        androidNotificationChannelName: 'ASMR Club Playback',
        androidNotificationOngoing: true,
      ),
    );
    await player.initialization;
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
  final PlaybackStateStore _playbackStateStore;

  List<Music> _playlist = [];
  List<Music> _browsedMusics = [];
  int _browsedPlaylistId = DatabaseService.scanPlaylistId;
  int _playingPlaylistId = DatabaseService.scanPlaylistId;
  String _browsedPlaylistName = DatabaseService.scanPlaylistName;
  bool _detachedCurrent = false;
  bool _deletedPlayingPlaylist = false;
  int get browsedPlaylistId => _browsedPlaylistId;
  int get playingPlaylistId => _playingPlaylistId;
  String get browsedPlaylistName => _browsedPlaylistName;
  List<Music> get browsedMusics => _browsedMusics;
  bool get isScanPlaylist =>
      _browsedPlaylistId == DatabaseService.scanPlaylistId;

  int _currentIndex = -1;
  PlayMode _playMode = PlayMode.listLoop;
  bool _isImmersive = false;
  bool _isRestoringPlayback = true;
  bool _hasPlaybackInteraction = false;
  Timer? _playbackSaveTimer;
  late final Future<void> initialization;
  final List<StreamSubscription<dynamic>> _diagnosticSubscriptions = [];

  // 搜索相关状态
  String _searchKeyword = '';
  List<Music> _filteredPlaylist = [];

  // Getters
  AudioPlayer get audioPlayer => _audioPlayer;
  List<Music> get playlist => _playlist;
  int get currentIndex => _currentIndex;
  Music? get currentMusic =>
      _currentIndex >= 0 && _currentIndex < _playlist.length
      ? _playlist[_currentIndex]
      : null;
  PlayMode get playMode => _playMode;
  bool get isImmersive => _isImmersive;
  bool get isPlaying => _audioPlayer.playing;

  // 搜索相关 Getters
  String get searchKeyword => _searchKeyword;
  List<Music> get displayPlaylist =>
      _searchKeyword.isEmpty ? _browsedMusics : _filteredPlaylist;

  PlayerProvider({PlaybackStateStore? playbackStateStore})
    : _playbackStateStore = playbackStateStore ?? PlaybackStateStore() {
    _initPlayer();
    initialization = _initializePlaybackState();
  }

  /// 初始化播放器监听
  void _initPlayer() {
    final logger = DiagnosticLogger.instance;
    logger.info('playback.player.init');
    _initAudioSessionDiagnostics(logger);

    // 1. 立即发送一个初始的 PlaybackState，确保通知栏通道被建立
    playbackState.add(
      PlaybackState(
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
      ),
    );

    _audioPlayer.playerStateStream.listen(
      (state) {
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
        if (state.processingState == ProcessingState.completed &&
            !_isRestoringPlayback) {
          _handleSongCompleted();
        }
        _updateMediaItem();

        playbackState.add(
          PlaybackState(
            controls: [
              MediaControl.skipToPrevious,
              if (state.playing) MediaControl.pause else MediaControl.play,
              MediaControl.skipToNext,
            ],
            systemActions: const {MediaAction.seek},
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
          ),
        );
        notifyListeners();
      },
      onError: (Object error, StackTrace stackTrace) {
        logger.error(
          'playback.state_stream.failed',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );

    _audioPlayer.positionStream.listen((position) {
      playbackState.add(playbackState.value.copyWith(updatePosition: position));
    });

    _playbackSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_isRestoringPlayback && _audioPlayer.playing) {
        unawaited(savePlaybackState());
      }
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
        playbackState.add(
          playbackState.value.copyWith(updatePosition: _audioPlayer.position),
        );
      }
    }
  }

  Future<void> _initializePlaybackState() async {
    final logger = DiagnosticLogger.instance;
    var snapshot = const PlaybackSnapshot();

    try {
      snapshot = await _playbackStateStore.load();
    } catch (error, stackTrace) {
      logger.warning(
        'playback.state.load_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }

    if (!_hasPlaybackInteraction) {
      _applyPlayMode(snapshot.playMode);
    }

    try {
      final playlists = await _dbService.getPlaylists();
      final wantedId = snapshot.playlistId ?? DatabaseService.scanPlaylistId;
      _playingPlaylistId = playlists.any((p) => p.id == wantedId)
          ? wantedId
          : DatabaseService.scanPlaylistId;
      await loadPlaylist();
      final trackPath = snapshot.trackPath;
      if (_hasPlaybackInteraction || trackPath == null) {
        return;
      }

      final index = _playlist.indexWhere((music) => music.path == trackPath);
      if (index < 0) {
        return;
      }

      final loaded = await _loadTrackAt(
        index: index,
        initialPosition: snapshot.position,
        autoplay: false,
      );
      if (loaded) {
        logger.info(
          'playback.state.restored',
          data: <String, Object?>{
            'index': index,
            'positionMs': _audioPlayer.position.inMilliseconds,
            'playMode': _playMode.name,
            'mediaHash': logger.pathHash(trackPath),
          },
        );
      } else {
        _currentIndex = -1;
        notifyListeners();
      }
    } catch (error, stackTrace) {
      logger.error(
        'playback.state.restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _isRestoringPlayback = false;
    }
  }

  void _applyPlayMode(PlayMode mode) {
    _playMode = mode;
    late LoopMode loopMode;
    switch (mode) {
      case PlayMode.singleLoop:
        loopMode = LoopMode.one;
        break;
      case PlayMode.listOrder:
        loopMode = LoopMode.off;
        break;
      case PlayMode.listLoop:
        loopMode = LoopMode.all;
        break;
    }
    unawaited(_setLoopMode(loopMode));
  }

  Future<void> _setLoopMode(LoopMode loopMode) async {
    try {
      await _audioPlayer.setLoopMode(loopMode);
    } catch (error, stackTrace) {
      DiagnosticLogger.instance.warning(
        'playback.loop_mode.failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> savePlaybackState() async {
    if (_isRestoringPlayback && !_hasPlaybackInteraction) {
      return;
    }

    final music = currentMusic;
    final snapshot = PlaybackSnapshot(
      playlistId: _playingPlaylistId,
      trackPath: music?.path,
      position: music == null ? Duration.zero : _audioPlayer.position,
      playMode: _playMode,
    );

    try {
      await _playbackStateStore.save(snapshot);
    } catch (error, stackTrace) {
      DiagnosticLogger.instance.warning(
        'playback.state.save_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// 刷新歌单内容，保留正在播放的歌曲。
  Future<void> loadPlaylist() async {
    final playing = currentMusic;
    _browsedMusics = await _dbService.getPlaylistMusics(_browsedPlaylistId);
    final updated = _deletedPlayingPlaylist
        ? <Music>[]
        : await _dbService.getPlaylistMusics(_playingPlaylistId);
    if (playing != null) {
      final index = updated.indexWhere((m) => m.id == playing.id);
      if (index < 0) {
        final insertAt = _currentIndex.clamp(0, updated.length);
        updated.insert(insertAt, playing);
        _currentIndex = insertAt;
        _detachedCurrent = true;
        await _audioPlayer.setLoopMode(LoopMode.off);
      } else {
        _currentIndex = index;
        _detachedCurrent = false;
      }
    }
    _playlist = updated;
    searchPlaylist(_searchKeyword);
  }

  Future<void> browsePlaylist(Playlist playlist) async {
    _browsedPlaylistId = playlist.id;
    _browsedPlaylistName = playlist.name;
    _searchKeyword = '';
    _browsedMusics = await _dbService.getPlaylistMusics(playlist.id);
    _filteredPlaylist = [];
    notifyListeners();
  }

  Future<void> playBrowsedMusic(Music music) async {
    _hasPlaybackInteraction = true;
    _playingPlaylistId = _browsedPlaylistId;
    _deletedPlayingPlaylist = false;
    _playlist = List.of(_browsedMusics);
    _detachedCurrent = false;
    _applyPlayMode(_playMode);
    final index = _playlist.indexWhere((item) => item.id == music.id);
    if (index >= 0) await playAt(index);
  }

  Future<void> removeBrowsedMusic(Music music) async {
    await _dbService.removeMusicFromPlaylist(_browsedPlaylistId, music.id!);
    await loadPlaylist();
  }

  Future<void> deleteUserPlaylist(Playlist playlist) async {
    await _dbService.deletePlaylist(playlist.id);
    if (_browsedPlaylistId == playlist.id) {
      await browsePlaylist(
        const Playlist(
          id: DatabaseService.scanPlaylistId,
          name: DatabaseService.scanPlaylistName,
        ),
      );
    }
    if (_playingPlaylistId == playlist.id) {
      final playing = currentMusic;
      _playlist = playing == null ? [] : [playing];
      _currentIndex = playing == null ? -1 : 0;
      _detachedCurrent = playing != null;
      _deletedPlayingPlaylist = true;
      if (_detachedCurrent) await _audioPlayer.setLoopMode(LoopMode.off);
      _playingPlaylistId = DatabaseService.scanPlaylistId;
      // 删除播放歌单后仅保留当前歌曲，结束时停止。
      notifyListeners();
      await savePlaybackState();
    } else {
      await loadPlaylist();
    }
  }

  /// 播放指定索引的音乐
  Future<void> playAt(int index) async {
    if (index < 0 || index >= _playlist.length) return;

    _hasPlaybackInteraction = true;
    _detachedCurrent = false;
    _applyPlayMode(_playMode);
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

    final loaded = await _loadTrackAt(
      index: index,
      initialPosition: Duration.zero,
      autoplay: true,
    );
    if (loaded) {
      await savePlaybackState();
    }
  }

  Future<bool> _loadTrackAt({
    required int index,
    required Duration initialPosition,
    required bool autoplay,
  }) async {
    if (index < 0 || index >= _playlist.length) return false;

    _currentIndex = index;
    final music = _playlist[index];
    final logger = DiagnosticLogger.instance;
    final mediaHash = logger.pathHash(music.path);
    var loaded = false;

    try {
      // 【核心修复】通过原生层获取可播放的 Uri
      String? uriString;
      try {
        logger.info(
          'playback.uri_resolve.start',
          data: <String, Object?>{'mediaHash': mediaHash},
        );
        uriString = await const MethodChannel(
          'com.example.asmr_club_client/path_resolver',
        ).invokeMethod<String>('getPlayableUri', {'path': music.path});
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

      Duration? duration;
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
        duration = await _audioPlayer.setAudioSource(AudioSource.uri(uri));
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
          data: <String, Object?>{'mediaHash': mediaHash, 'sourceType': 'file'},
        );
        duration = await _audioPlayer.setFilePath(music.path);
        logger.info(
          'playback.source.ready',
          data: <String, Object?>{
            'mediaHash': mediaHash,
            'sourceType': 'file',
            'durationMs': duration?.inMilliseconds,
          },
        );
      }
      final targetPosition = _clampPlaybackPosition(initialPosition, duration);
      if (targetPosition > Duration.zero) {
        await _audioPlayer.seek(targetPosition);
      }

      if (autoplay) {
        logger.info(
          'playback.play.request',
          data: <String, Object?>{'mediaHash': mediaHash},
        );
        await _audioPlayer.play();
        logger.info(
          'playback.play.started',
          data: <String, Object?>{'mediaHash': mediaHash},
        );
      }
      loaded = true;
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
    return loaded;
  }

  Duration _clampPlaybackPosition(Duration position, Duration? duration) {
    if (position <= Duration.zero) return Duration.zero;
    if (duration != null && duration > Duration.zero && position >= duration) {
      final adjusted = duration - const Duration(seconds: 1);
      return adjusted.isNegative ? Duration.zero : adjusted;
    }
    return position;
  }

  /// 播放/暂停切换
  Future<void> togglePlayPause() async {
    _hasPlaybackInteraction = true;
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
    await savePlaybackState();
    notifyListeners();
  }

  /// 上一首
  Future<void> playPrevious() async {
    if (_detachedCurrent) {
      _playlist.removeAt(_currentIndex);
      _currentIndex = (_currentIndex - 1).clamp(-1, _playlist.length - 1);
      _detachedCurrent = false;
      if (_playlist.isEmpty) {
        await _audioPlayer.stop();
        notifyListeners();
        return;
      }
      await playAt(_currentIndex < 0 ? 0 : _currentIndex);
      return;
    }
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
    if (_detachedCurrent) {
      final index = _currentIndex;
      _playlist.removeAt(index);
      _currentIndex = -1;
      _detachedCurrent = false;
      if (_playlist.isEmpty) {
        await _audioPlayer.stop();
        notifyListeners();
        return;
      }
      if (_playMode == PlayMode.listOrder && index >= _playlist.length) {
        await _audioPlayer.stop();
        notifyListeners();
        return;
      }
      await playAt(index % _playlist.length);
      return;
    }
    if (_playlist.isEmpty) return;

    int newIndex;
    if (_playMode == PlayMode.listOrder &&
        _currentIndex == _playlist.length - 1) {
      return; // 列表顺序播放且是最后一首时不操作
    } else {
      newIndex = (_currentIndex + 1) % _playlist.length;
    }
    await playAt(newIndex);
  }

  /// 切换播放模式
  void togglePlayMode() {
    _hasPlaybackInteraction = true;
    late PlayMode nextMode;
    switch (_playMode) {
      case PlayMode.singleLoop:
        nextMode = PlayMode.listOrder;
        break;
      case PlayMode.listOrder:
        nextMode = PlayMode.listLoop;
        break;
      case PlayMode.listLoop:
        nextMode = PlayMode.singleLoop;
        break;
    }
    _applyPlayMode(nextMode);
    if (_detachedCurrent) unawaited(_audioPlayer.setLoopMode(LoopMode.off));
    DiagnosticLogger.instance.info(
      'playback.mode.changed',
      data: <String, Object?>{'playMode': _playMode.name},
    );
    unawaited(savePlaybackState());
    notifyListeners();
  }

  Future<void> seekTo(Duration position, {bool persist = true}) async {
    if (currentMusic == null) return;

    _hasPlaybackInteraction = true;
    final targetPosition = _clampPlaybackPosition(
      position,
      _audioPlayer.duration,
    );
    await _audioPlayer.seek(targetPosition);
    if (persist) {
      await savePlaybackState();
    }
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
    if (_detachedCurrent) {
      unawaited(playNext());
    } else if (_playMode == PlayMode.singleLoop) {
      _audioPlayer.seek(Duration.zero);
      _audioPlayer.play();
    } else if (_playMode == PlayMode.listLoop ||
        _currentIndex < _playlist.length - 1) {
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
      _filteredPlaylist = _browsedMusics.where((music) {
        return music.title.toLowerCase().contains(lowerKeyword) ||
            music.author.toLowerCase().contains(lowerKeyword);
      }).toList();
    }
    DiagnosticLogger.instance.info(
      'playback.search.applied',
      data: <String, Object?>{
        'queryLength': _searchKeyword.length,
        'resultCount': _searchKeyword.isEmpty
            ? _browsedMusics.length
            : _filteredPlaylist.length,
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
    _hasPlaybackInteraction = true;
    DiagnosticLogger.instance.info(
      'playback.control.play',
      data: <String, Object?>{'index': _currentIndex},
    );
    await _audioPlayer.play();
    playbackState.add(
      playbackState.value.copyWith(
        playing: true,
        controls: [
          MediaControl.skipToPrevious,
          MediaControl.pause,
          MediaControl.skipToNext,
        ],
      ),
    );
    await savePlaybackState();
  }

  @override
  Future<void> pause() async {
    _hasPlaybackInteraction = true;
    DiagnosticLogger.instance.info(
      'playback.control.pause',
      data: <String, Object?>{'index': _currentIndex},
    );
    await _audioPlayer.pause();
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        controls: [
          MediaControl.skipToPrevious,
          MediaControl.play,
          MediaControl.skipToNext,
        ],
      ),
    );
    await savePlaybackState();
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
    _playbackSaveTimer?.cancel();
    unawaited(savePlaybackState());
    for (final subscription in _diagnosticSubscriptions) {
      subscription.cancel();
    }
    _diagnosticSubscriptions.clear();
    _audioPlayer.dispose();
    super.dispose();
  }
}
