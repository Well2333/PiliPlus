import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class CatalogAdapter implements HttpClientAdapter {
  CatalogAdapter(this.handle);
  final Future<ResponseBody> Function(RequestOptions) handle;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handle(options);
  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'reads plugin v4 catalog, metadata, ordering and alternate import formats',
    () {
      final parsed = ServerCatalog.parse(
        jsonEncode({
          'schemaVersion': 4,
          'servers': [
            {
              'url': 'https://mirror.test/',
              'role': 'mirror',
              'mode': 'read-only',
              'region': 'HK',
            },
            {
              'url': 'https://primary.test',
              'role': 'primary',
              'mode': 'read-write',
              'provider': {'name': 'provider'},
            },
            {'url': 'https://mirror.test', 'role': 'mirror'},
          ],
        }),
      );
      expect(parsed.servers.map((entry) => entry.address), [
        'https://primary.test',
        'https://mirror.test',
      ]);
      expect(parsed.servers.last.mode, 'read-only');
      expect(
        CatalogServer.fromJson(parsed.servers.first.toJson()).provider,
        'provider',
      );
      for (final value in [
        ['https://a.test', 'https://b.test'],
        {
          'primary': 'https://a.test',
          'mirrors': ['https://b.test'],
        },
        {
          'nodes': [
            {'address': 'https://a.test'},
            {'address': 'https://b.test'},
          ],
        },
        {
          'schemaVersion': 1,
          'data': {
            'version': 2,
            'nodes': [
              {'address': 'https://a.test'},
              {'address': 'https://b.test'},
            ],
          },
        },
      ]) {
        expect(ServerCatalog.parse(jsonEncode(value)).servers.length, 2);
      }
      expect(
        ServerCatalog.parse('https://a.test\nhttps://b.test').servers.length,
        2,
      );
    },
  );
  test(
    'rejects oversized, malformed and credential-bearing imported catalogs',
    () {
      for (final value in [
        '[]',
        '{"servers":[{"url":"https://user:secret@x.test"}]}',
        '{"primary":"https://a.test","mirrors":"invalid"}',
        'not a url',
        jsonEncode(List.filled(33, 'https://a.test')),
        ' ' * (ServerCatalog.maxBytes + 1),
      ]) {
        expect(() => ServerCatalog.parse(value), throwsFormatException);
      }
    },
  );
  test(
    'downloads with a bounded body and explicit anonymous request',
    () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.httpClientAdapter = CatalogAdapter((options) async {
        expect(options.extra['account'], isA<NoAccount>());
        expect(options.headers['accept-encoding'], 'identity');
        return ResponseBody.fromString('["https://a.test"]', 200);
      });
      final result = await ServerCatalogClient(dio)
          .load('https://catalog.test/nodes.json');
      expect(result.servers.single.address, 'https://a.test');
      dio.httpClientAdapter = CatalogAdapter(
        (_) async =>
            ResponseBody.fromString(' ' * (ServerCatalog.maxBytes + 1), 200),
      );
      await expectLater(
        ServerCatalogClient(dio).load('https://catalog.test/nodes.json'),
        throwsFormatException,
      );
    },
  );
  test('official catalog has one known-source fallback; custom URLs never silently switch', () async {
    final dio = Dio(), urls = <String>[];
    addTearDown(() => dio.close(force: true));
    dio.httpClientAdapter = CatalogAdapter((options) async {
      urls.add(options.uri.toString());
      return options.uri.toString() == sponsorBlockCatalogFallback
          ? ResponseBody.fromString('["https://a.test"]', 200)
          : ResponseBody.fromString('limited', 429);
    });
    final result = await ServerCatalogClient(dio).load(sponsorBlockCatalogUrl);
    expect(urls, [sponsorBlockCatalogUrl, sponsorBlockCatalogFallback]);
    expect(result.sourceUrl, sponsorBlockCatalogFallback);
    urls.clear();
    await expectLater(
      ServerCatalogClient(dio).load('https://custom.test/list.json'),
      throwsFormatException,
    );
    expect(urls, ['https://custom.test/list.json']);
  });
}
