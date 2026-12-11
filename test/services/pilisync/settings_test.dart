import 'dart:io';

import 'package:PiliPlus/pages/video_together/settings_view.dart';
import 'package:PiliPlus/services/video_together/preferences.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('pilisync-settings-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    await GStorage.setting.putAll({
      VideoTogetherPreferences.modeKey: 'piliSync',
      VideoTogetherPreferences.piliSyncServerKey: 'http://127.0.0.1:8787',
    });
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });
  testWidgets('mandatory synchronization ignores old optional policies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      GetMaterialApp(
        builder: FlutterSmartDialog.init(),
        home: const VideoTogetherSettingsPage(showAppBar: false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('跟随播放与暂停'), findsNothing);
    expect(find.text('跟随播放进度'), findsNothing);
    expect(find.text('发布本机操作'), findsNothing);
    await tester.runAsync(
      () => GStorage.setting.putAll({
        VideoTogetherPreferences.piliTransportKey: false,
        VideoTogetherPreferences.syncPlaybackRateKey: false,
        VideoTogetherPreferences.waitForLoadingKey: true,
      }),
    );
    expect(VideoTogetherPreferences.syncPlaybackRate, true);
    expect(VideoTogetherPreferences.waitForLoading, false);
    await tester.ensureVisible(find.text('保存设置'));
    await tester.runAsync(() async {
      await tester.tap(find.text('保存设置'));
      await GStorage.setting.flush();
    });
    await tester.pump(const Duration(seconds: 4));
    expect(VideoTogetherPreferences.mode, TogetherMode.piliSync);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
