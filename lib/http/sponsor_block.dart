import 'dart:async' show unawaited;
import 'dart:convert';

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/http/sponsor_block_sources.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/source_config.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/models_new/sponsor_block/user_info.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:PiliPlus/services/sponsor_block/protocol.dart';
import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';
import 'package:PiliPlus/services/sponsor_block/server_discovery.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// Protocol aligned with BilibiliSponsorBlock/plugin (GPL-3.0), dd3a5544.
abstract final class SponsorBlock {
  static String get blockServer => Pref.blockServer;
  static Future<ServerCatalog> loadServerCatalog(String url) =>
      ServerCatalogClient(Request.dio).load(url);
  static final _discovery = ServerNodeDiscovery(
    load: loadServerCatalog,
    cached: () {
      final metadata = Pref.blockServerMetadata;
      return Pref.blockServers
          .map((server) => metadata[server] ?? CatalogServer(server))
          .toList();
    },
    save: (address, catalog) => GStorage.setting.putAll({
      SettingBoxKey.blockDiscoveredServers: catalog.servers
          .map((server) => server.address)
          .toList(),
      SettingBoxKey.blockServerMetadata: {
        for (final server in catalog.servers) server.address: server.toJson(),
      },
      SettingBoxKey.blockServerCatalogUpdatedAt:
          DateTime.now().millisecondsSinceEpoch,
      SettingBoxKey.blockServerCatalogUrl: address.trim(),
    }),
  );

  static Future<ServerDiscoveryResult> refreshServers(String address) =>
      _discovery.refresh(address);
  static Future<ServerDiscoveryResult> availableServers(String address) =>
      _discovery.ensureReady(address);

  static void startServerDiscovery() {
    unawaited(
      refreshServers(Pref.blockServerCatalogUrl).then<void>(
        (_) {},
        onError: (Object error, StackTrace _) {
          if (kDebugMode) debugPrint('sponsorblock discovery: $error');
        },
      ),
    );
  }

  static Future<String?> _prepareServers() async {
    try {
      await availableServers(Pref.blockServerCatalogUrl);
      return null;
    } catch (_) {
      return '无法获取片段节点，请检查节点目录地址或网络';
    }
  }

  static final options = Options(
    extra: {'account': const NoAccount()},
    followRedirects: true,
    headers: kDebugMode
        ? null
        : {
            'x-ext-version': BuildConfig.versionName,
          },
    validateStatus: (status) => true,
  );

  static Error getErrMsg(Response res) {
    String statusMessage = switch (res.statusCode) {
      200 => '意料之外的响应',
      400 => '参数错误',
      403 => '被自动审核机制拒绝',
      404 => '未找到数据',
      409 => '重复提交',
      429 => '提交太快（触发速率控制）',
      500 => '服务器无法获取信息',
      -1 => res.data['message'].toString(), // DioException
      _ => res.statusMessage ?? res.statusCode.toString(),
    };
    if (res.statusCode != null && res.statusCode != -1) {
      final data = res.data;
      if (res.statusCode == 200 ||
          (data is String && data.isNotEmpty && data.length < 200)) {
        statusMessage = '$statusMessage：$data';
      }
    }
    return Error(statusMessage, code: res.statusCode);
  }

  static String _api(String url, {String? server}) =>
      '${server ?? blockServer}/api/$url';

  static SponsorBlockSourceClient get _sources => SponsorBlockSourceClient(
    Request.dio,
    options: options,
    describeError: (res) => getErrMsg(res).toString(),
  );

  static Future<LoadingState<List<SegmentItemModel>>> getSkipSegments({
    required String bvid,
    required int cid,
  }) async {
    if (await _prepareServers() case final error?) return Error(error);
    final batch = await _sources.fetch(
      servers: Pref.blockServers,
      bvid: bvid,
      cid: cid,
    );
    return batch.succeeded > 0
        ? Success(batch.segments)
        : Error(batch.failures);
  }

  static Future<LoadingState<void>> voteOnSponsorTime({
    required String uuid,
    int? type,
    SegmentType? category,
    List<SegmentSourceRef> sources = const [],
  }) {
    assert((type == null) != (category == null));
    return _notifySources(
      uuid,
      sources,
      (ref) => Request().post(
        _api(SponsorBlockApi.voteOnSponsorTime, server: ref.server),
        queryParameters: {
          'UUID': ref.uuid,
          'type': ?type,
          'category': ?category?.name,
          'userID': Pref.blockUserID,
        },
        options: options,
      ),
    );
  }

  static Future<LoadingState<void>> viewedVideoSponsorTime(
    String uuid, {
    List<SegmentSourceRef> sources = const [],
  }) {
    return _notifySources(
      uuid,
      sources,
      (ref) => Request().post(
        _api(SponsorBlockApi.viewedVideoSponsorTime, server: ref.server),
        data: {'UUID': ref.uuid},
        options: options,
      ),
    );
  }

  static Future<LoadingState<void>> _notifySources(
    String uuid,
    List<SegmentSourceRef> sources,
    Future<Response<dynamic>> Function(SegmentSourceRef) send,
  ) async {
    if (await _prepareServers() case final error?) return Error(error);
    final servers = Pref.blockServers;
    final readOnly = Pref.blockServerMetadata.values
        .where((info) => info.mode == 'read-only')
        .map((info) => info.address)
        .toSet();
    final targets = sources.isEmpty
        ? [
            if (servers.isNotEmpty &&
                !readOnly.contains(servers.first) &&
                uuid.isNotEmpty)
              SegmentSourceRef(servers.first, uuid),
          ]
        : sources
              .where(
                (ref) =>
                    servers.contains(ref.server) &&
                    !readOnly.contains(ref.server) &&
                    ref.uuid.isNotEmpty,
              )
              .toSet()
              .toList();
    if (targets.isEmpty) return const Error('没有可用的原始片段来源');
    final errors = await Future.wait(
      targets.map((ref) async {
        final res = await send(ref);
        return res.statusCode == 200 ? null : '${ref.server}：${getErrMsg(res)}';
      }),
    );
    final failures = errors.whereType<String>().toList();
    return failures.isEmpty
        ? const Success(null)
        : Error('部分来源处理失败：\n${failures.join('\n')}');
  }

  static Future<LoadingState<void>> uptimeStatus({String? server}) async {
    if (server == null) {
      if (await _prepareServers() case final error?) return Error(error);
    }
    if ((server ?? blockServer).isEmpty) return const Error('未配置片段服务器');
    final res = await Request().get(
      _api('ready', server: server),
      options: options,
    );
    if (res.statusCode == 200 &&
        !(res.data is Map && res.data['ready'] == false)) {
      return const Success(null);
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<UserInfo>> userInfo(
    List<String> query, {
    String? userId,
  }) async {
    if (await _prepareServers() case final error?) return Error(error);
    if (blockServer.isEmpty) return const Error('未配置片段服务器');
    final res = await Request().get(
      _api(SponsorBlockApi.userInfo),
      queryParameters: {
        'publicUserID': SponsorBlockProtocol.publicUserId(
          userId ?? Pref.blockUserID,
        ),
        'values': jsonEncode(query),
      },
      options: options,
    );
    if (res.statusCode == 200) {
      return Success(UserInfo.fromJson(res.data));
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<SegmentSourceBatch>> postSkipSegments({
    required String bvid,
    required int cid,
    required double videoDuration,
    required List<PostSegmentModel> segments,
  }) async {
    if (await _prepareServers() case final error?) return Error(error);
    final batch = await _sources.submit(
      servers: Pref.blockServers,
      bvid: bvid,
      cid: cid,
      readOnlyServers: Pref.blockServerMetadata.values
          .where((info) => info.mode == 'read-only')
          .map((info) => info.address)
          .toSet(),
      data: {
        'videoID': bvid,
        'cid': cid.toString(),
        'userID': Pref.blockUserID,
        'userAgent': kDebugMode
            ? Constants.userAgent
            : '${Constants.appName}/${BuildConfig.versionName}',
        'videoDuration': videoDuration,
        'segments': segments
            .map(
              (item) => {
                'segment': [item.segment.first, item.segment.second],
                'category': item.category.name,
                'actionType': item.actionType.name,
              },
            )
            .toList(),
      },
    );
    return batch.succeeded > 0 ? Success(batch) : Error(batch.failures);
  }

  /// {
  ///   "bvID": string,     // B站视频BVID
  ///   "cid": string,      // 视频CID
  ///   "ytbID": string,    // YouTube视频ID
  ///   "UUID": string,     // 绑定记录的UUID（不是视频中片段的UUID，是绑定记录本身的UUID）
  ///   "votes": int,       // 绑定记录的投票数
  ///   "locked": int,      // 绑定记录是否锁定
  /// }
  /// TODO: show port video info dialog
  static Future<LoadingState<String>> getPortVideo({
    required String bvid,
    required int cid,
  }) async {
    if (await _prepareServers() case final error?) return Error(error);
    final res = await Request().get(
      _api(
        '${SponsorBlockApi.portVideo}/${SponsorBlockProtocol.hashPrefix(bvid)}',
      ),
      options: options,
    );

    if (res.statusCode == 200) {
      if (res.data case final List list) {
        for (final data in list.whereType<Map>()) {
          if (data['bvID'] == bvid &&
              data['cid']?.toString() == cid.toString() &&
              data['ytbID'] is String) {
            return Success(data['ytbID'] as String);
          }
        }
        return const Error('未找到绑定信息', code: 404);
      }
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<String>> postPortVideo({
    required String bvid,
    required int cid,
    required String ytbId,
    required int videoDuration,
  }) async {
    if (await _prepareServers() case final error?) return Error(error);
    if (blockServer.isEmpty) return const Error('未配置片段服务器');
    final metadata = Pref.blockServerMetadata;
    final writable = Pref.blockServers
        .where((server) => metadata[server]?.mode != 'read-only')
        .firstOrNull;
    if (writable == null) return const Error('目录中没有可写节点，无法提交绑定');
    final res = await Request().post(
      _api(SponsorBlockApi.portVideo, server: writable),
      data: {
        'bvID': bvid,
        'cid': cid.toString(),
        'ytbID': ytbId,
        'userID': Pref.blockUserID,
        'biliDuration': videoDuration,
        'userAgent': '${Constants.appName}/${BuildConfig.versionName}',
      },
      options: options,
    );

    if (res.statusCode == 200) {
      if (res.data case final Map<String, dynamic> data) {
        if (data['UUID'] case String uuid) {
          return Success(uuid);
        }
      }
    }
    return getErrMsg(res);
  }
}
