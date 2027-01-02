enum PlayMode { singleLoop, listOrder, listLoop }

class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.trackPath,
    this.playlistId,
    this.position = Duration.zero,
    this.playMode = PlayMode.listLoop,
  });

  final String? trackPath;
  final int? playlistId;
  final Duration position;
  final PlayMode playMode;

  static PlayMode parsePlayMode(String? value) {
    return PlayMode.values.firstWhere(
      (mode) => mode.name == value,
      orElse: () => PlayMode.listLoop,
    );
  }
}
