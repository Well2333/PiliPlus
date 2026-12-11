import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/services/sponsor_block/protocol.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class ApiAdapter implements HttpClientAdapter {
  ApiAdapter(this.handle);
  final FutureOr<Object> Function(RequestOptions) handle;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(options.extra['account'], isA<NoAccount>());
    return ResponseBody.fromString(
      jsonEncode(await handle(options)),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-block-api-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('block-api');
    Request();
    Request.dio
      ..httpClientAdapter.close(force: true)
      ..interceptors.clear();
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.blockDiscoveredServers: ['https://source.test'],
      SettingBoxKey.blockUserID: 'test-user',
    });
  });
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });
  test('startup discovery is shared by concurrent first reads and replaces old fixed node settings', () async {
    await GStorage.setting.delete(SettingBoxKey.blockDiscoveredServers);
    await GStorage.setting.putAll({
      'blockServers': ['https://legacy.test'],
      SettingBoxKey.blockServerCatalogUrl: 'https://catalog.test/nodes.json',
    });
    final release = Completer<void>();
    final catalogStarted = Completer<void>();
    var catalogs = 0;
    final reads = <String>[];
    Request.dio.httpClientAdapter = ApiAdapter((options) async {
      if (options.uri.host == 'catalog.test') {
        catalogs++;
        if (!catalogStarted.isCompleted) catalogStarted.complete();
        await release.future;
        return {
          'schemaVersion': 4,
          'servers': [
            {'url': 'https://a.test', 'role': 'primary', 'mode': 'read-write'},
            {'url': 'https://b.test', 'role': 'mirror', 'mode': 'read-only'},
          ],
        };
      }
      reads.add(options.uri.host);
      return [
        {
          'videoID': 'BV-test',
          'segments': [
            {
              'UUID': options.uri.host,
              'cid': '123',
              'category': 'sponsor',
              'actionType': 'skip',
              'segment': [1, 2],
              'votes': 5,
            },
          ],
        },
      ];
    });
    SponsorBlock.startServerDiscovery();
    final first = SponsorBlock.getSkipSegments(bvid: 'BV-test', cid: 123);
    final second = SponsorBlock.getSkipSegments(bvid: 'BV-test', cid: 123);
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await Future.wait([first, second]);
    });
    await catalogStarted.future.timeout(const Duration(seconds: 2));
    expect(catalogs, 1);
    expect(reads, isEmpty);
    release.complete();
    expect((await first).data.single.segment, [1000, 2000]);
    expect((await second).isSuccess, true);
    expect(reads, unorderedEquals(['a.test', 'b.test', 'a.test', 'b.test']));
    expect(Pref.blockServers, ['https://a.test', 'https://b.test']);
    expect(Pref.blockServerMetadata['https://b.test']!.mode, 'read-only');
    expect(Pref.blockServerCatalogUpdatedAt, isNotNull);
  });

  test('binding submissions select a writable discovered node without manual ordering', () async {
    await GStorage.setting.putAll({
      SettingBoxKey.blockDiscoveredServers: [
        'https://read.test',
        'https://write.test',
      ],
      SettingBoxKey.blockServerMetadata: {
        'https://read.test': {
          'address': 'https://read.test',
          'mode': 'read-only',
        },
      },
    });
    Request.dio.httpClientAdapter = ApiAdapter((options) {
      expect(options.uri.host, 'write.test');
      expect(options.method, 'POST');
      return {'UUID': 'synthetic-binding'};
    });
    expect(
      (await SponsorBlock.postPortVideo(
        bvid: 'BV-test',
        cid: 123,
        ytbId: 'synthetic',
        videoDuration: 100,
      )).data,
      'synthetic-binding',
    );
  });

  test('readiness uses the maintained ready endpoint and rejects explicit not-ready state', () async {
    var ready = true;
    Request.dio.httpClientAdapter = ApiAdapter((options) {
      expect(options.path, 'https://source.test/api/ready');
      return ready ? 'OK' : {'ready': false};
    });
    expect((await SponsorBlock.uptimeStatus()).isSuccess, true);
    ready = false;
    expect((await SponsorBlock.uptimeStatus()).isSuccess, false);
  });
  test('user info sends the plugin public hash and never puts the private user ID into the URL', () async {
    Request.dio.httpClientAdapter = ApiAdapter((options) {
      expect(options.uri.path, '/api/userInfo');
      expect(
        options.queryParameters['publicUserID'],
        SponsorBlockProtocol.publicUserId('test-user'),
      );
      expect(options.queryParameters.containsKey('userID'), false);
      expect(options.uri.toString(), isNot(contains('test-user')));
      return {'viewCount': 10, 'minutesSaved': 2, 'segmentCount': 3};
    });
    expect(
      (await SponsorBlock.userInfo([
        'viewCount',
        'minutesSaved',
        'segmentCount',
      ])).isSuccess,
      true,
    );
  });
  test('ported-video hash lookup filters collisions and part CID; read-only node refuses binding writes', () async {
    final calls = <String>[];
    Request.dio.httpClientAdapter = ApiAdapter((options) {
      calls.add(options.method);
      expect(
        options.uri.path,
        '/api/portVideo/${SponsorBlockProtocol.hashPrefix('BV-test')}',
      );
      expect(options.queryParameters, isEmpty);
      return [
        {'bvID': 'collision', 'cid': '123', 'ytbID': 'wrong'},
        {'bvID': 'BV-test', 'cid': '124', 'ytbID': 'other-part'},
        {'bvID': 'BV-test', 'cid': '123', 'ytbID': 'matched'},
      ];
    });
    final found = await SponsorBlock.getPortVideo(bvid: 'BV-test', cid: 123);
    expect(found.data, 'matched');
    await GStorage.setting.put(SettingBoxKey.blockServerMetadata, {
      'https://source.test': {
        'address': 'https://source.test',
        'mode': 'read-only',
      },
    });
    expect(
      (await SponsorBlock.postPortVideo(
        bvid: 'BV-test',
        cid: 123,
        ytbId: 'synthetic',
        videoDuration: 100,
      )).isSuccess,
      false,
    );
    expect(calls, ['GET']);
  });
}
