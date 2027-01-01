import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asmr_club_client/pages/directory_picker_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.example.asmr_club_client/path_resolver');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('目录浏览器可以进入 Android/data 并返回选择结果', (tester) async {
    final requestedPaths = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'listDirectoriesNative') return null;
      final arguments = call.arguments as Map<Object?, Object?>;
      final path = arguments['path'] as String;
      requestedPaths.add(path);
      switch (path) {
        case '/storage/emulated/0':
          return <Map<String, String>>[
            {'name': 'Android', 'path': '/storage/emulated/0/Android'},
          ];
        case '/storage/emulated/0/Android':
          return <Map<String, String>>[
            {'name': 'data', 'path': '/storage/emulated/0/Android/data'},
          ];
        case '/storage/emulated/0/Android/data':
          return <Map<String, String>>[
            {
              'name': 'tv.danmaku.bili',
              'path': '/storage/emulated/0/Android/data/tv.danmaku.bili',
            },
          ];
        default:
          return <Map<String, String>>[];
      }
    });

    String? selectedPath;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    selectedPath = await Navigator.of(context).push<String>(
                      MaterialPageRoute<String>(
                        builder: (_) => const DirectoryPickerPage(
                          roots: [
                            DirectoryRoot(
                              path: '/storage/emulated/0',
                              label: '内部存储',
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  child: const Text('打开目录选择'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('打开目录选择'));
    await tester.pumpAndSettle();
    expect(find.text('Android'), findsOneWidget);

    await tester.tap(find.text('Android'));
    await tester.pumpAndSettle();
    expect(find.text('data'), findsOneWidget);

    await tester.tap(find.text('data'));
    await tester.pumpAndSettle();
    expect(find.text('tv.danmaku.bili'), findsOneWidget);

    await tester.tap(find.text('tv.danmaku.bili'));
    await tester.pumpAndSettle();
    expect(
      find.text('/storage/emulated/0/Android/data/tv.danmaku.bili'),
      findsOneWidget,
    );

    await tester.tap(find.text('选择当前目录'));
    await tester.pumpAndSettle();
    expect(selectedPath, '/storage/emulated/0/Android/data/tv.danmaku.bili');
    expect(requestedPaths, [
      '/storage/emulated/0',
      '/storage/emulated/0/Android',
      '/storage/emulated/0/Android/data',
      '/storage/emulated/0/Android/data/tv.danmaku.bili',
    ]);
  });
}
