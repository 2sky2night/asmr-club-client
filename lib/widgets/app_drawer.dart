import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/sleep_timer_provider.dart';
import '../services/diagnostics/diagnostic_logger.dart';

/// 应用左侧菜单抽屉。
class AppDrawer extends StatelessWidget {
  const AppDrawer({
    super.key,
    required this.onSleepTimerTap,
    required this.onPlaylistsTap,
  });

  final VoidCallback onSleepTimerTap;
  final VoidCallback onPlaylistsTap;

  @override
  Widget build(BuildContext context) {
    final timer = context.watch<SleepTimerProvider>();

    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
              child: Text(
                'ASMR Club',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.queue_music),
              title: const Text('歌单列表'),
              onTap: () {
                Navigator.of(context).pop();
                onPlaylistsTap();
              },
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('定时关闭'),
              subtitle: timer.isActive
                  ? Text(SleepTimerProvider.formatRemaining(timer.remaining))
                  : null,
              onTap: () {
                DiagnosticLogger.instance.info(
                  'menu.drawer.item_tap',
                  data: const <String, Object?>{'item': 'sleep_timer'},
                );
                Navigator.of(context).pop();
                onSleepTimerTap();
              },
            ),
          ],
        ),
      ),
    );
  }
}
