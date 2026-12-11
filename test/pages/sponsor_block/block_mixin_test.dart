import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:media_kit/media_kit.dart';

class TestPlayerStreams implements PlayerStream {
  final positions = StreamController<Duration>.broadcast(sync: true);
  final plays = StreamController<bool>.broadcast(sync: true);
  final buffers = StreamController<bool>.broadcast(sync: true);
  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<bool> get playing => plays.stream;
  @override
  Stream<bool> get buffering => buffers.stream;
  Future<void> close() async {
    await positions.close();
    await plays.close();
    await buffers.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestPlayer implements Player {
  @override
  final state = PlayerState(volume: 80, position: const Duration(seconds: 2));
  @override
  final TestPlayerStreams stream = TestPlayerStreams();
  final seeks = <Duration>[];
  final volumes = <double>[];
  @override
  Future<void> seek(Duration position, {bool synchronized = true}) async =>
      seeks.add(position);
  @override
  Future<void> setVolume(double volume, {bool synchronized = true}) async {
    volumes.add(volume);
    state.volume = volume;
  }

  void position(int ms) {
    state.position = Duration(milliseconds: ms);
    stream.positions.add(state.position);
  }

  void playing(bool value) {
    state.playing = value;
    stream.plays.add(value);
  }

  void buffering(bool value) {
    state.buffering = value;
    stream.buffers.add(value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestBlockController extends GetxController
    with BlockConfigMixin, BlockMixin {
  @override
  final TestPlayer player = TestPlayer();
  final requests = StreamController<Duration>.broadcast(sync: true);
  @override
  Stream<Duration> get blockSeekRequests => requests.stream;
  @override
  BlockConfigMixin get blockConfig => this;
  @override
  bool get autoPlay => true;
  @override
  bool get preInitPlayer => true;
  @override
  bool get isUgc => true;
  @override
  int get timeLength => 10000;
  @override
  int get currPosInMilliseconds => player.state.position.inMilliseconds;
  @override
  Future<void> seekTo(Duration duration) {
    requests.add(duration);
    return player.seek(duration);
  }

  Future<void> close() async {
    onClose();
    await requests.close();
    await player.stream.close();
  }
}

SegmentItemModel item(String action, {int start = 1000, int end = 5000}) =>
    SegmentItemModel(
      category: 'sponsor',
      actionType: action,
      segment: [start, end],
      uuid: action,
      videoDuration: 10000,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late TestBlockController controller;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'piliplus-block-lifecycle-',
    );
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('block-lifecycle');
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.enableSponsorBlock: true,
      SettingBoxKey.blockToast: false,
      SettingBoxKey.blockTrack: false,
      SettingBoxKey.blockLimit: 0.0,
    });
    controller = TestBlockController();
  });
  tearDown(() => controller.close());
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('paused/buffering player waits; actual seek acknowledgement and manual rewind avoid repeated skipping', () async {
    controller.handleSBData([item('skip')]);
    expect(controller.player.seeks, isEmpty);
    controller.player.buffering(true);
    controller.player.playing(true);
    expect(controller.player.seeks, isEmpty);
    controller.player.buffering(false);
    await Future<void>.delayed(Duration.zero);
    expect(controller.player.seeks, [const Duration(seconds: 5)]);
    controller.player.position(2000);
    expect(
      controller.player.seeks.length,
      1,
      reason: 'Accepted command is not yet applied',
    );
    controller.player.position(5000);
    await controller.seekTo(const Duration(seconds: 2));
    controller.player.position(2000);
    expect(controller.player.seeks.length, 2);
    expect(
      controller.listData.length,
      1,
      reason: 'User may replay the marked interval',
    );
  });

  test(
    'mute restores on exit and reset preserves a newer user volume',
    () async {
      controller.player.state.playing = true;
      controller.handleSBData([item('mute')]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.player.state.volume, 0);
      controller.player.position(6000);
      await Future<void>.delayed(Duration.zero);
      expect(controller.player.state.volume, 80);
      controller.resetBlock();
      controller.handleSBData([item('mute')]);
      controller.player.position(2000);
      await Future<void>.delayed(Duration.zero);
      expect(controller.player.state.volume, 0);
      controller.player.state.volume = 30;
      controller.player.position(2500);
      controller.resetBlock();
      await Future<void>.delayed(Duration.zero);
      expect(controller.player.state.volume, 30);
    },
  );

  test('manual prompts follow interval lifetime; full labels and points never trigger automatic seeks', () async {
    controller.player.state.playing = true;
    controller.handleSBData([
      item('poi', start: 7000, end: 7000),
      item('full', start: 0, end: 0),
    ]);
    expect(controller.player.seeks, isEmpty);
    expect(controller.listData.length, 1);
    controller.player.position(4500);
    expect(controller.listData.length, 1);
    controller.player.position(7500);
    expect(controller.listData, isEmpty);
    controller.resetBlock();
    controller.player.position(2000);
    expect(controller.listData, isEmpty);
    expect(controller.segmentProgressList, isEmpty);
  });
}
