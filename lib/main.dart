import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/player_provider.dart';
import 'providers/sleep_timer_provider.dart';
import 'providers/theme_provider.dart';
import 'pages/home_page.dart';
import 'pages/settings_page.dart';
import 'pages/scan_page.dart';
import 'pages/about_page.dart';
import 'pages/cache_management_page.dart';
import 'pages/diagnostic_page.dart';
import 'services/diagnostics/diagnostic_logger.dart';
import 'services/diagnostics/diagnostic_service.dart';
import 'widgets/app_drawer.dart';
import 'widgets/immersive_player.dart';
import 'widgets/playlist_sheet.dart';
import 'widgets/sleep_timer_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DiagnosticLogger.instance.initialize();
  FlutterError.onError = (details) {
    DiagnosticLogger.instance.error(
      'flutter.error',
      message: details.context?.toString(),
      error: details.exception,
      stackTrace: details.stack,
    );
    FlutterError.presentError(details);
  };
  ui.PlatformDispatcher.instance.onError = (error, stackTrace) {
    DiagnosticLogger.instance.error(
      'dart.uncaught',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  };

  DiagnosticLogger.instance.info('app.main.start');
  try {
    final player = await initAudioService();
    DiagnosticLogger.instance.info('app.audio_service.ready');
    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerProvider>.value(value: player),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(
            create: (_) => SleepTimerProvider(onExpire: player.pause),
          ),
        ],
        child: const MyApp(),
      ),
    );
  } catch (error, stackTrace) {
    DiagnosticLogger.instance.error(
      'app.audio_service.failed',
      message: '音频服务初始化失败，使用普通播放器启动',
      error: error,
      stackTrace: stackTrace,
    );
    // 即使音频服务初始化失败，也尝试启动应用
    final player = PlayerProvider();
    await player.initialization;
    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerProvider>.value(value: player),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(
            create: (_) => SleepTimerProvider(onExpire: player.pause),
          ),
        ],
        child: const MyApp(),
      ),
    );
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DiagnosticLogger.instance.info(
      'app.lifecycle',
      data: <String, Object?>{'state': state.name},
    );
    if (state == AppLifecycleState.resumed) {
      unawaited(DiagnosticService.instance.retryPendingUploads());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(context.read<PlayerProvider>().savePlaybackState());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeProvider>(
      builder: (context, themeProvider, child) {
        return MaterialApp(
          title: 'ASMR Club',
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
            useMaterial3: true,
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.deepPurple,
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
          ),
          themeMode: themeProvider.themeMode,
          initialRoute: '/',
          routes: {
            '/': (context) => const MainNavigationPage(),
            '/scan': (context) => const ScanPage(),
            '/about': (context) => const AboutPage(),
            '/cache-management': (context) => const CacheManagementPage(),
            '/diagnostics': (context) => const DiagnosticPage(),
          },
        );
      },
    );
  }
}

/// 主导航页面，包含底部 TabBar
class MainNavigationPage extends StatefulWidget {
  const MainNavigationPage({super.key});

  @override
  State<MainNavigationPage> createState() => _MainNavigationPageState();
}

class _MainNavigationPageState extends State<MainNavigationPage> {
  int _currentIndex = 0;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  void _openDrawer() {
    DiagnosticLogger.instance.info('menu.drawer.open_request');
    _scaffoldKey.currentState?.openDrawer();
  }

  Future<void> _openPlaylists() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    setState(() => _currentIndex = 0);
    await showPlaylistSheet(context);
  }

  Future<void> _openSleepTimerDialog() async {
    DiagnosticLogger.instance.info('sleep_timer.menu.tap');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;

    final timer = context.read<SleepTimerProvider>();
    DiagnosticLogger.instance.info(
      'sleep_timer.dialog.open',
      data: <String, Object?>{'active': timer.isActive},
    );
    final started = await showSleepTimerDialog(context);
    if (!mounted) return;
    DiagnosticLogger.instance.info(
      'sleep_timer.dialog.closed',
      data: <String, Object?>{'started': started == true},
    );
    if (started == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已开启定时关闭')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerProvider>(
      builder: (context, player, child) {
        final pages = <Widget>[
          HomePage(
            key: ValueKey(player.browsedPlaylistId),
            onOpenMenu: _openDrawer,
          ),
          const SettingsPage(),
        ];

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) async {
            if (didPop) return;

            // 如果沉浸式播放器打开，关闭它
            if (player.isImmersive) {
              player.toggleImmersive(false);
              return;
            }

            final shouldPop = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('确认退出'),
                content: const Text('确定要退出 ASMR Club 吗？'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text(
                      '确定',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            );

            if (shouldPop == true) {
              await player.savePlaybackState();
              SystemNavigator.pop();
            }
          },
          child: Stack(
            children: [
              Scaffold(
                key: _scaffoldKey,
                onDrawerChanged: (isOpened) {
                  DiagnosticLogger.instance.info(
                    'menu.drawer.state',
                    data: <String, Object?>{'opened': isOpened},
                  );
                },
                drawer: AppDrawer(
                  onSleepTimerTap: _openSleepTimerDialog,
                  onPlaylistsTap: _openPlaylists,
                ),
                body: IndexedStack(index: _currentIndex, children: pages),
                bottomNavigationBar: BottomNavigationBar(
                  currentIndex: _currentIndex,
                  onTap: (index) {
                    setState(() {
                      _currentIndex = index;
                    });
                  },
                  items: const [
                    BottomNavigationBarItem(
                      icon: Icon(Icons.home),
                      label: '首页',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.settings),
                      label: '设置',
                    ),
                  ],
                ),
              ),
              if (player.isImmersive)
                Positioned.fill(
                  child: Material(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: const SafeArea(child: ImmersivePlayer()),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
