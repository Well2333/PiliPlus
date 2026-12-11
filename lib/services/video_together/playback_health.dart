/// mpv's core-idle also fires during pause and seeks. Treat it as a stall only
/// when an intended playing decoder has actually stopped advancing.
final class TogetherPlaybackHealth {
  double? _position;
  double _lastAdvance = 0;

  bool buffering({
    required double now,
    required double position,
    required bool ready,
    required bool playing,
    required bool rawBuffering,
  }) {
    if (_position == null ||
        (position - _position!).abs() >= 0.05 ||
        !playing) {
      _lastAdvance = now;
      _position = position;
    }
    if (!ready) return true;
    return playing && rawBuffering && now - _lastAdvance >= 0.5;
  }
}
