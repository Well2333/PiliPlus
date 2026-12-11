enum PlaybackIntentKind { play, pause, seek, rate }

final class PlaybackIntent {
  const PlaybackIntent(this.kind, [this.value]);
  final PlaybackIntentKind kind;
  final double? value;
}
