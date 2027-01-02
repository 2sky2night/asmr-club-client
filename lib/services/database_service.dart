import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../models/music.dart';
import '../models/playlist.dart';
import 'diagnostics/diagnostic_logger.dart';

/// 数据库服务类，负责管理 SQLite 数据库的初始化和操作
class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();
  DatabaseService.forTesting(Database database) : _database = database;

  Database? _database;

  /// 获取数据库实例
  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  /// 初始化数据库
  Future<Database> _initDatabase() async {
    final logger = DiagnosticLogger.instance;
    final watch = Stopwatch()..start();
    try {
      final dbPath = await getDatabasesPath();
      final path = join(dbPath, 'asmr_club.db');

      final database = await openDatabase(
        path,
        version: 3,
        onCreate: (db, version) async {
          logger.info(
            'database.create',
            data: <String, Object?>{'version': version},
          );
          // 创建音乐表
          await db.execute('''
            CREATE TABLE music (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              path TEXT NOT NULL UNIQUE,
              cover_url TEXT,
              author TEXT NOT NULL
            )
            ''');
          // 创建搜索历史表
          await db.execute('''
            CREATE TABLE search_history (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              keyword TEXT NOT NULL UNIQUE,
              created_at INTEGER NOT NULL
            )
            ''');
          await createPlaylistsSchema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          logger.info(
            'database.upgrade',
            data: <String, Object?>{
              'oldVersion': oldVersion,
              'newVersion': newVersion,
            },
          );
          if (oldVersion < 3) {
            await createPlaylistsSchema(db);
          }
          if (oldVersion < 2) {
            // 升级到版本 2，添加搜索历史表
            await db.execute('''
              CREATE TABLE IF NOT EXISTS search_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                keyword TEXT NOT NULL UNIQUE,
                created_at INTEGER NOT NULL
              )
              ''');
          }
        },
      );
      watch.stop();
      logger.info(
        'database.opened',
        data: <String, Object?>{'durationMs': watch.elapsedMilliseconds},
      );
      return database;
    } catch (error, stackTrace) {
      logger.error(
        'database.open.failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{'durationMs': watch.elapsedMilliseconds},
      );
      rethrow;
    }
  }

  static const int scanPlaylistId = 1;
  static const String scanPlaylistName = '文件扫描歌单';

  static Future<void> createPlaylistsSchema(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE playlists (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)',
    );
    await db.execute(
      'CREATE TABLE playlist_music (playlist_id INTEGER NOT NULL, music_id INTEGER NOT NULL, PRIMARY KEY (playlist_id, music_id), FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE, FOREIGN KEY (music_id) REFERENCES music(id) ON DELETE CASCADE)',
    );
    await db.insert('playlists', {
      'id': scanPlaylistId,
      'name': scanPlaylistName,
    });
    await db.execute(
      'INSERT INTO playlist_music (playlist_id, music_id) SELECT 1, id FROM music',
    );
  }

  Future<List<Playlist>> getPlaylists() async {
    final db = await database;
    final rows = await db.query('playlists', orderBy: 'id ASC');
    return rows
        .map(
          (row) => Playlist(id: row['id'] as int, name: row['name'] as String),
        )
        .toList();
  }

  Future<Playlist> createPlaylist(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError('歌单名称不能为空');
    final db = await database;
    final id = await db.insert('playlists', {'name': trimmed});
    return Playlist(id: id, name: trimmed);
  }

  Future<void> deletePlaylist(int id) async {
    if (id == scanPlaylistId) throw ArgumentError('不能删除文件扫描歌单');
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'playlist_music',
        where: 'playlist_id = ?',
        whereArgs: [id],
      );
      await txn.delete('playlists', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<List<Music>> getPlaylistMusics(int id) async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT music.* FROM music JOIN playlist_music ON music.id = playlist_music.music_id WHERE playlist_music.playlist_id = ? ORDER BY playlist_music.rowid',
      [id],
    );
    return rows.map(Music.fromMap).toList();
  }

  Future<bool> addMusicToPlaylist(int playlistId, int musicId) async {
    final db = await database;
    final existing = await db.query(
      'playlist_music',
      columns: ['music_id'],
      where: 'playlist_id = ? AND music_id = ?',
      whereArgs: [playlistId, musicId],
    );
    if (existing.isNotEmpty) return false;
    await db.insert('playlist_music', {
      'playlist_id': playlistId,
      'music_id': musicId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return true;
  }

  Future<void> removeMusicFromPlaylist(int playlistId, int musicId) async {
    if (playlistId == scanPlaylistId) throw ArgumentError('不能从文件扫描歌单移除歌曲');
    final db = await database;
    await db.delete(
      'playlist_music',
      where: 'playlist_id = ? AND music_id = ?',
      whereArgs: [playlistId, musicId],
    );
  }

  /// 插入音乐（如果路径已存在则忽略）
  Future<int> insertMusic(Music music) async {
    final db = await database;
    return await db.insert(
      'music',
      music.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 批量插入音乐（使用事务优化性能）
  Future<void> insertMusics(List<Music> musics) async {
    final logger = DiagnosticLogger.instance;
    final watch = Stopwatch()..start();
    final db = await database;
    // 使用 batch 进行批量操作，比逐条插入快得多
    final batch = db.batch();
    for (var music in musics) {
      batch.insert(
        'music',
        music.toMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    batch.rawInsert(
      'INSERT OR IGNORE INTO playlist_music (playlist_id, music_id) SELECT 1, id FROM music',
    );
    // noResult: true 可以减少返回数据的开销
    try {
      await batch.commit(noResult: true);
      watch.stop();
      logger.info(
        'database.insert_batch.completed',
        data: <String, Object?>{
          'count': musics.length,
          'durationMs': watch.elapsedMilliseconds,
        },
      );
    } catch (error, stackTrace) {
      logger.error(
        'database.insert_batch.failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'count': musics.length,
          'durationMs': watch.elapsedMilliseconds,
        },
      );
      rethrow;
    }
  }

  /// 获取所有音乐
  Future<List<Music>> getAllMusics() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('music');
    return List.generate(maps.length, (i) {
      return Music.fromMap(maps[i]);
    });
  }

  /// 根据路径检查音乐是否已存在
  Future<bool> isMusicExists(String path) async {
    final db = await database;
    final List<Map<String, dynamic>> result = await db.query(
      'music',
      where: 'path = ?',
      whereArgs: [path],
    );
    return result.isNotEmpty;
  }

  /// 清空所有音乐数据
  Future<void> clearAllMusics() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('playlist_music');
      await txn.delete('music');
    });
  }

  /// 根据 ID 删除单条音乐记录
  Future<void> deleteMusic(int id) async {
    final db = await database;
    await db.delete('music', where: 'id = ?', whereArgs: [id]);
  }

  /// 插入搜索历史（去重+更新时问戳）
  Future<void> insertSearchHistory(String keyword) async {
    if (keyword.trim().isEmpty) return;
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('search_history', {
      'keyword': keyword.trim(),
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 获取最近 30 条搜索历史
  Future<List<String>> getSearchHistories() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'search_history',
      orderBy: 'created_at DESC',
      limit: 30,
    );
    return List.generate(maps.length, (i) => maps[i]['keyword'] as String);
  }

  /// 清空搜索历史
  Future<void> clearSearchHistories() async {
    final db = await database;
    await db.delete('search_history');
  }
}
