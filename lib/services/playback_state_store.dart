import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/playback_snapshot.dart';

class PlaybackStateStore {
  static const _snapshotKey = 'playback.snapshot';

  Future<SharedPreferences>? _preferencesFuture;

  Future<SharedPreferences> get _preferences {
    return _preferencesFuture ??= SharedPreferences.getInstance();
  }

  Future<PlaybackSnapshot> load() async {
    final preferences = await _preferences;
    final rawSnapshot = preferences.getString(_snapshotKey);
    if (rawSnapshot == null || rawSnapshot.isEmpty) {
      return const PlaybackSnapshot();
    }

    try {
      final decoded = jsonDecode(rawSnapshot);
      if (decoded is! Map<String, dynamic>) {
        return const PlaybackSnapshot();
      }

      final rawTrackPath = decoded['trackPath'];
      final rawPositionMs = decoded['positionMs'];
      final rawPlayMode = decoded['playMode'];
      return PlaybackSnapshot(
        playlistId: decoded['playlistId'] is int
            ? decoded['playlistId'] as int
            : null,
        trackPath: rawTrackPath is String && rawTrackPath.isNotEmpty
            ? rawTrackPath
            : null,
        position: Duration(
          milliseconds: rawPositionMs is int && rawPositionMs > 0
              ? rawPositionMs
              : 0,
        ),
        playMode: PlaybackSnapshot.parsePlayMode(
          rawPlayMode is String ? rawPlayMode : null,
        ),
      );
    } catch (_) {
      return const PlaybackSnapshot();
    }
  }

  Future<void> save(PlaybackSnapshot snapshot) async {
    final preferences = await _preferences;
    final trackPath = snapshot.trackPath;
    final hasTrack = trackPath != null && trackPath.isNotEmpty;
    final positionMs = snapshot.position.inMilliseconds;
    await preferences.setString(
      _snapshotKey,
      jsonEncode(<String, Object?>{
        'playlistId': snapshot.playlistId,
        'trackPath': hasTrack ? trackPath : null,
        'positionMs': hasTrack && positionMs > 0 ? positionMs : 0,
        'playMode': snapshot.playMode.name,
      }),
    );
  }
}
