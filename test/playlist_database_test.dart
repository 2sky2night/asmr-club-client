import 'package:asmr_club_client/models/music.dart';
import 'package:asmr_club_client/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late DatabaseService service;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(
      'CREATE TABLE music (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, path TEXT NOT NULL UNIQUE, cover_url TEXT, author TEXT NOT NULL)',
    );
    await db.insert('music', {
      'id': 7,
      'title': '旧歌曲',
      'path': '/old.mp3',
      'author': '作者',
    });
    await DatabaseService.createPlaylistsSchema(db);
    service = DatabaseService.forTesting(db);
  });
  tearDown(() async => db.close());

  test('迁移保留原歌曲并加入扫描歌单', () async {
    final tracks = await service.getPlaylistMusics(
      DatabaseService.scanPlaylistId,
    );
    expect(tracks.single.id, 7);
    expect(tracks.single.path, '/old.mp3');
    expect(
      (await service.getPlaylists()).single.name,
      DatabaseService.scanPlaylistName,
    );
  });

  test('歌单去重和删除仅影响关联', () async {
    final first = await service.createPlaylist('  收藏  ');
    final second = await service.createPlaylist('其他');
    expect(first.name, '收藏');
    await expectLater(
      service.createPlaylist('收藏'),
      throwsA(isA<DatabaseException>()),
    );
    expect(await service.addMusicToPlaylist(first.id, 7), isTrue);
    expect(await service.addMusicToPlaylist(first.id, 7), isFalse);
    await service.addMusicToPlaylist(second.id, 7);
    await service.removeMusicFromPlaylist(first.id, 7);
    expect(await service.getPlaylistMusics(first.id), isEmpty);
    expect((await service.getPlaylistMusics(second.id)).single.id, 7);
    await service.deletePlaylist(second.id);
    expect((await service.getPlaylistMusics(1)).single.id, 7);
    await expectLater(service.deletePlaylist(1), throwsArgumentError);
    await expectLater(
      service.removeMusicFromPlaylist(1, 7),
      throwsArgumentError,
    );
  });

  test('批量扫描写入时加入扫描歌单且路径去重', () async {
    final music = Music(title: '新歌曲', path: '/new.mp3', author: '作者');
    await service.insertMusics([music, music]);
    final tracks = await service.getPlaylistMusics(1);
    expect(tracks.length, 2);
    expect(tracks.map((track) => track.path).toSet(), {'/old.mp3', '/new.mp3'});
  });
  test('清空歌曲同时清理所有歌单关联', () async {
    final playlist = await service.createPlaylist('收藏');
    await service.addMusicToPlaylist(playlist.id, 7);
    await service.clearAllMusics();
    expect(await service.getPlaylistMusics(1), isEmpty);
    expect(await service.getPlaylistMusics(playlist.id), isEmpty);
    expect(await db.query('playlist_music'), isEmpty);
    expect((await service.getPlaylists()).length, 2);
  });

}
