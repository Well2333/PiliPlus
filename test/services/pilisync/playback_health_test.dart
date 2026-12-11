import 'package:PiliPlus/services/video_together/playback_health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'idle flags cannot classify an advancing or paused decoder as stalled',
    () {
      final health = TogetherPlaybackHealth();
      for (var i = 0; i < 20; i++) {
        expect(
          health.buffering(
            now: i / 10,
            position: i / 10,
            ready: true,
            playing: true,
            rawBuffering: true,
          ),
          false,
        );
      }
      expect(
        health.buffering(
          now: 5,
          position: 2,
          ready: true,
          playing: false,
          rawBuffering: true,
        ),
        false,
      );
    },
  );
  test('persistent buffering is detected and actual progress clears it', () {
    final health = TogetherPlaybackHealth();
    bool sample(double at, double position) => health.buffering(
      now: at,
      position: position,
      ready: true,
      playing: true,
      rawBuffering: true,
    );
    expect(sample(0, 10), false);
    expect(sample(0.4, 10), false);
    expect(sample(0.5, 10), true);
    expect(sample(1, 10.2), false);
    expect(sample(1.6, 10.2), true);
    expect(sample(1.7, 20), false);
  });
}
