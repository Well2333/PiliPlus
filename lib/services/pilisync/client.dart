import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/services/pilisync/clock.dart';
import 'package:PiliPlus/services/video_together/timeline.dart';
import 'package:PiliPlus/services/video_together/client.dart';
import 'package:PiliPlus/services/video_together/models.dart';
import 'package:PiliPlus/services/video_together/protocol.dart';
import 'package:PiliPlus/services/video_together/transport.dart';
import 'package:uuid/v4.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

final class PiliSyncClient implements TogetherTransport {
  PiliSyncClient({
    required this.server,
    required this.onRoom,
    required this.onError,
    required this.onTextMessage,
    required this.onDisconnected,
    VideoTogetherChannelFactory? channelFactory,
  }) : channelFactory = channelFactory ?? WebSocketChannel.connect {
    clock = PiliSyncClock(localNow: () => _uptime.elapsedMicroseconds / 1000);
  }
  final String server;
  final VideoTogetherRoomCallback onRoom;
  final VideoTogetherErrorCallback onError;
  final VideoTogetherTextCallback onTextMessage;
  final void Function() onDisconnected;
  final VideoTogetherChannelFactory channelFactory;
  final _uptime = Stopwatch()..start();
  final _silence = Stopwatch();
  late final PiliSyncClock clock;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Completer<void>? _connectCancellation;
  Timer? _clockTimer;
  final _pending = <String, Completer<Map<String, dynamic>>>{};
  final _uncertain = <String>{};
  Map<String, dynamic>? _state;
  Map<String, dynamic>? _window;
  String? _resumeToken;
  String _roomName = '', _password = '', _nickname = '';
  String? _memberId;
  bool _connected = false, _connecting = false, _manual = false;
  int _generation = 0, _requestId = 0, _actorSeq = 0;
  bool needsSeek = true;
  int appliedRevision = 0;
  int _timelineSeq = 0;
  int get revision => (_state?['revision'] as num?)?.toInt() ?? 0;
  String? get epoch => _state?['epoch'] as String?;
  int get mediaEpoch => (_state?['mediaEpoch'] as num?)?.toInt() ?? 0;
  bool get desiredPlaying => _state?['playing'] == true;
  bool get hasMedia => _state?['media'] != null;
  @override
  bool get isConnected => _connected;
  @override
  bool get isConnecting => _connecting;
  @override
  Duration get messageSilence => _silence.elapsed;
  @override
  double get serverNow => clock.serverNowMs / 1000;
  static Uri socketUri(String server) {
    final uri = VideoTogetherProtocol.serverUri(server);
    if (uri.hasQuery || uri.userInfo.isNotEmpty) {
      throw const FormatException('同频服务器地址不应包含账号或查询参数');
    }
    return uri.replace(
      scheme: uri.scheme == 'https' ? 'wss' : 'ws',
      path: '${uri.path}/sync/v3',
    );
  }

  @override
  Future<void> connect() async {
    if (_connected || _connecting) return;
    final channel = channelFactory(socketUri(server));
    _manual = false;
    _connecting = true;
    final generation = ++_generation;
    final cancellation = Completer<void>();
    _connectCancellation = cancellation;
    _channel = channel;
    final subscription = channel.stream.listen(
      (dynamic raw) {
        if (generation != _generation) return;
        _silence
          ..reset()
          ..start();
        try {
          final data = jsonDecode(
            raw is String ? raw : utf8.decode(raw as List<int>),
          );
          if (data is Map<String, dynamic>) _receive(data);
        } catch (_) {
          onError('同频消息格式无效');
        }
      },
      onError: (Object error, StackTrace stack) => _closed(generation),
      onDone: () => _closed(generation),
    );
    _subscription = subscription;
    try {
      await Future.any<void>([
        channel.ready,
        cancellation.future.then<void>((_) => throw StateError('连接已关闭')),
      ]).timeout(const Duration(seconds: 10));
      if (generation != _generation) throw StateError('连接已关闭');
      _connected = true;
      _silence
        ..reset()
        ..start();
    } catch (_) {
      await subscription.cancel();
      if (generation == _generation) {
        await _closeSocket();
      } else {
        try {
          await channel.sink.close().timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (generation == _generation) _connecting = false;
      if (identical(_connectCancellation, cancellation)) {
        _connectCancellation = null;
      }
    }
  }

  void _closed(int generation) {
    if (generation != _generation || (!_connected && !_connecting)) return;
    _connected = false;
    _connecting = false;
    _clockTimer?.cancel();
    _clockTimer = null;
    final cancellation = _connectCancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
    _silence.stop();
    _failPending();
    if (!_manual) onDisconnected();
  }

  void _failPending() {
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('同频连接已中断'));
      }
    }
  }

  Future<void> _closeSocket() async {
    _generation++;
    _clockTimer?.cancel();
    _clockTimer = null;
    final cancellation = _connectCancellation;
    _connectCancellation = null;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
    _connected = false;
    _connecting = false;
    _silence.stop();
    _failPending();
    final channel = _channel;
    _channel = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    if (channel != null) {
      try {
        await channel.sink.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  @override
  Future<void> disconnect() async {
    _manual = true;
    if (_connected) _send({'type': 'leave'});
    await _closeSocket();
    _resumeToken = null;
    _state = null;
  }

  Future<void> suspend() async {
    _manual = true;
    await _closeSocket();
  }

  void _send(Map<String, dynamic> message) {
    if (!_connected || _channel == null) throw StateError('尚未连接同频服务器');
    _channel!.sink.add(jsonEncode(message));
  }

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> message, {
    bool retry = false,
  }) async {
    final id = '${++_requestId}', completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    final packet = {...message, 'requestId': id};
    final timeout = Duration(
      milliseconds: (clock.roundTripMs * 3 + 1000).clamp(1500, 5000).round(),
    );
    try {
      _send(packet);
      if (retry) {
        try {
          return await completer.future.timeout(timeout);
        } on TimeoutException {
          if (!_connected) rethrow;
          _send(packet);
        }
      }
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  Future<VideoTogetherRoom> enterRoom({
    required String roomName,
    required String password,
    required String nickname,
    required bool create,
  }) async {
    _roomName = roomName;
    _password = password;
    _nickname = nickname;
    final response = await _request({
      'type': 'enter',
      'protocolVersion': 3,
      'roomName': roomName,
      'password': password,
      'nickname': nickname,
      'create': create,
      if (!create && _resumeToken != null) 'resumeToken': _resumeToken,
    });
    _resumeToken = response['resumeToken'] as String;
    ping();
    _clockTimer?.cancel();
    final generation = _generation;
    _clockTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_connected || generation != _generation) return;
      try {
        ping();
      } catch (_) {
        _closed(generation);
      }
    });
    return _room();
  }

  Future<void> reconnectRoom() async {
    await _closeSocket();
    _state = null;
    _window = null;
    needsSeek = false;
    appliedRevision = 0;
    _timelineSeq = 0;
    await connect();
    await enterRoom(
      roomName: _roomName,
      password: _password,
      nickname: _nickname,
      create: false,
    );
    if (_uncertain.isNotEmpty) {
      await _request({
        'type': 'resolve',
        'commandIds': _uncertain.take(32).toList(),
      });
      _uncertain.clear();
    }
  }

  void ping() => _send({
    'type': 'ping',
    'clientSendMs': _uptime.elapsedMicroseconds / 1000,
  });
  @override
  Future<VideoTogetherRoom> joinRoom({
    required String roomName,
    required String password,
  }) => enterRoom(
    roomName: roomName,
    password: password,
    nickname: _nickname,
    create: false,
  );
  Future<void> publish(
    String operation,
    Map<String, dynamic> arguments, {
    bool Function()? isCurrent,
  }) {
    final generation = _generation,
        issuedAt = _uptime.elapsedMilliseconds,
        expectedMedia = mediaEpoch;
    return () async {
      await Future<void>.value();
      if (!_connected ||
          generation != _generation ||
          isCurrent?.call() == false) {
        throw StateError('同频操作已取消');
      }
      if (_uptime.elapsedMilliseconds - issuedAt > 5000 ||
          (operation != 'setMedia' && expectedMedia != mediaEpoch)) {
        throw StateError('同频操作已过期，请重新操作');
      }
      final state = _state, window = _window;
      if (state == null || window == null) throw StateError('正在同步房间状态');
      final sampledAt = serverNow * 1000;
      final position =
          arguments['positionMs'] ??
          ((state['positionMs'] as num).toDouble() +
                  (state['playing'] == true
                      ? (sampledAt - (state['anchorServerMs'] as num)).clamp(
                              0,
                              double.infinity,
                            ) *
                            (state['rate'] as num)
                      : 0))
              .round();
      final id = const UuidV4().generate();
      _uncertain.add(id);
      if (_uncertain.length > 32) _uncertain.remove(_uncertain.first);
      final result = await _request({
        'type': 'publish',
        'commandId': id,
        'actorSeq': ++_actorSeq,
        'epoch': state['epoch'],
        'mediaEpoch': state['mediaEpoch'],
        'baseRevision': state['revision'],
        'baseFields': state['fields'],
        'windowId': window['id'],
        'observedServerMs': arguments['observedServerMs'] ?? sampledAt,
        'patch': switch (operation) {
          'play' => {'playing': true, 'positionMs': position},
          'pause' => {'playing': false, 'positionMs': position},
          'seek' => {'positionMs': arguments['positionMs']},
          'setRate' => {'rate': arguments['rate'], 'positionMs': position},
          'setMedia' => {...arguments}..remove('observedServerMs'),
          _ => throw StateError('不支持的同步状态'),
        },
      }, retry: true);
      _uncertain.remove(id);
      if (result['status'] != 'committed') {
        throw StateError(errorLabel(result['reason'] as String?));
      }
    }();
  }

  void _receive(Map<String, dynamic> message) {
    if (message['type'] == 'entered') _memberId = message['memberId'] as String;
    if (message['snapshot'] case final Map<String, dynamic> snapshot) {
      _snapshot(snapshot, bootstrap: message['type'] == 'entered');
    }
    switch (message['type']) {
      case 'snapshot':
        _snapshot(message);
      case 'pong':
        final sent = message['clientSendMs'],
            received = message['serverReceiveMs'],
            serverSent = message['serverSendMs'];
        if (sent is num && received is num && serverSent is num) {
          clock.observe(
            sent: sent.toDouble(),
            received: _uptime.elapsedMicroseconds / 1000,
            serverReceived: received.toDouble(),
            serverSent: serverSent.toDouble(),
          );
        }
      case 'chat':
        onTextMessage(
          message['sender'] as String? ?? '',
          message['text'] as String? ?? '',
        );
      case 'error':
        final error = StateError(errorLabel(message['code'] as String?));
        final pending = _pending.remove(message['requestId']);
        if (pending != null) {
          pending.completeError(error);
        } else {
          onError(error.message.toString());
        }
        return;
    }
    final completer = _pending.remove(message['requestId']);
    if (completer != null && !completer.isCompleted) {
      completer.complete(message);
    }
  }

  void _snapshot(Map<String, dynamic> message, {bool bootstrap = false}) {
    if (message['protocolVersion'] != 3) {
      throw const FormatException('同频协议版本不匹配');
    }
    final state = Map<String, dynamic>.from(message['room'] as Map);
    bool integer(Object? value) =>
        value is int && value >= 0 && value <= 9007199254740991;
    bool finite(Object? value, double min, double max) =>
        value is num && value.isFinite && value >= min && value <= max;
    final fields = state['fields'];
    final window = message['window'];
    if (!integer(state['revision']) ||
        !integer(state['mediaEpoch']) ||
        state['epoch'] is! String ||
        (state['epoch'] as String).isEmpty ||
        !finite(state['positionMs'], 0, 604800000) ||
        !finite(state['anchorServerMs'], 0, double.maxFinite) ||
        !finite(message['serverTime'], 0, double.maxFinite) ||
        !finite(state['rate'], 0.25, 4) ||
        state['playing'] is! bool ||
        !integer(state['presenceVersion']) ||
        state['members'] is! List ||
        !integer(state['memberCount']) ||
        fields is! Map ||
        !integer(fields['transport']) ||
        !integer(fields['position']) ||
        !integer(fields['rate']) ||
        window is! Map ||
        window['id'] is! String ||
        !finite(window['expiresAt'], 0, double.maxFinite)) {
      throw const FormatException('同频快照字段无效');
    }
    for (final member in state['members'] as List) {
      if (member is! Map || member['id'] is! String) {
        throw const FormatException('同频成员字段无效');
      }
      final t = member['timeline'];
      if (t != null &&
          (t is! Map ||
              !finite(t['positionMs'], 0, 604800000) ||
              !finite(t['sampleServerMs'], 0, double.maxFinite) ||
              !finite(t['rate'], 0.25, 12) ||
              !integer(t['controlRevision']) ||
              t['playing'] is! bool ||
              t['ready'] is! bool ||
              t['buffering'] is! bool ||
              t['active'] is! bool)) {
        throw const FormatException('同频时间轴字段无效');
      }
    }
    final revision = state['revision'] as int,
        incomingEpoch = state['epoch'] as String;
    if (!bootstrap && incomingEpoch != epoch) return;
    final previous = _state;
    if (!bootstrap &&
        previous != null &&
        revision < (previous['revision'] as int)) {
      return;
    }
    _window = Map<String, dynamic>.from(message['window'] as Map);
    if (bootstrap) clock.seed((message['serverTime'] as num).toDouble());
    needsSeek |=
        !bootstrap && previous != null && revision != previous['revision'];
    _state = state;
    onRoom('pilisync/snapshot', _room());
  }

  VideoTogetherRoom _room() {
    final s = _state!, media = s['media'] as Map?;
    return VideoTogetherRoom(
      name: s['name'] as String,
      uuid: s['epoch'] as String,
      lastUpdateClientTime: (s['anchorServerMs'] as num).toDouble() / 1000,
      lastUpdateServerTime: (s['anchorServerMs'] as num).toDouble() / 1000,
      playbackRate: (s['rate'] as num).toDouble(),
      currentTime: (s['positionMs'] as num).toDouble() / 1000,
      paused: s['playing'] != true,
      url: media?['url'] as String? ?? '',
      duration: (media?['durationMs'] as num? ?? 0).toDouble() / 1000,
      isPublic: false,
      isProtected: true,
      videoTitle: media?['title'] as String? ?? '',
      waitForLoading: (s['members'] as List).any(
        (dynamic value) =>
            value is Map &&
            value['id'] != _memberId &&
            value['buffering'] == true &&
            value['mediaEpoch'] == mediaEpoch,
      ),
      memberCount: s['memberCount'] as int,
      controlRevision: s['revision'] as int,
      mediaEpoch: mediaEpoch,
      ownMemberId: _memberId ?? '',
      timelines: [
        for (final raw in s['members'] as List)
          if (raw is Map &&
              raw['mediaEpoch'] == mediaEpoch &&
              raw['timeline'] is Map)
            _timeline(raw),
      ],
      warnings: [
        for (final w in s['warnings'] as List? ?? const [])
          if (w is Map)
            '${w['name'] ?? '某位成员'}${switch (w['code']) {
              'long_loading' => '长时间加载或卡顿',
              'frequent_loading' => '频繁加载或卡顿',
              'playback_stalled' => '播放进度长时间停滞',
              'connection_lost' => '同步连接已中断',
              _ => '播放进度报告中断',
            }}，同步播放可能受到影响',
      ],
    );
  }

  TogetherTimelineSample _timeline(Map raw) {
    final t = raw['timeline'] as Map;
    return TogetherTimelineSample(
      memberId: raw['id'] as String,
      position: (t['positionMs'] as num).toDouble() / 1000,
      sampleTime: (t['sampleServerMs'] as num).toDouble() / 1000,
      rate: (t['rate'] as num).toDouble(),
      playing: t['playing'] == true,
      ready: t['ready'] == true,
      buffering: t['buffering'] == true,
      active: t['active'] == true,
      controlRevision: t['controlRevision'] as int,
    );
  }

  void reportTimeline({
    required double position,
    required double rate,
    required bool playing,
    required bool ready,
    required bool buffering,
    required bool active,
  }) {
    _send({
      'type': 'telemetry',
      'mediaEpoch': mediaEpoch,
      'timeline': {
        'seq': ++_timelineSeq,
        'positionMs': (position * 1000).round(),
        'sampleServerMs': clock.serverNowMs,
        'rate': rate,
        'playing': playing,
        'ready': ready,
        'buffering': buffering,
        'active': active,
        'controlRevision': revision,
      },
    });
  }

  @override
  void updateMember({
    required String roomName,
    required String password,
    required String userId,
    required bool isLoading,
    required String currentUrl,
  }) {
    _send({
      'type': 'telemetry',
      'mediaEpoch': mediaEpoch,
      'buffering': isLoading,
    });
  }

  @override
  void sendTextMessage({required String sender, required String text}) =>
      _send({'type': 'chat', 'text': text});
  @override
  Future<VideoTogetherRoom>? updateRoom({
    required String tempUser,
    required String password,
    required String roomName,
    required double playbackRate,
    required double currentTime,
    required bool paused,
    required String url,
    required double lastUpdateClientTime,
    required double duration,
    required bool isProtected,
    required String videoTitle,
    bool waitForResponse = false,
  }) => throw StateError('同频使用独立操作，不接受旧协议状态更新');
  static String errorLabel(String? code) => switch (code) {
    'conflict' => '房间状态已变化，本次操作未执行，请重新操作',
    'expired' || 'old_sequence' => '操作已过期，请重新操作',
    'wrong_epoch' || 'wrong_media' => '房间或视频已变化，请重新操作',
    'room_exists' => '房间已存在，请选择加入房间',
    'room_missing' => '房间不存在，请先创建',
    'wrong_password' => '房间密码错误',
    'session_replaced' => '当前会话已在其他连接恢复',
    'unsupported_protocol' => '同频服务协议版本不兼容',
    'rate_limited' => '操作过于频繁，请稍后重试',
    'room_full' => '房间成员已满，请选择其他房间',
    'server_full' => '服务房间数量已满，请稍后重试',
    'not_joined' => '请先加入房间',
    'invalid_input' || 'invalid_operation' => '请求无效，请检查客户端与服务版本',
    'storage_unavailable' || 'internal_error' => '同频服务暂时不可用',
    'invalid_media' => '同频仅支持有效的 B 站投稿或番剧地址',
    _ => '同频请求未完成，请检查服务状态',
  };
}
