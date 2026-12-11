import 'package:PiliPlus/services/pilisync/clock.dart';
import 'package:PiliPlus/services/video_together/mode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('existing and unknown settings default to VT', () {
    expect(resolveTogetherMode(null), TogetherMode.videoTogether);
    expect(resolveTogetherMode('unknown'), TogetherMode.videoTogether);
    expect(resolveTogetherMode('piliSync'), TogetherMode.piliSync);
  });
  test('clock ignores negative RTT and ages old fast path samples', () {
    double local = 0;
    final clock = PiliSyncClock(localNow: () => local)
      ..seed(1000)
      ..observe(
        sent: 0,
        received: 20,
        serverReceived: 1010,
        serverSent: 1010,
      );
    local = 20;
    expect(clock.serverNowMs, closeTo(1020, 0.01));
    clock.observe(
      sent: 100,
      received: 110,
      serverReceived: 1000,
      serverSent: 2000,
    );
    expect(clock.roundTripMs, 20);
    local = 32000;
    clock.observe(
      sent: 31700,
      received: 32000,
      serverReceived: 32950,
      serverSent: 32950,
    );
    expect(clock.roundTripMs, 300);
    final previous = clock.serverNowMs;
    clock.observe(
      sent: 32000,
      received: 32300,
      serverReceived: 32150,
      serverSent: 32150,
    );
    expect(clock.serverNowMs, greaterThanOrEqualTo(previous));
  });
  test(
    'small error is left alone, medium error changes temporary speed only',
    () {
      expect(
        PiliSyncDriftPolicy.correction(
          error: 0.05,
          baseRate: 1.5,
          uncertaintySeconds: 0.02,
          forceSeek: false,
        ),
        (seek: false, rate: 1.5),
      );
      final decision = PiliSyncDriftPolicy.correction(
        error: 0.4,
        baseRate: 1.5,
        uncertaintySeconds: 0.02,
        forceSeek: false,
      );
      expect(decision.seek, false);
      expect(decision.rate, closeTo(1.545, 0.00001));
      expect(
        PiliSyncDriftPolicy.correction(
          error: 3,
          baseRate: 1,
          uncertaintySeconds: 0.02,
          forceSeek: false,
        ).seek,
        true,
      );
      expect(
        PiliSyncDriftPolicy.correction(
          error: 0.01,
          baseRate: 1,
          uncertaintySeconds: 0.02,
          forceSeek: true,
        ).seek,
        true,
      );
    },
  );
}
