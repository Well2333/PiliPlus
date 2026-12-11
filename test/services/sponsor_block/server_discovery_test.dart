import 'dart:async';

import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';
import 'package:PiliPlus/services/sponsor_block/server_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup and simultaneous first reads share discovery and wait for its fresh nodes', () async {
    final response = Completer<ServerCatalog>();
    var calls = 0;
    var nodes = [const CatalogServer('https://old.test')];
    final service = ServerNodeDiscovery(
      load: (_) {
        calls++;
        return response.future;
      },
      cached: () => nodes,
      save: (_, catalog) async {
        nodes = catalog.servers;
      },
    );
    final startup = service.refresh('https://catalog.test/list.json');
    final first = service.ensureReady('https://catalog.test/list.json');
    final second = service.ensureReady('https://catalog.test/list.json');
    expect(calls, 1);
    var ready = false;
    first.then((_) => ready = true);
    await Future<void>.delayed(Duration.zero);
    expect(ready, false);
    response.complete(
      const ServerCatalog([
        CatalogServer('https://new.test', mode: 'read-only'),
      ]),
    );
    for (final result in await Future.wait([startup, first, second])) {
      expect(result.catalog.servers.single.address, 'https://new.test');
      expect(result.fromCache, false);
    }
    expect(nodes.single.mode, 'read-only');
    await service.ensureReady('https://catalog.test/list.json');
    expect(
      calls,
      1,
      reason: 'Normal video requests reuse the discovered nodes',
    );
  });
  test('failed or empty directory keeps only the last successfully discovered nodes', () async {
    var empty = false, saves = 0;
    final service = ServerNodeDiscovery(
      load: (_) async {
        if (empty) return const ServerCatalog([]);
        throw const FormatException('离线');
      },
      cached: () => [
        const CatalogServer('https://cached.test', mode: 'read-only'),
      ],
      save: (_, _) async {
        saves++;
      },
    );
    final failed = await service.refresh('https://catalog.test/list.json');
    expect(failed.fromCache, true);
    expect(failed.error, '离线');
    expect(failed.catalog.servers.single.mode, 'read-only');
    empty = true;
    expect(
      (await service.refresh('https://catalog.test/list.json')).error,
      contains('为空'),
    );
    expect(saves, 0);
  });
  test(
    'first-run failure is explicit and never creates fixed fallback nodes',
    () async {
      final service = ServerNodeDiscovery(
        load: (_) async => throw const FormatException('离线'),
        cached: () => [],
        save: (_, _) async => fail('must not save a failure'),
      );
      await expectLater(
        service.ensureReady('https://catalog.test/list.json'),
        throwsFormatException,
      );
    },
  );
  test('a changed directory is serialized after startup and cannot be overwritten by its old response', () async {
    final first = Completer<ServerCatalog>();
    final urls = <String>[], saved = <String>[];
    final service = ServerNodeDiscovery(
      load: (url) {
        urls.add(url);
        return urls.length == 1
            ? first.future
            : Future.value(
                const ServerCatalog([CatalogServer('https://second.test')]),
              );
      },
      cached: () => [],
      save: (url, _) async {
        saved.add(url);
      },
    );
    final startup = service.refresh('https://first.test/list.json');
    final update = service.refresh('https://second.test/list.json');
    expect(urls.length, 1);
    first.complete(const ServerCatalog([CatalogServer('https://first.test')]));
    await startup;
    expect(
      (await update).catalog.servers.single.address,
      'https://second.test',
    );
    expect(saved, [
      'https://first.test/list.json',
      'https://second.test/list.json',
    ]);
  });
}
