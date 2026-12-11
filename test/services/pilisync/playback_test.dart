import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/playback_intent.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/playback.dart';
import 'package:flutter_test/flutter_test.dart';

VideoTogetherRoom room({
  bool paused = false,
  bool waiting = false,
  double rate = 1.5,
  double duration = 600,
}) => VideoTogetherRoom(
  name: 'fixture',
  lastUpdateClientTime: 0,
  lastUpdateServerTime: 0,
  playbackRate: rate,
  currentTime: 10,
  paused: paused,
  url: 'https://www.bilibili.com/video/BV1xx411c7mD',
  duration: duration,
  isPublic: false,
  isProtected: true,
  videoTitle: '',
  waitForLoading: waiting,
  memberCount: 2,
);

void main() {
  Future<bool> sync(
    VideoTogetherRemotePlaybackSynchronizer synchronizer,
    _Playback player, {
    bool forceSeek = false,
    bool paused = false,
    bool smooth = true,
  }) => synchronizer.apply(
    playback: player,
    room: room(paused: paused),
    getServerNow: () => 0,
    syncPlaybackRate: true,
    waitForLoading: true,
    playingThreshold: 0.5,
    smoothSync: smooth,
    forceSeek: forceSeek,
    uncertaintySeconds: 0.02,
  );
  test('smooth correction changes effective speed without changing base rate or seeking', () async {
    final player = _Playback();
    expect(await sync(VideoTogetherRemotePlaybackSynchronizer(), player), true);
    expect(player.seeks, 0);
    expect(player.playbackRate, 1.5);
    expect(player.effectivePlaybackRate, closeTo(1.545, 0.00001));
  });
  test(
    'explicit small seek is applied even inside the smooth deadband',
    () async {
      final player = _Playback()..position = 9.99;
      await sync(
        VideoTogetherRemotePlaybackSynchronizer(),
        player,
        forceSeek: true,
      );
      expect(player.seeks, 1);
      expect(player.position, 10);
    },
  );
  test('buffering does not trigger repeated seeks or acceleration', () async {
    final player = _Playback()
      ..buffering = true
      ..position = 2;
    final synchronizer = VideoTogetherRemotePlaybackSynchronizer();
    await sync(synchronizer, player);
    await sync(synchronizer, player);
    expect(player.seeks, 0);
    expect(player.effectivePlaybackRate, 1.5);
  });
  test('VT keeps its existing threshold correction path', () async {
    final player = _Playback()..position = 9;
    await sync(
      VideoTogetherRemotePlaybackSynchronizer(),
      player,
      smooth: false,
    );
    expect(player.seeks, 1);
    expect(player.effectivePlaybackRate, 1.5);
  });
  test('pause restores user speed after temporary acceleration', () async {
    final player = _Playback();
    final synchronizer = VideoTogetherRemotePlaybackSynchronizer();
    await sync(synchronizer, player);
    await sync(synchronizer, player, paused: true);
    expect(player.isPlaying, false);
    expect(player.effectivePlaybackRate, 1.5);
  });
}

class _Playback implements VideoTogetherPlayback, TogetherIntentPlayback {
  double position = 9.6, baseRate = 1.5, effectiveRate = 1.5;
  bool buffering = false, playing = true;
  int seeks = 0, playCalls = 0, pauseCalls = 0, prepareCalls = 0;
  bool ready = true;
  void Function()? onPlay;
  @override
  bool get isReady => ready;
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
  double get playbackRate => baseRate;
  @override
  double get effectivePlaybackRate => effectiveRate;
  @override
  Stream<PlaybackIntent> get userIntents => const Stream.empty();
  @override
  bool get wantsAutoPlay => true;
  @override
  Future<void> setEffectivePlaybackRate(double value) async {
    effectiveRate = value;
  }

  @override
  Future<void> setPlaybackRate(double value) async {
    baseRate = effectiveRate = value;
  }

  @override
  Future<void> seek(double value) async {
    seeks++;
    position = value;
  }

  @override
  Future<void> play() async {
    playCalls++;
    playing = true;
    onPlay?.call();
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    playing = false;
  }

  @override
  Future<void> prepare() async {
    prepareCalls++;
    ready = true;
  }

  @override
  Future<void> recover() async {}
}
