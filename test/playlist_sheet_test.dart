import 'package:asmr_club_client/models/playlist.dart';
import 'package:asmr_club_client/services/database_service.dart';
import 'package:asmr_club_client/widgets/playlist_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePlaylistDatabase extends Fake implements DatabaseService {
  final items = <Playlist>[
    const Playlist(id: 1, name: DatabaseService.scanPlaylistName),
  ];

  @override
  Future<List<Playlist>> getPlaylists() async => List.of(items);

  @override
  Future<Playlist> createPlaylist(String name) async {
    final playlist = Playlist(id: 2, name: name);
    items.add(playlist);
    return playlist;
  }
}

void main() {
  testWidgets('创建歌单后关闭弹窗并刷新列表', (tester) async {
    final db = FakePlaylistDatabase();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlaylistSheet(database: db))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建歌单'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '测试歌单');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('测试歌单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
