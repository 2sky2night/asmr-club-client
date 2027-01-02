import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:provider/provider.dart';
import '../models/music.dart';
import '../models/playlist.dart';
import '../providers/player_provider.dart';
import '../services/database_service.dart';

Future<void> showPlaylistSheet(BuildContext context, {Music? music}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => PlaylistSheet(music: music),
  );
}

class PlaylistSheet extends StatefulWidget {
  const PlaylistSheet({super.key, this.music, this.database});
  final Music? music;
  final DatabaseService? database;
  @override
  State<PlaylistSheet> createState() => _PlaylistSheetState();
}

class _PlaylistSheetState extends State<PlaylistSheet> {
  late final db = widget.database ?? DatabaseService();
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
  late Future<List<Playlist>> playlists = db.getPlaylists();
  void refresh() {
    setState(() {
      playlists = db.getPlaylists();
    });
  }

  Future<void> create() async {
    controller.clear();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('新建歌单'),
          content: Semantics(
            identifier: 'playlist-name-input',
            child: TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(labelText: '歌单名称', errorText: error),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () async {
                final name = controller.text.trim();
                final existing = await db.getPlaylists();
                if (name.isEmpty || existing.any((p) => p.name == name)) {
                  setDialogState(
                    () => error = name.isEmpty ? '请输入歌单名称' : '歌单名称已存在',
                  );
                  return;
                }
                try {
                  await db.createPlaylist(name);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (mounted) refresh();
                } catch (_) {
                  if (dialogContext.mounted) {
                    setDialogState(() => error = '创建失败，请重试');
                  }
                }
              },
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> delete(Playlist playlist) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除歌单'),
        content: Text('确定删除“${playlist.name}”吗？歌曲文件不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<PlayerProvider>().deleteUserPlaylist(playlist);
    if (mounted) refresh();
  }

  Future<void> select(Playlist playlist) async {
    final player = context.read<PlayerProvider>();
    final music = widget.music;
    if (music == null) {
      await player.browsePlaylist(playlist);
    } else {
      final added = await db.addMusicToPlaylist(playlist.id, music.id!);
      await player.loadPlaylist();
      await Fluttertoast.showToast(msg: added ? '已添加到歌单' : '歌曲已在歌单中');
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: Column(
        children: [
          ListTile(
            title: Text(widget.music == null ? '我的歌单' : '添加到歌单'),
            trailing: IconButton(
              tooltip: '新建歌单',
              onPressed: create,
              icon: const Icon(Icons.add),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Playlist>>(
              future: playlists,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('加载歌单失败'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snapshot.data!;
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final playlist = items[index];
                    return ListTile(
                      leading: const Icon(Icons.queue_music),
                      title: Text(playlist.name),
                      trailing:
                          widget.music == null &&
                              playlist.id != DatabaseService.scanPlaylistId
                          ? Semantics(
                              identifier: 'playlist-delete-${playlist.name}',
                              child: IconButton(
                                tooltip: '删除歌单',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => delete(playlist),
                              ),
                            )
                          : null,
                      onTap: () => select(playlist),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
