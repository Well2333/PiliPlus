import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/models/common/sponsor_block/source_config.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/services/sponsor_block/source_selector.dart';
import 'package:PiliPlus/services/sponsor_block/protocol.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:dio/dio.dart';

class SegmentSourceOutcome {
  const SegmentSourceOutcome(
    this.server, {
    this.segments = const [],
    this.error,
    this.alreadyExists = false,
    this.readOnly = false,
    this.responseOrder = 0,
  });
  final String server;
  final List<SegmentItemModel> segments;
  final String? error;
  final bool alreadyExists;
  final bool readOnly;
  final int responseOrder;
  bool get isSuccess => error == null && !readOnly;

  SegmentSourceOutcome received(int order) => SegmentSourceOutcome(
    server,
    segments: segments,
    error: error,
    alreadyExists: alreadyExists,
    readOnly: readOnly,
    responseOrder: order,
  );
}

class SegmentSourceBatch {
  SegmentSourceBatch(this.results)
    : segments = selectSegmentSource(
        results
            .where((item) => item.isSuccess)
            .map(
              (item) => SegmentSourceCandidate(
                item.segments,
                responseOrder: item.responseOrder,
              ),
            )
            .toList(),
      );
  final List<SegmentSourceOutcome> results;
  final List<SegmentItemModel> segments;
  int get succeeded => results.where((item) => item.isSuccess).length;
  int get writableCount => results.where((item) => !item.readOnly).length;
  int get readOnlyCount => results.length - writableCount;
  bool get complete => writableCount > 0 && succeeded == writableCount;
  String get failures => results.isEmpty
      ? '未配置片段服务器'
      : writableCount == 0
      ? '全部来源为只读，无法提交'
      : results
            .where((item) => !item.isSuccess && !item.readOnly)
            .map((item) => '${item.server}：${item.error}')
            .join('\n');
}

class SponsorBlockSourceClient {
  SponsorBlockSourceClient(
    this.dio, {
    required Options options,
    required this.describeError,
    this.timeout = const Duration(seconds: 10),
  }) : options = options.copyWith(
         extra: {...?options.extra, 'account': const NoAccount()},
       );

  final Dio dio;
  final Options options;
  final String Function(Response<dynamic>) describeError;
  final Duration timeout;

  Future<SegmentSourceBatch> fetch({
    required List<String> servers,
    required String bvid,
    required int cid,
  }) async {
    int responseOrder = 0;
    return SegmentSourceBatch(
      await Future.wait([
        for (final server in servers)
          _request(
            server,
            bvid: bvid,
            cid: cid,
          ).then((result) => result.received(responseOrder++)),
      ]),
    );
  }

  Future<SegmentSourceBatch> submit({
    required List<String> servers,
    required String bvid,
    required int cid,
    required Map<String, dynamic> data,
    Set<String> readOnlyServers = const {},
  }) async {
    int responseOrder = 0;
    return SegmentSourceBatch(
      await Future.wait([
        for (final server in servers)
          readOnlyServers.contains(server)
              ? Future.value(SegmentSourceOutcome(server, readOnly: true))
              : _request(
                  server,
                  bvid: bvid,
                  cid: cid,
                  data: data,
                ).then((result) => result.received(responseOrder++)),
      ]),
    );
  }

  Future<SegmentSourceOutcome> _request(
    String server, {
    required String bvid,
    required int cid,
    Map<String, dynamic>? data,
  }) async {
    final token = CancelToken();
    try {
      final res = await dio
          .request<dynamic>(
            data == null
                ? '$server/api/${SponsorBlockApi.skipSegments}/${SponsorBlockProtocol.hashPrefix(bvid)}'
                : '$server/api/${SponsorBlockApi.skipSegments}',
            data: data == null ? null : Map<String, dynamic>.from(data),
            options: options.copyWith(method: data == null ? 'GET' : 'POST'),
            cancelToken: token,
          )
          .timeout(
            timeout,
            onTimeout: () {
              token.cancel('片段服务器请求超时');
              throw const FormatException('请求超时');
            },
          );
      if (data == null && res.statusCode == 404) {
        return SegmentSourceOutcome(server);
      }
      if (data != null && res.statusCode == 409) {
        // Retrying a partially successful batch must not count duplicates as a
        // fresh failure, nor send the same segment to a healthy source forever.
        final existing = await _request(server, bvid: bvid, cid: cid);
        final submitted = data['segments'];
        bool matches(SegmentItemModel item, Object? value) {
          if (value is! Map || value['segment'] is! List) return false;
          final range = value['segment'] as List;
          if (range.length != 2 || range.any((value) => value is! num)) {
            return false;
          }
          return item.category == value['category'] &&
              (item.actionType ?? 'skip') == (value['actionType'] ?? 'skip') &&
              item.segment[0] == ((range[0] as num) * 1000).round() &&
              item.segment[1] == ((range[1] as num) * 1000).round();
        }

        final confirmed =
            existing.isSuccess &&
            submitted is List &&
            submitted.every(
              (value) => existing.segments.any((item) => matches(item, value)),
            );
        if (!confirmed) {
          return SegmentSourceOutcome(
            server,
            error: '服务器报告重复，但未能确认全部片段，请检查该来源',
          );
        }
        return SegmentSourceOutcome(
          server,
          segments: existing.segments
              .where((item) => submitted.any((value) => matches(item, value)))
              .toList(),
          alreadyExists: true,
        );
      }
      if (res.statusCode != 200) {
        return SegmentSourceOutcome(server, error: describeError(res));
      }
      final segments = data == null
          ? SponsorBlockProtocol.readBucket(res.data, bvid: bvid, cid: cid)
          : SponsorBlockProtocol.readSubmission(res.data, data);
      for (final item in segments) {
        item.sources = [SegmentSourceRef(server, item.uuid)];
      }
      return SegmentSourceOutcome(server, segments: segments);
    } on DioException catch (e) {
      return SegmentSourceOutcome(
        server,
        error: e.response == null
            ? '网络连接失败（${e.type.name}）'
            : describeError(e.response!),
      );
    } catch (e) {
      return SegmentSourceOutcome(
        server,
        error: e is FormatException ? e.message : '片段响应格式错误',
      );
    }
  }
}
