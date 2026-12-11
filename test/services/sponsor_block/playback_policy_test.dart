import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/services/sponsor_block/playback_policy.dart';
import 'package:flutter_test/flutter_test.dart';

SegmentModel mark(
  int start,
  int end, {
  ActionType action = ActionType.skip,
  SkipType policy = SkipType.skipOnce,
}) => SegmentModel(
  uuid: '$start-$end-$action',
  segmentType: SegmentType.sponsor,
  segment: (start, end),
  skipType: policy,
  actionType: action,
);
SegmentPlaybackPlan at(
  SegmentPlaybackPolicy engine,
  List<SegmentModel> items,
  int time, {
  bool playing = true,
  bool buffering = false,
}) => engine.evaluate(
  items,
  position: time,
  playing: playing,
  buffering: buffering,
);

void main() {
  test(
    'pause and buffering do not start skips; resume re-evaluates immediately',
    () {
      final engine = SegmentPlaybackPolicy(), items = [mark(1000, 5000)];
      expect(at(engine, items, 2000, playing: false).seek, isNull);
      expect(at(engine, items, 2000, buffering: true).seek, isNull);
      expect(at(engine, items, 2000).seek, 5000);
    },
  );
  test(
    'overlapping and adjacent skips form one jump without swallowing a gap',
    () {
      final engine = SegmentPlaybackPolicy();
      final items = [
        mark(1000, 3000),
        mark(2000, 4000),
        mark(4000, 6000),
        mark(7000, 8000),
      ];
      final plan = at(engine, items, 1500);
      expect(plan.seek, 6000);
      expect(plan.skipped.length, 3);
    },
  );
  test(
    'seek acceptance alone cannot acknowledge a skip or create a seek loop',
    () {
      final engine = SegmentPlaybackPolicy(), items = [mark(1000, 1800)];
      final plan = at(engine, items, 1700);
      engine.beginSeek(plan.seek!, plan.skipped);
      expect(at(engine, items, 1700).confirmed, isEmpty);
      expect(at(engine, items, 1700).seek, isNull);
      expect(at(engine, items, 1800, buffering: true).confirmed, isEmpty);
      expect(at(engine, items, 1800).confirmed, items);
      expect(
        at(engine, items, 1200).seek,
        isNull,
        reason: 'skipOnce remains completed',
      );
    },
  );
  test('seeking back protects the visit and overlapping segments; next natural visit works', () {
    final engine = SegmentPlaybackPolicy();
    final a = mark(1000, 5000, policy: SkipType.alwaysSkip),
        b = mark(3000, 7000, policy: SkipType.alwaysSkip);
    final items = [a, b];
    at(engine, items, 8000);
    engine.userSeek(2000, items, skipOnSeek: false);
    expect(at(engine, items, 2000).seek, isNull);
    expect(at(engine, items, 4000).seek, isNull);
    expect(at(engine, items, 5500).seek, 7000);
    engine.reset();
    at(engine, items, 8000);
    engine.userSeek(2000, items, skipOnSeek: true);
    expect(at(engine, items, 2000).seek, 7000);
  });
  test('manual prompts remain through the range and dismissal lasts only this visit', () {
    final engine = SegmentPlaybackPolicy(),
        items = [mark(1000, 5000, policy: SkipType.skipManually)];
    expect(at(engine, items, 2000).prompts, items);
    expect(at(engine, items, 4000).prompts, items);
    engine.dismiss(items.single);
    expect(at(engine, items, 4500).prompts, isEmpty);
    at(engine, items, 6000);
    expect(at(engine, items, 2000).prompts, items);
  });
  test('mute and full/point actions never become automatic seeks', () {
    final engine = SegmentPlaybackPolicy();
    final mute = mark(1000, 4000, action: ActionType.mute);
    final full = mark(0, 9000, action: ActionType.full);
    final point = mark(5000, 5000, action: ActionType.poi);
    final plan = at(engine, [mute, full, point], 2000);
    expect(plan.seek, isNull);
    expect(plan.mute, [mute]);
    expect(plan.prompts, [point]);
    engine.confirmMute([mute]);
    expect(at(engine, [mute], 3000).mute, [mute]);
    at(engine, [mute], 4500);
    expect(at(engine, [mute], 2000).mute, isEmpty);
  });
  test('mute ownership waits for native application and restores the original volume', () {
    final state = SegmentMuteState();
    expect(state.update(current: 80, active: true, canStart: false), isNull);
    expect(state.owned, false);
    expect(state.update(current: 80, active: true, canStart: true), 0);
    expect(state.update(current: 80, active: true, canStart: true), isNull);
    expect(state.owned, true, reason: 'Command still awaits native state');
    expect(state.update(current: 0, active: true, canStart: false), isNull);
    expect(state.update(current: 0, active: false, canStart: true), 80);
    expect(state.owned, false);
  });
  test('an owned mute survives a pending plugin seek until the native position leaves its range', () {
    final engine = SegmentPlaybackPolicy();
    final mute = mark(1000, 4000, action: ActionType.mute);
    final skip = mark(2000, 3000);
    at(engine, [mute, skip], 2000);
    engine.confirmMute([mute]);
    engine.beginSeek(3000, [skip]);
    expect(at(engine, [mute, skip], 2000).mute, [mute]);
    expect(at(engine, [mute, skip], 3000).mute, [mute]);
    expect(at(engine, [mute, skip], 4500).mute, isEmpty);
  });
  test(
    'newer user volume is preserved and a pending seek eventually releases',
    () {
      final state = SegmentMuteState();
      state.update(current: 80, active: true, canStart: true);
      state.update(current: 0, active: true, canStart: true);
      expect(state.update(current: 30, active: true, canStart: true), isNull);
      expect(state.owned, false);
      expect(state.update(current: 30, active: false, canStart: true), isNull);
      var now = 0;
      final engine = SegmentPlaybackPolicy(clock: () => now),
          items = [mark(0, 3000)];
      final plan = at(engine, items, 1000);
      engine.beginSeek(plan.seek!, plan.skipped);
      now = 6000;
      expect(at(engine, items, 1000).seek, 3000);
    },
  );
}
