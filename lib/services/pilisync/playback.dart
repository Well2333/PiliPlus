import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/playback.dart';
import 'package:PiliPlus/services/video_together/timeline.dart';

final class PiliSyncPlaybackSynchronizer {
  bool _initialized = false;
  bool? _localBuffering;
  final _buffers = <String, bool>{};
  int _controlRevision = -1;
  void reset() {
    _initialized = false;
    _localBuffering = null;
    _buffers.clear();
    _controlRevision = -1;
  }

  Future<bool> apply({
    required VideoTogetherPlayback playback,
    required VideoTogetherRoom room,
    required double Function() getServerNow,
    bool forceSeek = false,
    Set<String> blockedFields = const {},
    bool restartPlayback = false,
    bool Function()? isCurrent,
    void Function()? onRemoteCommand,
    void Function(String)? onFeedback,
    void Function(bool)? onAlignment,
  }) async {
    bool current() => isCurrent?.call() ?? true;
    Future<bool> action(Future<void> Function() run, String reason) async {
      if (!current()) return false;
      onRemoteCommand?.call();
      onFeedback?.call(reason);
      try {
        await run();
      } finally {
        onRemoteCommand?.call();
      }
      return current();
    }

    if (!current()) return false;
    if (!playback.isReady) {
      if (!await action(playback.prepare, '同步：正在准备视频') || !playback.isReady) {
        return false;
      }
    }
    final smooth = playback is TogetherIntentPlayback
        ? playback as TogetherIntentPlayback
        : null;
    final now = getServerNow();
    final rate = room.playbackRate;
    if (!blockedFields.contains('rate') &&
        (playback.playbackRate - rate).abs() > 0.01) {
      if (!await action(() => playback.setPlaybackRate(rate), '同步：调整播放倍速')) {
        return false;
      }
    }
    final samples = room.timelines.where(
      (s) =>
          s.memberId != room.ownMemberId && s.usable(now, room.controlRevision),
    );
    final remote = samples.map((s) => s.project(now)).toList();
    final positions = [
      ...remote,
      if (!playback.isBuffering) playback.positionSeconds,
    ];
    var target = TogetherTimelinePolicy.target(
      positions,
      room.targetPosition(now),
    );
    var loadingChanged =
        _localBuffering != null && _localBuffering != playback.isBuffering;
    _localBuffering = playback.isBuffering;
    for (final sample in room.timelines) {
      if (!sample.active ||
          sample.controlRevision < room.controlRevision ||
          now - sample.sampleTime > 3) {
        continue;
      }
      final before = _buffers[sample.memberId];
      if (before != null && before != sample.buffering) loadingChanged = true;
      _buffers[sample.memberId] = sample.buffering;
    }
    final newControl =
        _controlRevision >= 0 && room.controlRevision != _controlRevision;
    var hard =
        forceSeek ||
        newControl ||
        loadingChanged ||
        room.paused ||
        target.rewind;
    if (forceSeek || newControl || room.paused) {
      target = TogetherTimelineTarget(room.targetPosition(now));
    } else if (!_initialized) {
      target = TogetherTimelinePolicy.target(remote, room.targetPosition(now));
      hard = true;
    }
    final duration = room.duration > 0
        ? room.duration
        : playback.durationSeconds;
    final position = duration > 0
        ? target.position.clamp(0, duration).toDouble()
        : target.position;
    final ended = duration > 0 && position >= duration;
    if (!blockedFields.contains('transport')) {
      final shouldPlay = !room.paused && !ended;
      if (shouldPlay != playback.isPlaying) {
        if (!await action(
          shouldPlay ? playback.play : playback.pause,
          shouldPlay ? '同步：跟随播放' : '同步：跟随暂停',
        )) {
          return false;
        }
      }
    }
    final error = position - playback.positionSeconds;
    onAlignment?.call(error.abs() <= 0.5 && !playback.isBuffering);
    var multiplier = 1.0;
    if (!blockedFields.contains('position') && !playback.isBuffering) {
      if (hard && error.abs() > 0.05) {
        if (!await action(
          () => playback.seek(position),
          target.rewind
              ? '同步：偏差超过6秒，返回较慢端'
              : loadingChanged
              ? '同步：加载恢复，强制对齐'
              : '同步：对齐播放进度',
        )) {
          return false;
        }
      } else if (!hard && playback.isPlaying) {
        multiplier = TogetherTimelinePolicy.multiplier(error);
      }
    }
    final effective = playback.playbackRate * multiplier;
    if (multiplier > 1) {
      onFeedback?.call('同步：$multiplier倍速追赶');
    }
    if (smooth != null &&
        (smooth.effectivePlaybackRate - effective).abs() > 0.002) {
      if (!await action(
        () => smooth.setEffectivePlaybackRate(effective),
        multiplier > 1 ? '同步：$multiplier倍速追赶' : '同步：已追平，恢复正常速度',
      )) {
        return false;
      }
    }
    // A completed seek command can precede the decoder's position event.
    // A decoder still loading has not applied a forced position yet. Keep the
    // control barrier pending so recovery follows that cue instead of treating
    // its old position as a slow member that everyone should rewind to.
    if ((forceSeek || newControl || !_initialized) &&
        (playback.isBuffering ||
            (position - playback.positionSeconds).abs() >
                TogetherTimelinePolicy.tolerance ||
            playback.isPlaying != (!room.paused && !ended))) {
      return false;
    }
    if (current() && blockedFields.isEmpty) {
      _initialized = true;
      _controlRevision = room.controlRevision;
    }
    return current();
  }
}
