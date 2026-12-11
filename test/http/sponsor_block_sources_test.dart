import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/http/sponsor_block_sources.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handle);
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

ResponseBody reply(Object value, [int code = 200]) => ResponseBody.fromString(
  jsonEncode(value),
  code,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);
Map<String, dynamic> mark(String id, double start, double end) => {
  'UUID': id,
  'cid': '123',
  'category': 'sponsor',
  'actionType': 'skip',
  'segment': [start, end],
  'videoDuration': 100,
};
const servers = ['https://a.test', 'https://b.test', 'https://c.test'];
ResponseBody readReply(List<Object?> items) => reply([
  {'videoID': 'BV-test', 'segments': items},
]);

void main() {
  late Dio dio;
  late SponsorBlockSourceClient client;
  setUp(() {
    dio = Dio();
    client = SponsorBlockSourceClient(
      dio,
      options: Options(validateStatus: (_) => true),
      describeError: (response) => 'HTTP ${response.statusCode}',
    );
  });
  tearDown(() => dio.close(force: true));

  test('starts all reads concurrently and selects the first actual response when votes and duration match', () async {
    final started = <String>[];
    final barrier = Completer<void>();
    dio.interceptors.add(AccountManager());
    dio.httpClientAdapter = FakeAdapter((options) async {
      started.add(options.uri.origin);
      expect(options.queryParameters, isEmpty);
      expect(
        options.uri.path,
        matches(RegExp(r'^/api/skipSegments/[a-f0-9]{4}$')),
      );
      expect(
        options.headers.keys.any(
          (key) => [
            'cookie',
            'authorization',
            'x-bili-mid',
          ].contains(key.toLowerCase()),
        ),
        false,
      );
      if (started.length == 3) barrier.complete();
      await barrier.future;
      if (options.uri.origin == servers.first) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return readReply([mark(options.uri.host, 1, 5)]);
    });
    final batch = await client.fetch(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
    );
    expect(started, unorderedEquals(servers));
    expect(batch.complete, true);
    expect(batch.segments.single.sources.single.server, servers[1]);
  });

  test('a slower higher-vote response beats a longer fast response after concurrent reads finish', () async {
    final highVotes = Completer<ResponseBody>();
    var completed = false;
    dio.httpClientAdapter = FakeAdapter(
      (options) async => options.uri.host == 'a.test'
          ? highVotes.future
          : readReply([
              {...mark(options.uri.host, 0, 20), 'votes': 1},
            ]),
    );
    final request = client.fetch(servers: servers, bvid: 'BV-test', cid: 123);
    request.then((_) => completed = true);
    await Future<void>.delayed(Duration.zero);
    expect(completed, false);
    highVotes.complete(
      readReply([
        {...mark('popular', 1, 2), 'votes': 10},
      ]),
    );
    expect((await request).segments.single.uuid, 'popular');
  });

  test('404 is an empty source; failed or malformed sources cannot hide usable markers', () async {
    dio.httpClientAdapter = FakeAdapter(
      (options) async => switch (options.uri.host) {
        'a.test' => readReply([mark('a', 1, 8)]),
        'b.test' => reply([], 404),
        _ => reply('broken', 500),
      },
    );
    final empty = await client.fetch(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
    );
    expect(empty.succeeded, 2);
    expect(empty.segments.single.segment, [1000, 8000]);
    dio.httpClientAdapter = FakeAdapter(
      (options) async => options.uri.host == 'a.test'
          ? readReply([mark('a', 1, 8)])
          : reply({'unexpected': true}),
    );
    final fallback = await client.fetch(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
    );
    expect(fallback.succeeded, 1);
    expect(fallback.segments.single.segment, [1000, 8000]);
  });

  test('posts identical data to all sources and reports partial failures without claiming completion', () async {
    final posts = <RequestOptions>[];
    final barrier = Completer<void>();
    final data = {
      'videoID': 'BV-test',
      'cid': '123',
      'userID': 'synthetic-user',
      'segments': [
        {
          'segment': [1, 5],
          'category': 'sponsor',
          'actionType': 'skip',
        },
      ],
    };
    dio.httpClientAdapter = FakeAdapter((options) async {
      posts.add(options);
      expect(options.method, 'POST');
      expect(options.data, data);
      if (posts.length == 3) barrier.complete();
      await barrier.future;
      return options.uri.host == 'b.test'
          ? reply('unavailable', 500)
          : reply([mark(options.uri.host, 1, 5)]);
    });
    final batch = await client.submit(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
      data: data,
    );
    expect(posts.length, 3);
    expect(batch.succeeded, 2);
    expect(batch.complete, false);
    expect(batch.failures, contains('https://b.test'));
  });

  test('a duplicate from a previously successful source permits retrying the failed batch', () async {
    final calls = <String>[];
    dio.httpClientAdapter = FakeAdapter((options) async {
      calls.add('${options.method} ${options.uri.host}');
      if (options.method == 'POST' && options.uri.host == 'a.test') {
        return reply('duplicate', 409);
      }
      return options.method == 'GET'
          ? readReply([
              mark(options.uri.host, 1, 5),
              mark('unrelated-old-segment', 20, 25),
            ])
          : reply([mark(options.uri.host, 1, 5)]);
    });
    final batch = await client.submit(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
      data: {
        'segments': [
          {
            'segment': [1, 5],
            'category': 'sponsor',
            'actionType': 'skip',
          },
        ],
      },
    );
    expect(batch.complete, true);
    expect(batch.results.first.alreadyExists, true);
    expect(calls, contains('GET a.test'));
    expect(calls.where((call) => call.startsWith('POST')).length, 3);
    expect(batch.results.first.segments.single.uuid, 'a.test');
    expect(batch.segments.single.uuid, 'b.test');
  });

  test('a duplicate response cannot hide unconfirmed segments in the same submission', () async {
    dio.httpClientAdapter = FakeAdapter(
      (options) async => options.method == 'POST'
          ? reply('duplicate', 409)
          : readReply([mark('existing', 1, 5)]),
    );
    final batch = await client.submit(
      servers: [servers.first],

      bvid: 'BV-test',
      cid: 123,
      data: {
        'segments': [
          {
            'segment': [1, 5],
            'category': 'sponsor',
            'actionType': 'skip',
          },
          {
            'segment': [8, 9],
            'category': 'sponsor',
            'actionType': 'skip',
          },
        ],
      },
    );
    expect(batch.complete, false);
    expect(batch.succeeded, 0);
    expect(batch.failures, contains('未能确认全部片段'));
  });

  test('UUID-only receipts reconstruct submitted segments and read-only nodes never receive writes', () async {
    final calls = <String>[];
    dio.httpClientAdapter = FakeAdapter((options) async {
      calls.add(options.uri.origin);
      return reply([
        {'UUID': options.uri.host},
      ]);
    });
    final data = {
      'cid': '123',
      'videoDuration': 100,
      'segments': [
        {
          'segment': [1, 5],
          'category': 'sponsor',
          'actionType': 'mute',
        },
      ],
    };
    final batch = await client.submit(
      servers: servers,
      readOnlyServers: {servers.last},

      bvid: 'BV-test',
      cid: 123,
      data: data,
    );
    expect(calls, servers.take(2));
    expect(batch.complete, true);
    expect(batch.readOnlyCount, 1);
    expect(batch.writableCount, 2);
    expect(batch.segments.single.actionType, 'mute');
    expect(batch.segments.single.segment, [1000, 5000]);
    expect(batch.segments.single.sources.single.server, servers.first);
    calls.clear();
    final readOnly = await client.submit(
      servers: servers,
      readOnlyServers: servers.toSet(),

      bvid: 'BV-test',
      cid: 123,
      data: data,
    );
    expect(calls, isEmpty);
    expect(readOnly.complete, false);
    expect(readOnly.failures, contains('只读'));
  });

  test('a stalled source times out without losing the other results; an empty configuration stays empty', () async {
    client = SponsorBlockSourceClient(
      dio,
      options: Options(validateStatus: (_) => true),
      describeError: (_) => 'error',
      timeout: const Duration(milliseconds: 50),
    );
    dio.httpClientAdapter = FakeAdapter((options) async {
      if (options.uri.host == 'c.test') return Completer<ResponseBody>().future;
      return readReply([mark(options.uri.host, 1, 5)]);
    });
    final batch = await client.fetch(
      servers: servers,

      bvid: 'BV-test',
      cid: 123,
    );
    expect(batch.succeeded, 2);
    expect(batch.results.last.error, contains('超时'));
    final empty = await client.fetch(
      servers: [],

      bvid: 'BV-test',
      cid: 123,
    );
    expect(empty.complete, false);
    expect(empty.failures, '未配置片段服务器');
  });
}
