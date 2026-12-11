import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/pages/sponsor_block/sources_page.dart';
import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';
import 'package:PiliPlus/services/sponsor_block/server_discovery.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-auto-nodes-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('auto-nodes');
  });
  setUp(() => GStorage.setting.clear());
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });
  testWidgets(
    'loads discovered nodes without fixed defaults or strategy/order controls',
    (tester) async {
      await tester.runAsync(
        () => GStorage.setting.putAll({
          'blockServers': ['https://legacy.test'],
          'blockServer': 'https://legacy.test',
        }),
      );
      expect(Pref.blockServers, isEmpty);
      final response = Completer<ServerDiscoveryResult>();
      final requests = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SponsorBlockSourcesPage(
            refreshNodes: (url) {
              requests.add(url);
              return response.future;
            },
          ),
        ),
      );
      expect(find.text('更新中…'), findsOneWidget);
      expect(requests, [sponsorBlockCatalogUrl]);
      response.complete(
        const ServerDiscoveryResult(
          ServerCatalog([
            CatalogServer('https://new.test', region: 'HK', mode: 'read-only'),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('new.test'), findsOneWidget);
      expect(find.textContaining('HK · 只读'), findsOneWidget);
      for (final removed in ['片段选取策略', '恢复默认', '添加服务器', '保存', '自定义顺序']) {
        expect(find.text(removed), findsNothing);
      }
      expect(find.byType(ReorderableListView), findsNothing);
    },
  );
  testWidgets(
    'directory can be refreshed explicitly; fallback is visible and current nodes survive errors',
    (tester) async {
      final urls = <String>[];
      var fail = false;
      await tester.pumpWidget(
        MaterialApp(
          home: SponsorBlockSourcesPage(
            refreshNodes: (url) async {
              urls.add(url);
              if (fail) {
                return const ServerDiscoveryResult(
                  ServerCatalog([CatalogServer('https://cached.test')]),
                  fromCache: true,
                  error: '离线',
                );
              }
              return const ServerDiscoveryResult(
                ServerCatalog([
                  CatalogServer('https://cached.test'),
                ], sourceUrl: sponsorBlockCatalogFallback),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('GitHub 备用目录'), findsOneWidget);
      fail = true;
      await tester.enterText(
        find.byType(TextField),
        'https://custom.test/nodes.json',
      );
      await tester.tap(find.text('立即更新节点'));
      await tester.pumpAndSettle();
      expect(urls.last, 'https://custom.test/nodes.json');
      expect(find.textContaining('继续使用上次成功获取的节点'), findsOneWidget);
      expect(find.text('cached.test'), findsOneWidget);
    },
  );
  testWidgets(
    'first-run failure shows an empty state and remains safe when a late refresh finishes after leaving',
    (tester) async {
      final pending = Completer<ServerDiscoveryResult>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: SponsorBlockSourcesPage(
            refreshNodes: (_) {
              if (++calls == 1) throw const FormatException('目录不可达');
              return pending.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('目录不可达'), findsOneWidget);
      expect(find.text('尚未获取节点，请更新目录'), findsOneWidget);
      await tester.tap(find.text('立即更新节点'));
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      pending.complete(
        const ServerDiscoveryResult(
          ServerCatalog([CatalogServer('https://new.test')]),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
