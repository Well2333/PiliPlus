import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/playback_intent.dart';
import 'package:PiliPlus/services/pilisync/playback.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/playback.dart';
import 'package:PiliPlus/services/video_together/timeline.dart';
import 'package:flutter_test/flutter_test.dart';

VideoTogetherRoom state({
  double peer = 10,
  bool paused = false,
  bool buffering = false,
  bool ready = true,
  int revision = 1,
  double position = 10,
}) => VideoTogetherRoom(
  name: 'test',
  lastUpdateClientTime: 0,
  lastUpdateServerTime: 0,
  playbackRate: 1,
  currentTime: position,
  paused: paused,
  url: 'https://www.bilibili.com/video/BV1fK4y1t7hj',
  duration: 600,
  isPublic: false,
  isProtected: false,
  videoTitle: '',
  waitForLoading: buffering,
  memberCount: 2,
  ownMemberId: 'self',
  controlRevision: revision,
  timelines: [
    TogetherTimelineSample(
      memberId: 'peer',
      position: peer,
      sampleTime: 0,
      rate: 1,
      playing: !paused,
      ready: ready,
      buffering: buffering,
      active: true,
      controlRevision: revision,
    ),
  ],
);

void main() {
  test('specified catch-up thresholds include their upper boundaries', () {
    for (final sample in [
      (0.5, 1.0),
      (0.501, 1.25),
      (1.25, 1.25),
      (1.251, 2.0),
      (2.5, 2.0),
      (2.501, 3.0),
      (6.0, 3.0),
    ]) {
      expect(TogetherTimelinePolicy.multiplier(sample.$1), sample.$2);
    }
    final result = TogetherTimelinePolicy.target([10, 16.001], 20);
    expect(result.rewind, true);
    expect(result.position, 10);
  });
  for (final sample in [(0.8, 1.25), (2.0, 2.0), (4.0, 3.0)]) {
    test(
      'slow player catches up at ${sample.$2} without seek or pause',
      () async {
        final player = _Engine();
        final sync = PiliSyncPlaybackSynchronizer();
        await sync.apply(
          playback: player,
          room: state(),
          getServerNow: () => 0,
        );
        await sync.apply(
          playback: player,
          room: state(peer: 10 + sample.$1),
          getServerNow: () => 0,
        );
        expect(player.effective, sample.$2);
        expect(player.seeks, 0);
        expect(player.pauses, 0);
        player.position = 10 + sample.$1 - 0.3;
        await sync.apply(
          playback: player,
          room: state(peer: 10 + sample.$1),
          getServerNow: () => 0,
        );
        expect(player.effective, 1);
      },
    );
  }
  test(
    'over six seconds rewinds fast player and never jumps slow player forward',
    () async {
      final fast = _Engine(), slow = _Engine();
      final a = PiliSyncPlaybackSynchronizer(),
          b = PiliSyncPlaybackSynchronizer();
      await a.apply(playback: fast, room: state(), getServerNow: () => 0);
      await b.apply(playback: slow, room: state(), getServerNow: () => 0);
      fast.position = 20;
      await a.apply(
        playback: fast,
        room: state(peer: 10),
        getServerNow: () => 0,
      );
      await b.apply(
        playback: slow,
        room: state(peer: 20),
        getServerNow: () => 0,
      );
      expect(fast.position, 10);
      expect(fast.seeks, 1);
      expect(slow.position, 10);
      expect(slow.seeks, 0);
      expect(slow.effective, 1);
    },
  );
  test(
    'unready joining member cannot pause or rewind an already playing member',
    () async {
      final player = _Engine();
      await PiliSyncPlaybackSynchronizer().apply(
        playback: player,
        room: state(peer: 0, ready: false, buffering: true),
        getServerNow: () => 0,
      );
      expect(player.playing, true);
      expect(player.position, 10);
      expect(player.pauses, 0);
    },
  );
  test(
    'explicit pause and seek bypass catch-up and ignore stale peer progress',
    () async {
      final player = _Engine();
      final sync = PiliSyncPlaybackSynchronizer();
      await sync.apply(playback: player, room: state(), getServerNow: () => 0);
      await sync.apply(
        playback: player,
        room: state(peer: 20, paused: true, position: 8, revision: 2),
        forceSeek: true,
        getServerNow: () => 0,
      );
      expect(player.position, 8);
      expect(player.playing, false);
      expect(player.effective, 1);
    },
  );
  test(
    'loading transition triggers hard alignment without waiting pause',
    () async {
      final player = _Engine();
      final sync = PiliSyncPlaybackSynchronizer();
      await sync.apply(playback: player, room: state(), getServerNow: () => 0);
      await sync.apply(
        playback: player,
        room: state(buffering: true),
        getServerNow: () => 0,
      );
      await sync.apply(
        playback: player,
        room: state(peer: 11),
        getServerNow: () => 0,
      );
      expect(player.position, 11);
      expect(player.effective, 1);
      expect(player.pauses, 0);
    },
  );
  test('report burst cools only after aligned observations and minimum warm period', () {
    final cadence = TogetherReportCadence()..heat(0);
    expect(cadence.interval(0), 0.25);
    cadence
      ..observe(true)
      ..observe(true)
      ..observe(true);
    expect(cadence.interval(1), 0.25);
    expect(cadence.interval(2), 1);
    cadence.heat(3);
    expect(cadence.interval(3), 0.25);
    expect(cadence.interval(12), 1);
  });
  test('buffering cannot acknowledge a seek or undo it on recovery', () async {
    final player = _Engine();
    final sync = PiliSyncPlaybackSynchronizer();
    await sync.apply(playback: player, room: state(), getServerNow: () => 0);
    player.buffering = true;
    expect(
      await sync.apply(
        playback: player,
        room: state(peer: 60, position: 60, revision: 2),
        getServerNow: () => 0,
        forceSeek: true,
      ),
      false,
    );
    expect(player.position, 10);
    player.buffering = false;
    await sync.apply(
      playback: player,
      room: state(peer: 60, position: 60, revision: 2),
      getServerNow: () => 0,
    );
    expect(player.position, 60);
    expect(player.effective, 1);
  });
  test(
    'a seek command is not applied until the decoder position changes',
    () async {
      final player = _Engine();
      final sync = PiliSyncPlaybackSynchronizer();
      await sync.apply(playback: player, room: state(), getServerNow: () => 0);
      player.delayedSeek = true;
      expect(
        await sync.apply(
          playback: player,
          room: state(peer: 60, position: 60, revision: 2),
          getServerNow: () => 0,
          forceSeek: true,
        ),
        false,
      );
      player.position = 60;
      expect(
        await sync.apply(
          playback: player,
          room: state(peer: 60, position: 60, revision: 2),
          getServerNow: () => 0,
        ),
        true,
      );
    },
  );
}

class _Engine implements VideoTogetherPlayback, TogetherIntentPlayback {
  double position = 10, base = 1, effective = 1;
  bool playing = true, buffering = false, delayedSeek = false;
  int seeks = 0, pauses = 0;
  @override
  bool get isReady => true;
  @override
  bool get isPlaying => playing;
  @override
  bool get isBuffering => buffering;
  @override
  bool get keepsPlayingInBackground => false;
  @override
  double get positionSeconds => position;
  @override
  double get durationSeconds => 600;
  @override
  double get playbackRate => base;
  @override
  double get effectivePlaybackRate => effective;
  @override
  Stream<PlaybackIntent> get userIntents => const Stream.empty();
  @override
  bool get wantsAutoPlay => true;
  @override
  Future<void> prepare() async {}
  @override
  Future<void> recover() async {}
  @override
  Future<void> play() async {
    playing = true;
  }

  @override
  Future<void> pause() async {
    playing = false;
    pauses++;
  }

  @override
  Future<void> seek(double value) async {
    if (!delayedSeek) {
      position = value;
    }
    seeks++;
  }

  @override
  Future<void> setPlaybackRate(double value) async {
    base = effective = value;
  }

  @override
  Future<void> setEffectivePlaybackRate(double value) async {
    effective = value;
  }
}
