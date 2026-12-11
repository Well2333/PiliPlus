import 'dart:math' as math;

final class PiliSyncClock {
  PiliSyncClock({required this.localNow});
  final double Function() localNow;
  final _samples = <({double at, double rtt, double offset})>[];
  double _offset = 0;
  double _lastNow = 0;
  bool _seeded = false;
  double get roundTripMs =>
      _samples.isEmpty ? 500 : _samples.map((s) => s.rtt).reduce(math.min);
  double get uncertaintyMs => roundTripMs / 2 + 20;
  double get serverNowMs {
    final now = localNow() + _offset;
    _lastNow = math.max(_lastNow, now);
    return _lastNow;
  }

  void seed(double serverMs) {
    _samples.clear();
    _offset = serverMs - localNow();
    _lastNow = serverMs;
    _seeded = true;
  }

  void observe({
    required double sent,
    required double received,
    required double serverReceived,
    required double serverSent,
  }) {
    final rtt = received - sent - (serverSent - serverReceived);
    if (!rtt.isFinite ||
        rtt < 0 ||
        rtt > 15000 ||
        serverSent < serverReceived) {
      return;
    }
    final offset = ((serverReceived - sent) + (serverSent - received)) / 2;
    _samples.removeWhere((sample) => received - sample.at > 30000);
    _samples.add((at: received, rtt: rtt, offset: offset));
    if (_samples.length > 32) _samples.removeAt(0);
    final ranked = [..._samples]..sort((a, b) => a.rtt.compareTo(b.rtt));
    final candidate = ranked.first.offset;
    _offset = !_seeded || _samples.length == 1
        ? candidate
        : _offset + (candidate - _offset) * 0.2;
    _seeded = true;
  }
}

abstract final class PiliSyncDriftPolicy {
  static ({bool seek, double rate}) correction({
    required double error,
    required double baseRate,
    required double uncertaintySeconds,
    required bool forceSeek,
    double hardSeekSeconds = 1.5,
  }) {
    if (!error.isFinite || !baseRate.isFinite || baseRate <= 0) {
      return (seek: false, rate: 1);
    }
    final deadband = math.max(0.1, uncertaintySeconds);
    final hardThreshold = math.max(hardSeekSeconds, uncertaintySeconds * 3);
    if (forceSeek || error.abs() > hardThreshold) {
      return (seek: true, rate: baseRate);
    }
    if (error.abs() <= deadband) return (seek: false, rate: baseRate);
    final adjustment = (error / 6).clamp(-0.03, 0.03);
    return (seek: false, rate: baseRate * (1 + adjustment));
  }
}
