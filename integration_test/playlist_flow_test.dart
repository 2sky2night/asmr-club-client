import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:asmr_club_client/main.dart' as app;
import 'package:asmr_club_client/pages/home_page.dart';
import 'package:asmr_club_client/providers/player_provider.dart';
import 'package:asmr_club_client/services/database_service.dart';
import 'package:asmr_club_client/services/media_scanner.dart';
import 'package:asmr_club_client/services/playback_state_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (condition()) return;
  }
  fail('等待应用状态超时');
}

Future<void> tapAndWait(WidgetTester tester, Finder target) async {
  await waitFor(tester, () => target.evaluate().isNotEmpty);
  await tester.ensureVisible(target.first);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target.first);
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> openPlaylists(WidgetTester tester) async {
  await tapAndWait(tester, find.byTooltip('打开菜单'));
  await tapAndWait(tester, find.text('歌单列表'));
  await waitFor(tester, () => find.text('我的歌单').evaluate().isNotEmpty);
}

Uint8List silentWav() {
  const sampleRate = 8000;
  const dataSize = sampleRate * 2 * 120;
  final bytes = Uint8List(44 + dataSize);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  header.setUint32(4, 36 + dataSize, Endian.little);
  bytes.setRange(8, 16, ascii.encode('WAVEfmt '));
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, ascii.encode('data'));
  header.setUint32(40, dataSize, Endian.little);
  return bytes;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('扫描、歌单管理、收藏和播放队列', (tester) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
    final testErrorHandler = FlutterError.onError;
    await app.main();
    FlutterError.onError = testErrorHandler;
    await tester.pumpAndSettle();
    final player = tester.element(find.byType(HomePage)).read<PlayerProvider>();
    final temporary = await getTemporaryDirectory();
    final directory = await Directory(
      '${temporary.path}/e2e_fixtures',
    ).create();
    addTearDown(() async {
      await player.audioPlayer.stop();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    for (var index = 1; index <= 2; index++) {
      final trackDirectory = await Directory(
        '${directory.path}/$index',
      ).create();
      await File('${trackDirectory.path}/entry.json').writeAsString(
        jsonEncode({'title': 'E2E Track $index', 'owner_name': 'E2E Test'}),
      );
      await File('${trackDirectory.path}/audio.mp3').writeAsBytes(silentWav());
    }
    final scan = await MediaScanner().scanBilibiliCache(directory.path);
    expect(scan['success'], 2);
    final repeat = await MediaScanner().scanBilibiliCache(directory.path);
    expect(repeat['success'], 0);
    await player.loadPlaylist();
    await waitFor(tester, () => find.text('E2E Track 1').evaluate().isNotEmpty);
    expect(find.text('E2E Track 2'), findsOneWidget);

    await tapAndWait(tester, find.text('E2E Track 1'));
    await waitFor(
      tester,
      () => player.isPlaying && player.audioPlayer.duration != null,
    );
    expect(player.currentMusic?.title, 'E2E Track 1');
    await tester.enterText(find.byType(TextField).first, 'E2E Track 1');
    await tapAndWait(tester, find.text('搜索'));
    expect(find.text('E2E Track 2'), findsNothing);

    await openPlaylists(tester);
    await tapAndWait(tester, find.byTooltip('新建歌单'));
    await tester.enterText(find.byType(TextField).last, 'E2E Playlist');
    await tapAndWait(tester, find.text('创建'));
    await waitFor(
      tester,
      () => find.text('E2E Playlist').evaluate().isNotEmpty,
    );
    await tapAndWait(tester, find.byTooltip('新建歌单'));
    await tester.enterText(find.byType(TextField).last, ' E2E Playlist ');
    await tapAndWait(tester, find.text('创建'));
    expect(find.text('歌单名称已存在'), findsOneWidget);
    await tapAndWait(tester, find.text('取消'));
    await tapAndWait(tester, find.text('E2E Playlist'));
    expect(find.text('播放列表为空'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      isEmpty,
    );
    expect(player.currentMusic?.title, 'E2E Track 1');
    expect(player.isPlaying, isTrue);

    await openPlaylists(tester);
    await tapAndWait(tester, find.text('文件扫描歌单').last);
    await tester.longPress(find.text('E2E Track 1').first);
    await tester.pump(const Duration(milliseconds: 600));
    await tapAndWait(tester, find.byTooltip('收藏到歌单'));
    await tapAndWait(tester, find.text('E2E Playlist'));
    await tapAndWait(tester, find.byTooltip('收藏到歌单'));
    await tapAndWait(tester, find.text('E2E Playlist'));
    final playlist = (await DatabaseService().getPlaylists()).singleWhere(
      (item) => item.name == 'E2E Playlist',
    );
    expect(
      await DatabaseService().getPlaylistMusics(playlist.id),
      hasLength(1),
    );

    await tapAndWait(tester, find.byIcon(Icons.keyboard_arrow_down));
    await openPlaylists(tester);
    await tapAndWait(tester, find.text('E2E Playlist'));
    expect(find.text('E2E Track 1'), findsWidgets);
    expect(find.text('E2E Track 2'), findsNothing);
    expect(player.playingPlaylistId, DatabaseService.scanPlaylistId);
    expect(player.currentMusic?.title, 'E2E Track 1');
    expect(player.isPlaying, isTrue);
    await tapAndWait(tester, find.text('E2E Track 1'));
    expect(player.playingPlaylistId, playlist.id);
    await player.savePlaybackState();
    expect((await PlaybackStateStore().load()).playlistId, playlist.id);
    await tapAndWait(tester, find.byTooltip('歌曲选项'));
    await tapAndWait(tester, find.text('从播放列表中移除'));
    await tapAndWait(tester, find.text('确定'));
    await waitFor(tester, () => find.text('播放列表为空').evaluate().isNotEmpty);
    expect(player.currentMusic?.title, 'E2E Track 1');
    expect(player.isPlaying, isTrue);

    await openPlaylists(tester);
    await tapAndWait(tester, find.text('文件扫描歌单').last);
    expect(find.text('E2E Track 1'), findsWidgets);
    expect(find.text('E2E Track 2'), findsOneWidget);
    await tester.longPress(find.text('E2E Track 1').first);
    await tester.pump(const Duration(milliseconds: 600));
    await tapAndWait(tester, find.byTooltip('收藏到歌单'));
    await tapAndWait(tester, find.text('E2E Playlist'));
    await tapAndWait(tester, find.byIcon(Icons.keyboard_arrow_down));
    await openPlaylists(tester);
    await tapAndWait(tester, find.text('E2E Playlist'));
    await tapAndWait(tester, find.text('E2E Track 1'));
    expect(player.playingPlaylistId, playlist.id);
    await openPlaylists(tester);
    await tapAndWait(tester, find.byTooltip('删除歌单'));
    await tapAndWait(tester, find.text('删除'));
    expect(player.currentMusic?.title, 'E2E Track 1');
    expect(player.isPlaying, isTrue);
    expect(player.browsedPlaylistId, DatabaseService.scanPlaylistId);
    expect(
      (await DatabaseService().getPlaylists()).map((p) => p.name),
      isNot(contains('E2E Playlist')),
    );
  });
}
