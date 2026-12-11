import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/services/pilisync/client.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  test('server address preserves a reverse proxy prefix', () {
    expect(
      PiliSyncClient.socketUri('https://sync.example.test/pili/').toString(),
      'wss://sync.example.test/pili/sync/v3',
    );
    expect(
      () => PiliSyncClient.socketUri('https://sync.example.test?token=x'),
      throwsFormatException,
    );
  });
  test(
    'an invalid endpoint does not leave a connection attempt active',
    () async {
      final client = PiliSyncClient(
        server: '',
        onRoom: (_, _) {},
        onError: (_) {},
        onTextMessage: (_, _) {},
        onDisconnected: () {},
      );
      await expectLater(client.connect(), throwsFormatException);
      expect(client.isConnecting, false);
      expect(client.isConnected, false);
      await client.disconnect();
    },
  );
  test(
    'Dart clients interoperate with the real PiliSync server',
    () async {
      final root = Platform.environment['PILISYNC_SERVER_ROOT'];
      final binary =
          Platform.environment['PILISYNC_SERVER_BINARY'] ??
          '$root/dist/pilisync-server-windows-amd64.exe';
      final process = await Process.start(binary, [
        '-listen',
        '127.0.0.1:0',
        '-ready-json',
        '-exit-on-stdin-close',
      ]);
      final diagnostics = process.stderr.transform(utf8.decoder).listen((_) {});
      final stdout = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(() async {
        await process.stdin.close();
        try {
          await process.exitCode.timeout(const Duration(seconds: 5));
        } on TimeoutException {
          process.kill();
        }
        await stdout.cancel();
        await diagnostics.cancel();
      });
      expect(await stdout.moveNext().timeout(const Duration(seconds: 5)), true);
      final port = (jsonDecode(stdout.current) as Map)['port'];
      VideoTogetherRoom? aRoom, bRoom;
      final errors = <String>[];
      var receivedChat = false;
      final faultChannels = <_DropFirstResultChannel>[];
      PiliSyncClient client(
        void Function(VideoTogetherRoom) onRoom, {
        bool loseAck = false,
      }) => PiliSyncClient(
        server: 'http://127.0.0.1:$port',
        onRoom: (_, room) => onRoom(room),
        channelFactory: loseAck
            ? (uri) {
                final channel = _DropFirstResultChannel(
                  WebSocketChannel.connect(uri),
                )..remaining = faultChannels.isEmpty ? 1 : 0;
                faultChannels.add(channel);
                return channel;
              }
            : null,
        onError: errors.add,
        onTextMessage: (_, text) {
          if (text == 'fixture hello') receivedChat = true;
        },
        onDisconnected: () {},
      );
      final a = client((room) => aRoom = room, loseAck: true),
          b = client((room) => bRoom = room);
      addTearDown(() async {
        await a.disconnect();
        await b.disconnect();
      });
      await a.connect();
      await a.enterRoom(
        roomName: 'dart-fixture',
        password: 'synthetic',
        nickname: 'A',
        create: true,
      );
      await b.connect();
      await b.enterRoom(
        roomName: 'dart-fixture',
        password: 'synthetic',
        nickname: 'B',
        create: false,
      );
      await a.publish('setMedia', {
        'media': {
          'url': 'https://www.bilibili.com/video/BV1xx411c7mD',
          'title': 'fixture',
          'durationMs': 600000,
        },
        'positionMs': 10000,
        'playing': true,
        'rate': 1,
      });
      expect(faultChannels.single.dropped, 1);
      expect(
        a.mediaEpoch,
        1,
        reason: 'Retry after a missing ACK must not apply setMedia twice',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bRoom?.url, contains('BV1xx411c7mD'));
      await b.publish('seek', {'positionMs': 90000});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(aRoom!.currentTime, greaterThanOrEqualTo(90));
      await a.publish('pause', {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bRoom!.paused, true);
      await b.reconnectRoom();
      expect(bRoom!.paused, true);
      await b.publish('play', {});
      await b.publish('setRate', {'rate': 1.5});
      b.sendTextMessage(sender: 'ignored', text: 'fixture hello');
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(aRoom!.playbackRate, 1.5);
      expect(aRoom!.paused, false);
      expect(receivedChat, true);
      expect(errors, isEmpty);

      final originalMember = faultChannels.single.memberId;
      expect(originalMember, isNotNull);
      await a.suspend();
      expect(a.isConnected, false);
      await a.reconnectRoom();
      expect(faultChannels.last.memberId, originalMember);
      expect(aRoom!.memberCount, 2);

      final ownPause = a.publish('pause', {});
      final ownPlay = a.publish('play', {});
      await ownPause;
      await ownPlay;
      expect(aRoom!.paused, false);

      final playingDeadline = DateTime.now().add(const Duration(seconds: 2));
      while (bRoom!.paused && DateTime.now().isBefore(playingDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(bRoom!.paused, false);

      faultChannels.last.remaining = 1;
      final pausing = a.publish('pause', {});
      final concurrentPlay = a.publish('play', {});
      await concurrentPlay;
      await b.publish('pause', {});
      await pausing;
      expect(
        aRoom!.paused,
        true,
        reason:
            'Resolving a lost acknowledgement must not replay an older intent',
      );
      expect(faultChannels.last.dropped, 1);
      var publishingAllowed = true;
      final canceledPlay = expectLater(
        a.publish('play', {}, isCurrent: () => publishingAllowed),
        throwsA(isA<StateError>()),
      );
      publishingAllowed = false;
      await canceledPlay;
      expect(
        aRoom!.paused,
        true,
        reason: 'A changed local policy cancels an unsent update',
      );
    },
    skip:
        Platform.environment['PILISYNC_SERVER_ROOT'] == null &&
            Platform.environment['PILISYNC_SERVER_BINARY'] == null
        ? 'Set PILISYNC_SERVER_ROOT or PILISYNC_SERVER_BINARY for integration'
        : false,
  );
}

class _DropFirstResultChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  _DropFirstResultChannel(this.inner);
  final WebSocketChannel inner;
  int dropped = 0;
  int remaining = 1;
  String? memberId;
  @override
  Stream<dynamic> get stream => inner.stream.where((dynamic message) {
    if (message is String &&
        (jsonDecode(message) as Map)['type'] == 'entered') {
      memberId = (jsonDecode(message) as Map)['memberId'] as String;
    }
    if (message is String &&
        remaining > 0 &&
        (jsonDecode(message) as Map)['type'] == 'result') {
      dropped++;
      remaining--;
      return false;
    }
    return true;
  });
  @override
  WebSocketSink get sink => inner.sink;
  @override
  Future<void> get ready => inner.ready;
  @override
  String? get protocol => inner.protocol;
  @override
  int? get closeCode => inner.closeCode;
  @override
  String? get closeReason => inner.closeReason;
}
