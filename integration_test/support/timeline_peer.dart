import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/playback_intent.dart';
import 'package:PiliPlus/services/pilisync/client.dart';
import 'package:PiliPlus/services/pilisync/playback.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/playback.dart';
import 'package:PiliPlus/services/video_together/playback_health.dart';
import 'package:PiliPlus/services/video_together/timeline.dart';
import 'package:media_kit/media_kit.dart';

/// A second independent native decoder. No mocked player positions are used.
final class TimelinePeer
    implements VideoTogetherPlayback, TogetherIntentPlayback {
  TimelinePeer(this.client, this.room) {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }
  final PiliSyncClient client;
  final VideoTogetherRoom? Function() room;
  late final Player player;
  final _sync = PiliSyncPlaybackSynchronizer();
  final _health = TogetherPlaybackHealth();
  final _cadence = TogetherReportCadence();
  final errors = <Object>[];
  Timer? _timer;
  bool _busy = false, _closed = false, _loaded = false;
  bool _injectingDrift = false;
  double _correctionHoldUntil = 0;
  bool forcedBuffering = false;
  int _mediaEpoch = -1, _revision = -1;
  double _baseRate = 1;

  Future<void> open(Media media) async {
    _loaded = false;
    if (_mediaEpoch < 0) {
      player = await Player.create(configuration: const PlayerConfiguration());
      player.setMediaHeader(
        userAgent: 'Mozilla/5.0',
        referer: 'https://www.bilibili.com',
      );
    }
    _mediaEpoch = room()!.mediaEpoch;
    _sync.reset();
    await player.open(media.copyWith(start: Duration.zero), play: false);
    await player.setVolume(0);
    _loaded = true;
    _cadence.heat(client.serverNow);
  }

  Future<void> _tick() async {
    if (_closed || !_loaded || _injectingDrift || !client.isConnected) return;
    final value = room();
    if (value == null || value.mediaEpoch != _mediaEpoch) return;
    final now = client.serverNow;
    if (_revision != value.controlRevision) {
      _revision = value.controlRevision;
      _cadence.heat(now);
    }
    if (_cadence.due(now)) {
      client.reportTimeline(
        position: positionSeconds,
        rate: effectivePlaybackRate,
        playing: isPlaying,
        ready: isReady && client.appliedRevision >= client.revision,
        buffering: isBuffering,
        active: true,
      );
      _cadence.sent(now);
    }
    if (_busy || now < _correctionHoldUntil) return;
    _busy = true;
    try {
      final applied = await _sync.apply(
        playback: this,
        room: value,
        getServerNow: () => client.serverNow,
        forceSeek: client.needsSeek,
        isCurrent: () =>
            !_closed &&
            room()?.mediaEpoch == _mediaEpoch &&
            room()?.controlRevision == value.controlRevision,
        onAlignment: _cadence.observe,
      );
      if (applied) {
        client.appliedRevision = value.controlRevision;
        client.needsSeek = false;
      }
    } catch (error) {
      errors.add(error);
    } finally {
      _busy = false;
    }
  }

  Future<void> buffer(bool value) async {
    forcedBuffering = value;
    _cadence.heat(client.serverNow);
    if (value) await player.pause();
  }

  /// Inject an actual decoder clock jump separately from the loading test.
  /// Do not publish the artificial seek's transient buffering as a load event.
  Future<void> injectDrift(double seconds) async {
    _injectingDrift = true;
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await seek(seconds);
    if (player.state.buffering) {
      await player.stream.buffering
          .firstWhere((value) => !value)
          .timeout(const Duration(seconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _cadence.heat(client.serverNow);
    _correctionHoldUntil = client.serverNow + 3;
    _injectingDrift = false;
    // ignore: avoid_print
    print(
      '[PiliSync decoder] injected actual position=$positionSeconds, buffering=$isBuffering',
    );
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (_mediaEpoch >= 0) await player.dispose();
  }

  @override
  bool get isReady => _loaded && player.state.duration > Duration.zero;
  @override
  bool get isPlaying => player.state.playing;
  @override
  bool get isBuffering =>
      forcedBuffering ||
      _health.buffering(
        now: client.serverNow,
        position: positionSeconds,
        ready: isReady,
        playing: isPlaying,
        rawBuffering: player.state.buffering,
      );
  @override
  bool get keepsPlayingInBackground => true;
  @override
  double get positionSeconds => player.state.position.inMilliseconds / 1000;
  @override
  double get durationSeconds => player.state.duration.inMilliseconds / 1000;
  @override
  double get playbackRate => _baseRate;
  @override
  double get effectivePlaybackRate => player.state.rate;
  @override
  bool get wantsAutoPlay => true;
  @override
  Stream<PlaybackIntent> get userIntents => const Stream.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<void> recover() async {}
  @override
  Future<void> play() async {
    if (!forcedBuffering) await player.play();
  }

  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(double seconds) =>
      player.seek(Duration(milliseconds: (seconds * 1000).round()));
  @override
  Future<void> setPlaybackRate(double rate) async {
    _baseRate = rate;
    await player.setRate(rate);
  }

  @override
  Future<void> setEffectivePlaybackRate(double rate) => player.setRate(rate);
}
