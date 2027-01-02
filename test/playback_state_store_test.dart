import 'dart:convert';

import 'package:asmr_club_client/models/playback_snapshot.dart';
import 'package:asmr_club_client/services/playback_state_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlaybackStateStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('returns defaults when no playback state was saved', () async {
      final snapshot = await PlaybackStateStore().load();

      expect(snapshot.playlistId, isNull);
      expect(snapshot.trackPath, isNull);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.playMode, PlayMode.listLoop);
    });

    test('saves and loads track path, position and play mode', () async {
      final store = PlaybackStateStore();
      await store.save(
        const PlaybackSnapshot(
          playlistId: 12,
          trackPath: '/storage/emulated/0/Music/entry/audio.m4s',
          position: Duration(minutes: 12, seconds: 34, milliseconds: 567),
          playMode: PlayMode.listOrder,
        ),
      );

      final snapshot = await store.load();

      expect(snapshot.playlistId, 12);
      expect(snapshot.trackPath, '/storage/emulated/0/Music/entry/audio.m4s');
      expect(
        snapshot.position,
        const Duration(minutes: 12, seconds: 34, milliseconds: 567),
      );
      expect(snapshot.playMode, PlayMode.listOrder);
    });

    test('normalizes invalid stored values', () async {
      SharedPreferences.setMockInitialValues({
        'playback.snapshot': jsonEncode({
          'trackPath': '',
          'positionMs': -100,
          'playMode': 'unknown',
        }),
      });

      final snapshot = await PlaybackStateStore().load();

      expect(snapshot.trackPath, isNull);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.playMode, PlayMode.listLoop);
    });

    test('falls back to defaults for malformed stored state', () async {
      SharedPreferences.setMockInitialValues({
        'playback.snapshot': '{invalid-json',
      });

      final snapshot = await PlaybackStateStore().load();

      expect(snapshot.trackPath, isNull);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.playMode, PlayMode.listLoop);
    });

    test('clears track and position while preserving play mode', () async {
      final store = PlaybackStateStore();
      await store.save(
        const PlaybackSnapshot(
          trackPath: '/music/a.mp3',
          position: Duration(seconds: 45),
          playMode: PlayMode.singleLoop,
        ),
      );
      await store.save(const PlaybackSnapshot(playMode: PlayMode.singleLoop));

      final snapshot = await store.load();

      expect(snapshot.trackPath, isNull);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.playMode, PlayMode.singleLoop);
    });
  });
}
