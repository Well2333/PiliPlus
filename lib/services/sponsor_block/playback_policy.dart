import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';

/// Native playback counterpart of plugin skipRules visits/playback/overlap.
/// Reference: BilibiliSponsorBlock/plugin dd3a5544, GPL-3.0.
class SegmentPlaybackPlan {
  const SegmentPlaybackPlan({
    this.seek,
    this.skipped = const [],
    this.mute = const [],
    this.prompts = const [],
    this.confirmed = const [],
  });
  final int? seek;
  final List<SegmentModel> skipped;
  final List<SegmentModel> mute;
  final List<SegmentModel> prompts;
  final List<SegmentModel> confirmed;
}

class SegmentPlaybackPolicy {
  SegmentPlaybackPolicy({int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);
  final int Function() _clock;
  final _inside = <SegmentModel>{};
  final _review = <SegmentModel>{};
  final _dismissed = <SegmentModel>{};
  final _completed = <SegmentModel>{};
  final _manualMute = <SegmentModel>{};
  int? _pendingTarget;
  int _pendingUntil = 0;
  List<SegmentModel> _pendingSegments = const [];
  int? _positionBeforeSeek;
  int? _lastPosition;

  void reset() {
    _inside.clear();
    _review.clear();
    _dismissed.clear();
    _completed.clear();
    _manualMute.clear();
    _pendingTarget = null;
    _pendingSegments = const [];
    _positionBeforeSeek = null;
    _lastPosition = null;
  }

  void userSeek(
    int target,
    List<SegmentModel> segments, {
    required bool skipOnSeek,
  }) {
    _pendingTarget = target;
    _pendingUntil = _clock() + 5000;
    _pendingSegments = const [];
    _positionBeforeSeek = _lastPosition;
    _inside.clear();
    _review.clear();
    _dismissed.clear();
    _manualMute.clear();
    for (final item in segments.where(
      (item) => item.segment.contains(target),
    )) {
      _inside.add(item);
      if (!skipOnSeek) _review.add(item);
    }
  }

  void beginSeek(int target, List<SegmentModel> segments) {
    _pendingTarget = target;
    _pendingUntil = _clock() + 5000;
    _pendingSegments = segments;
    _positionBeforeSeek = _lastPosition;
  }

  void cancelSeek() {
    _pendingTarget = null;
    _pendingSegments = const [];
  }

  void dismiss(SegmentModel item) {
    _dismissed.add(item);
    _manualMute.remove(item);
  }

  void toggleMute(SegmentModel item) {
    if (_manualMute.remove(item)) {
      _review.add(item);
    } else {
      _manualMute.add(item);
      _review.remove(item);
      _dismissed.remove(item);
    }
  }

  void releaseMute(List<SegmentModel> items) {
    _review.addAll(items);
    _manualMute.removeAll(items);
  }

  void confirmMute(List<SegmentModel> items) {
    _completed.addAll(items);
    _manualMute.addAll(items);
  }

  SegmentPlaybackPlan evaluate(
    List<SegmentModel> segments, {
    required int position,
    required bool playing,
    required bool buffering,
  }) {
    var confirmed = <SegmentModel>[];
    final moved =
        _positionBeforeSeek == null ||
        position != _positionBeforeSeek ||
        position == _pendingTarget;
    _lastPosition = position;
    if (_pendingTarget case final target?) {
      if (!buffering && moved && (position - target).abs() <= 250) {
        confirmed = _pendingSegments;
        _completed.addAll(confirmed);
        cancelSeek();
      } else if (_clock() >= _pendingUntil) {
        cancelSeek();
      } else {
        return SegmentPlaybackPlan(
          mute: _manualMute
              .where((item) => item.segment.contains(position))
              .toList(),
        );
      }
    }
    final active = segments
        .where((item) => item.segment.contains(position))
        .toSet();
    for (final left in _inside.difference(active)) {
      _review.remove(left);
      _dismissed.remove(left);
      _manualMute.remove(left);
    }
    _inside
      ..clear()
      ..addAll(active);
    bool available(SegmentModel item) =>
        !_dismissed.contains(item) &&
        item.skipType != SkipType.disable &&
        item.skipType != SkipType.showOnly;
    bool protected(SegmentModel item) => _review.any(
      (review) =>
          review.actionType == item.actionType &&
          review.segment.$1 < item.segment.$2 &&
          item.segment.$1 < review.segment.$2,
    );
    bool automatic(SegmentModel item) =>
        available(item) &&
        !protected(item) &&
        (item.skipType == SkipType.alwaysSkip ||
            (item.skipType == SkipType.skipOnce && !_completed.contains(item)));
    final mutes = active
        .where(
          (item) =>
              item.actionType == ActionType.mute &&
              (automatic(item) || _manualMute.contains(item)),
        )
        .toList();
    final prompts = segments.where((item) {
      if (!available(item) || item.actionType == ActionType.full) return false;
      if (item.actionType == ActionType.poi) {
        return position < item.segment.$1 && !_dismissed.contains(item);
      }
      return active.contains(item) &&
          !automatic(item) &&
          !_manualMute.contains(item);
    }).toList();
    if (!playing || buffering) {
      return SegmentPlaybackPlan(
        mute: mutes,
        prompts: prompts,
        confirmed: confirmed,
      );
    }
    final skips = active
        .where((item) => item.actionType == ActionType.skip && automatic(item))
        .toList();
    if (skips.isEmpty) {
      return SegmentPlaybackPlan(
        mute: mutes,
        prompts: prompts,
        confirmed: confirmed,
      );
    }
    var target = skips
        .map((item) => item.segment.$2)
        .reduce((a, b) => a > b ? a : b);
    bool changed;
    do {
      changed = false;
      for (final item in segments) {
        if (item.actionType != ActionType.skip ||
            !automatic(item) ||
            item.segment.$1 > target ||
            item.segment.$2 <= position ||
            skips.contains(item)) {
          continue;
        }
        skips.add(item);
        if (item.segment.$2 > target) {
          target = item.segment.$2;
          changed = true;
        }
      }
    } while (changed);
    return SegmentPlaybackPlan(
      seek: target,
      skipped: skips,
      mute: mutes,
      prompts: prompts,
      confirmed: confirmed,
    );
  }
}

/// Restore only a volume value still owned by the plugin, not a newer user value.
class SegmentMuteState {
  double? original;
  bool applied = false;
  bool get owned => original != null;
  void clear() {
    original = null;
    applied = false;
  }

  double? update({
    required double current,
    required bool active,
    required bool canStart,
  }) {
    if (owned && current == 0) applied = true;
    if (owned && current != 0 && (applied || current != original)) {
      clear();
      return null;
    }
    if (active && canStart && !owned) {
      original = current;
      applied = current == 0;
      return current == 0 ? null : 0;
    }
    if (!active && owned && applied) {
      final restore = original;
      clear();
      return current == 0 ? restore : null;
    }
    return null;
  }
}
