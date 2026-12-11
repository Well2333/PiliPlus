import 'support/timeline_peer.dart';

import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';

import 'package:PiliPlus/main.dart' as app;
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/play_pause_btn.dart';
import 'package:PiliPlus/pages/video_together/settings_view.dart';
import 'package:PiliPlus/services/pilisync/client.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/preferences.dart';
import 'package:PiliPlus/services/video_together/session.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('actual application joins and follows through its player', (
    tester,
  ) async {
    if (Platform.environment['PILIPLUS_DATA_DIR']?.isNotEmpty != true) {
      fail('An isolated PILIPLUS_DATA_DIR is required for this test.');
    }
    const server = String.fromEnvironment(
      'PILISYNC_TEST_SERVER',
      defaultValue: 'http://127.0.0.1:8787',
    );
    const bvid = String.fromEnvironment(
      'PILISYNC_TEST_BVID',
      defaultValue: 'BV1fK4y1t7hj',
    );
    const peerServer = String.fromEnvironment(
      'PILISYNC_TEST_PEER_SERVER',
      defaultValue: server,
    );
    final session = VideoTogetherSession.instance;
    final roomName = 'app-e2e-${DateTime.now().microsecondsSinceEpoch}';
    VideoTogetherRoom? peerRoom;
    final peerErrors = <String>[];
    TimelinePeer? diagnosticPeer;
    final peer = PiliSyncClient(
      server: peerServer,
      onRoom: (_, room) => peerRoom = room,
      onError: (error) {
        peerErrors.add(error);
        // ignore: avoid_print
        print('[PiliSync peer error] $error');
      },
      onTextMessage: (_, _) {},
      onDisconnected: () {
        // ignore: avoid_print
        print('[PiliSync peer] transport disconnected');
      },
    );
    Future<void> until(
      bool Function() condition,
      String stage, {
      Duration timeout = const Duration(seconds: 20),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail(
            '$stage timed out. Session: ${session.errorMessage.value}; '
            'player: ${PlPlayerController.instance?.dataStatus.value}; '
            'main=${PlPlayerController.instance?.positionInMilliseconds},'
            'rate=${PlPlayerController.instance?.videoPlayerController?.state.rate}; '
            'peer=${diagnosticPeer?.positionSeconds},rate=${diagnosticPeer?.effectivePlaybackRate},'
            'errors=${diagnosticPeer?.errors}; '
            'timelines=${session.room.value?.timelines.map((s) => '${s.position}/${s.rate}/${s.ready}/${s.buffering}/${s.controlRevision}').toList()}',
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      final exception = tester.takeException();
      if (exception != null) throw exception;
      // ignore: avoid_print
      print('[PiliSync app] $stage');
    }

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Future<void> tap(Finder target) async {
      if (target.evaluate().isEmpty) {
        final settings = find.byType(VideoTogetherSettingsPage);
        final scrollable = settings.evaluate().isNotEmpty
            ? find
                  .descendant(of: settings, matching: find.byType(Scrollable))
                  .first
            : find.byType(Scrollable).hitTestable().last;
        await tester.scrollUntilVisible(
          target,
          350,
          scrollable: scrollable,
          maxScrolls: 15,
        );
      }
      await tester.ensureVisible(target);
      await until(
        () => target.hitTestable().evaluate().isNotEmpty,
        'control ready for input',
      );
      await tester.tap(target);
      await tester.pump(const Duration(milliseconds: 350));
    }

    addTearDown(() async {
      await peer.disconnect();
      await session.leave();
    });
    await app.startApplication(
      initializeBinding: false,
      enableErrorReporting: false,
    );
    final nativePeer = TimelinePeer(peer, () => peerRoom);
    diagnosticPeer = nativePeer;
    addTearDown(nativePeer.dispose);
    await until(
      () => find.text('我的').evaluate().isNotEmpty,
      'application boot',
    );
    await tap(find.text('我的').last);
    await until(() => find.byTooltip('一起看').evaluate().isNotEmpty, 'mine page');
    await tap(find.byTooltip('一起看'));
    await until(() => field('房间名').evaluate().isNotEmpty, 'room form');
    await tap(find.byTooltip('一起看设置'));
    await tap(find.text('同步模式'));
    await tap(find.text('同频（PiliSync）'));
    await tester.enterText(field('服务器地址'), server);
    await tap(find.text('测试连接'));
    await until(
      () => find.text('服务器连接成功').evaluate().isNotEmpty,
      'HTTPS connection test',
    );
    await tap(find.text('保存设置'));
    await until(() => field('房间名').evaluate().isNotEmpty, 'settings saved');
    expect(VideoTogetherPreferences.mode, TogetherMode.piliSync);
    expect(VideoTogetherPreferences.piliSyncServer, server);
    await tester.enterText(field('房间名'), roomName);
    await tap(find.text('创建房间'));
    await until(
      () =>
          session.connectionState.value ==
          VideoTogetherConnectionState.connected,
      'room creation',
    );
    expect(find.text('同频 · 房间成员'), findsOneWidget);
    await peer.connect();
    await peer.enterRoom(
      roomName: roomName,
      password: '',
      nickname: 'integration-peer',
      create: false,
    );
    await until(() => session.room.value?.memberCount == 2, 'second member');
    peer.sendTextMessage(
      sender: 'integration-peer',
      text: 'app-integration-message',
    );
    await until(
      () => find.text('app-integration-message').evaluate().isNotEmpty,
      'room message',
    );
    await peer.publish('setMedia', {
      'media': {
        'url': 'https://www.bilibili.com/video/$bvid',
        'title': 'PiliSync application verification',
      },
      'playing': false,
      'positionMs': 0,
      'rate': 1,
    });
    await until(
      () => find.text('房间已切换视频').evaluate().isNotEmpty,
      'video change confirmation',
    );
    await tap(find.text('取消'));
    await tester.pump(const Duration(seconds: 1));
    expect(Get.currentRoute, '/videoTogether');
    await tap(find.text('打开房间视频'));
    await until(() => Get.currentRoute == '/videoV', 'manual video navigation');
    session.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await peer.publish('play', {});
    await until(
      () => PlPlayerController.instance?.dataStatus.value == DataStatus.loaded,
      'actual media ready',
      timeout: const Duration(seconds: 45),
    );
    final player = PlPlayerController.instance!;
    await until(
      () => player.videoPlayerController?.state.playing == true,
      'peer play reaches actual player while desktop is unfocused',
    );
    await nativePeer.open(player.videoPlayerController!.current.last);
    await until(
      () => nativePeer.isPlaying && nativePeer.isReady,
      'second independent decoder starts',
    );
    double gap() =>
        (player.positionInMilliseconds / 1000 - nativePeer.positionSeconds)
            .abs();
    await until(() => gap() <= 0.5, 'two native players initially aligned');
    await until(
      () =>
          peer.appliedRevision == peer.revision &&
          session.room.value!.timelines
                  .where(
                    (s) =>
                        s.active &&
                        s.ready &&
                        !s.buffering &&
                        s.controlRevision ==
                            session.room.value!.controlRevision,
                  )
                  .length ==
              2,
      'both decoders finish and report their initial control barriers',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await nativePeer.injectDrift(player.positionInMilliseconds / 1000 + 2);
    await until(
      () => player.videoPlayerController!.state.rate > 1,
      'slow actual player accelerates to catch up',
    );
    await until(
      () => gap() <= 0.5 && player.videoPlayerController!.state.rate == 1,
      'two native players converge within 0.5 seconds',
      timeout: const Duration(seconds: 25),
    );
    var maximumStableGap = 0.0;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      final value = gap();
      if (value > maximumStableGap) maximumStableGap = value;
    }
    expect(maximumStableGap, lessThanOrEqualTo(0.5));
    // ignore: avoid_print
    print('[PiliSync app] five-second maximum stable gap: $maximumStableGap');
    await nativePeer.injectDrift(player.positionInMilliseconds / 1000 + 4);
    await until(
      () => player.videoPlayerController!.state.rate == 3,
      'four-second actual drift uses three-times catch-up',
    );
    await until(
      () => gap() <= 0.5 && player.videoPlayerController!.state.rate == 1,
      'three-times catch-up converges',
      timeout: const Duration(seconds: 25),
    );
    final beforeLargeDrift = player.positionInMilliseconds / 1000;
    await nativePeer.injectDrift(beforeLargeDrift + 8);
    await until(
      () => gap() <= 0.5,
      'fast actual player rewinds after over six seconds drift',
    );
    expect(
      player.positionInMilliseconds / 1000,
      lessThan(beforeLargeDrift + 5),
    );
    await nativePeer.buffer(true);
    await tester.pump(const Duration(seconds: 1));
    expect(player.videoPlayerController!.state.playing, true);
    await until(
      () => session.networkWarning.value?.contains('integration-peer') == true,
      'all-member warning for prolonged loading',
      timeout: const Duration(seconds: 15),
    );
    expect(find.textContaining('同步播放可能受到影响'), findsWidgets);
    final bufferedSeekTarget = (player.positionInMilliseconds / 1000 + 4)
        .clamp(1, player.durationInMilliseconds / 1000 - 2)
        .toDouble();
    final revisionBeforeBufferedSeek = peer.revision;
    await player.seekTo(
      Duration(milliseconds: (bufferedSeekTarget * 1000).round()),
      isSeek: false,
      userInitiated: true,
    );
    await until(
      () => peer.revision > revisionBeforeBufferedSeek,
      'explicit seek reaches a member that is still buffering',
    );
    await tester.pump(const Duration(seconds: 1));
    expect(peer.appliedRevision, lessThan(peer.revision));
    await nativePeer.buffer(false);
    await until(
      () =>
          gap() <= 0.5 &&
          nativePeer.isPlaying &&
          nativePeer.positionSeconds >= bufferedSeekTarget - 0.5,
      'buffer recovery forces alignment',
      timeout: const Duration(seconds: 15),
    );
    expect(
      player.positionInMilliseconds / 1000,
      greaterThanOrEqualTo(bufferedSeekTarget - 0.5),
    );
    await peer.suspend();
    await until(
      () =>
          session.networkWarning.value?.contains('integration-peer同步连接已中断') ==
          true,
      'unexpected peer disconnect warns the remaining actual client',
    );
    await peer.reconnectRoom();
    await until(
      () => session.room.value?.memberCount == 2 && gap() <= 0.5,
      'peer identity and timeline recover after disconnect',
    );
    final firstPosition = player.positionInMilliseconds;
    await until(
      () => player.positionInMilliseconds > firstPosition + 1000,
      'actual media advances',
    );
    await peer.publish('pause', {});
    await until(
      () => player.videoPlayerController?.state.playing == false,
      'peer pause reaches actual player',
    );
    player.controls = true;
    await until(
      () => find.byType(PlayOrPauseButton).hitTestable().evaluate().isNotEmpty,
      'play controls visible',
    );
    await tap(find.byType(PlayOrPauseButton).hitTestable().first);
    await until(() => peerRoom?.paused == false, 'local play reaches peer');
    player.controls = true;
    await until(
      () => find.byType(PlayOrPauseButton).hitTestable().evaluate().isNotEmpty,
      'pause controls visible',
    );
    await tap(find.byType(PlayOrPauseButton).hitTestable().first);
    await until(() => peerRoom?.paused == true, 'local pause reaches peer');
    await player.seekTo(
      const Duration(seconds: 8),
      isSeek: false,
      userInitiated: true,
    );
    await until(
      () => (peerRoom?.currentTime ?? 0) >= 7,
      'local seek reaches peer',
    );
    await tester.pump(const Duration(seconds: 4));
    expect(player.positionInMilliseconds, closeTo(8000, 500));
    await player.setPlaybackSpeed(1.5, userInitiated: true);
    await until(
      () => peerRoom?.playbackRate == 1.5,
      'local rate reaches peer',
    );
    await peer.publish('setRate', {'rate': 1});
    await until(() => player.playbackSpeed == 1, 'peer rate reaches player');
    final nextRate = player.speedList.where((rate) => rate > 1).first;
    await tester.sendKeyEvent(LogicalKeyboardKey.period);
    await until(
      () => peerRoom?.playbackRate == nextRate,
      'keyboard step speed reaches peer',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await until(
      () => peerRoom?.playbackRate == 1,
      'keyboard step speed reset reaches peer',
    );
    await GStorage.setting.put(
      VideoTogetherPreferences.piliTransportKey,
      false,
    );
    session.refreshPreferences();
    await peer.publish('play', {});
    await until(
      () => player.videoPlayerController!.state.playing,
      'legacy false preference cannot disable mandatory synchronization',
    );
    unawaited(Get.toNamed<void>('/videoTogether'));
    await until(
      () => find.text('离开房间').evaluate().isNotEmpty,
      'room page over playing video',
    );
    Get.back<void>();
    await until(
      () =>
          Get.currentRoute == '/videoV' &&
          player.videoPlayerController!.state.playing,
      'return keeps mandatory synchronization',
    );
    await peer.publish('pause', {});
    await until(
      () => !player.videoPlayerController!.state.playing,
      'pause before recovery',
    );
    session.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await peer.publish('seek', {'positionMs': 15000});
    session.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await until(
      () =>
          session.connectionState.value ==
              VideoTogetherConnectionState.connected &&
          (player.positionInMilliseconds - 15000).abs() < 1200,
      'latest progress restored after lifecycle reconnect',
      timeout: const Duration(seconds: 45),
    );
    const faultControl = String.fromEnvironment('PILISYNC_TEST_FAULT_CONTROL');
    if (faultControl.isNotEmpty) {
      final control = Uri.parse(faultControl);
      expect(control.host, '127.0.0.1');
      final http = HttpClient();
      try {
        final response = await (await http.postUrl(control)).close();
        expect(response.statusCode, 200);
        await response.drain<void>();
      } finally {
        http.close(force: true);
      }
      await peer.publish('seek', {'positionMs': 18000});
      await until(
        () =>
            session.connectionState.value ==
                VideoTogetherConnectionState.connected &&
            (player.positionInMilliseconds - 18000).abs() < 1200,
        'latest progress restored after actual socket interruption',
        timeout: const Duration(seconds: 45),
      );
    }
    final exitedUrl = peerRoom!.url;
    Get.back<void>();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('房间已切换视频'), findsNothing);
    expect(peerRoom!.url, exitedUrl);
    expect(Get.currentRoute, isNot('/videoV'));
    await session.openCurrentRoomVideo();
    await until(
      () =>
          Get.currentRoute == '/videoV' &&
          PlPlayerController.instance?.dataStatus.value == DataStatus.loaded,
      'explicit room video reopen after dismissal',
      timeout: const Duration(seconds: 45),
    );
    await nativePeer.open(
      PlPlayerController.instance!.videoPlayerController!.current.last,
    );
    unawaited(Get.toNamed<void>('/videoTogether'));
    await until(
      () => find.text('离开房间').evaluate().isNotEmpty,
      'leave room form',
    );
    await tap(find.text('离开房间'));
    await until(
      () => !session.inRoom && field('房间名').evaluate().isNotEmpty,
      'room leave',
    );
    await tester.enterText(field('房间名'), roomName);
    await tap(find.text('加入房间'));
    await until(
      () =>
          session.connectionState.value ==
              VideoTogetherConnectionState.connected &&
          session.room.value?.memberCount == 2,
      'join existing room through application',
    );
    const multiPartBvid = 'BV17x411w7KC';
    expect(
      await PiliScheme.routePushFromUrl(
        'https://www.bilibili.com/video/$multiPartBvid',
        selfHandle: true,
      ),
      true,
    );
    await until(
      () => peerRoom?.url.contains(multiPartBvid) == true,
      'local video navigation publishes new media',
    );
    await peer.publish('play', {});
    await until(
      () =>
          PlPlayerController.instance?.dataStatus.value == DataStatus.loaded &&
          PlPlayerController.instance?.videoPlayerController?.state.playing ==
              true,
      'actual playback after local video change',
      timeout: const Duration(seconds: 45),
    );
    await nativePeer.open(
      PlPlayerController.instance!.videoPlayerController!.current.last,
    );
    final firstPartPlayer = PlPlayerController.instance!;
    final firstCid = firstPartPlayer.cid;
    await peer.publish('setMedia', {
      'media': {
        'url': 'https://www.bilibili.com/video/$multiPartBvid?p=2',
        'title': 'PiliSync part change verification',
      },
      'playing': true,
      'positionMs': 0,
      'rate': 1,
    });
    await until(
      () => find.text('房间已切换视频').evaluate().isNotEmpty,
      'remote part confirmation',
    );
    await tap(find.text('立即进入'));
    await until(
      () =>
          session.media?.url.contains('p=2') == true &&
          PlPlayerController.instance?.cid != firstCid &&
          PlPlayerController.instance?.dataStatus.value == DataStatus.loaded &&
          PlPlayerController.instance?.videoPlayerController?.state.playing ==
              true,
      'actual playback after remote part change',
      timeout: const Duration(seconds: 45),
    );
    await nativePeer.open(
      PlPlayerController.instance!.videoPlayerController!.current.last,
    );
    final lastPlayer = PlPlayerController.instance!;
    final lastPosition = lastPlayer.positionInMilliseconds;
    await until(
      () => lastPlayer.positionInMilliseconds > lastPosition + 1000,
      'new part media advances',
    );
    await until(
      () =>
          session.room.value!.timelines
              .where((s) => s.active && s.ready)
              .length ==
          2,
      'both actual timelines stay active after part replacement',
    );
    final stableMediaEpoch = peerRoom!.mediaEpoch;
    await tester.pump(const Duration(seconds: 3));
    expect(peerRoom!.mediaEpoch, stableMediaEpoch);
    expect(find.text('房间已切换视频'), findsNothing);
    expect(nativePeer.errors, isEmpty);
    expect(peerErrors, isEmpty);
    await nativePeer.dispose();
    expect(session.errorMessage.value, isNull);
    await session.leave();
    Get.until((route) => route.isFirst);
    await tester.pump(const Duration(seconds: 1));
    expect(session.syncNotice.value, isNull);
    await PiliScheme.routePushFromUrl(
      'https://www.bilibili.com/video/$bvid',
      selfHandle: true,
    );
    await until(
      () => PlPlayerController.instance?.dataStatus.value == DataStatus.loaded,
      'ordinary media ready after leaving synchronization',
      timeout: const Duration(seconds: 45),
    );
    final ordinaryPlayer = PlPlayerController.instance!;
    final cover = find
        .ancestor(
          of: find.byType(NetworkImgLayer),
          matching: find.byWidgetPredicate(
            (w) =>
                w is GestureDetector &&
                w.behavior == HitTestBehavior.opaque &&
                w.onTap != null &&
                w.child is Obx,
          ),
        )
        .hitTestable();
    await until(
      () => cover.evaluate().isNotEmpty,
      'ordinary video cover ready for manual play',
    );
    await tap(cover.first);
    await until(
      () => ordinaryPlayer.videoPlayerController?.state.playing == true,
      'ordinary manual play starts its decoder',
    );
    final ordinaryPosition = ordinaryPlayer.positionInMilliseconds;
    await until(
      () => ordinaryPlayer.positionInMilliseconds > ordinaryPosition + 500,
      'ordinary playback advances after pressing play',
    );
    await ordinaryPlayer.seekTo(
      const Duration(seconds: 4),
      isSeek: false,
      userInitiated: true,
    );
    await until(
      () => (ordinaryPlayer.positionInMilliseconds - 4000).abs() < 500,
      'ordinary player seek works without a room',
    );
    expect(session.inRoom, false);
    expect(session.syncNotice.value, isNull);
    Get.until((route) => route.isFirst);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    binding.imageCache
      ..clear()
      ..clearLiveImages();
    await tester.pump(const Duration(milliseconds: 500));
  });
}
