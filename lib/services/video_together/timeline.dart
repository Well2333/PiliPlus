import 'dart:math' as math;

/// A measured player clock, never an instruction to the other players.
final class TogetherTimelineSample {
  const TogetherTimelineSample({
    required this.memberId,
    required this.position,
    required this.sampleTime,
    required this.rate,
    required this.playing,
    required this.ready,
    required this.buffering,
    required this.active,
    required this.controlRevision,
  });
  final String memberId;
  final double position, sampleTime, rate;
  final bool playing, ready, buffering, active;
  final int controlRevision;

  double project(double now) =>
      position +
      (playing && ready && !buffering
          ? math.max(0, now - sampleTime) * rate
          : 0);
  bool usable(double now, int revision) =>
      active &&
      ready &&
      !buffering &&
      controlRevision >= revision &&
      now - sampleTime <= 3 &&
      now - sampleTime >= -1;
}

final class TogetherTimelineTarget {
  const TogetherTimelineTarget(this.position, {this.rewind = false});
  final double position;
  final bool rewind;
}

abstract final class TogetherTimelinePolicy {
  static const tolerance = 0.5;

  static double multiplier(double behind) => switch (behind) {
    <= 0.5 => 1,
    <= 1.25 => 1.25,
    <= 2.5 => 2,
    <= 6 => 3,
    _ => 1,
  };

  static TogetherTimelineTarget target(
    Iterable<double> positions,
    double fallback,
  ) {
    final values = positions.where((p) => p.isFinite).toList();
    if (values.isEmpty) return TogetherTimelineTarget(fallback);
    final slow = values.reduce(math.min), fast = values.reduce(math.max);
    return fast - slow > 6
        ? TogetherTimelineTarget(slow, rewind: true)
        : TogetherTimelineTarget(fast);
  }
}

/// Bounded activity burst; three aligned observations cool reporting to 1Hz.
final class TogetherReportCadence {
  double _hotUntil = 0,
      _minimumHotUntil = 0,
      _lastSent = double.negativeInfinity;
  int _aligned = 0;
  void heat(double now) {
    _hotUntil = now + 8;
    _minimumHotUntil = now + 2;
    _aligned = 0;
  }

  void observe(bool aligned) => _aligned = aligned ? _aligned + 1 : 0;
  double interval(double now) =>
      now < _hotUntil && (now < _minimumHotUntil || _aligned < 3) ? 0.25 : 1;
  bool due(double now) => now - _lastSent >= interval(now);
  void sent(double now) => _lastSent = now;
  void reset() {
    _hotUntil = 0;
    _minimumHotUntil = 0;
    _lastSent = double.negativeInfinity;
    _aligned = 0;
  }
}
