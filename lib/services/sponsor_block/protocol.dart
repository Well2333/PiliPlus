import 'dart:convert';

import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:crypto/crypto.dart';

/// Wire compatibility with BilibiliSponsorBlock/plugin (GPL-3.0),
/// dd3a55448a4494dc715d66c82006e907a9415432: utils/hash and segmentRequest.
abstract final class SponsorBlockProtocol {
  static String hashPrefix(String bvid) =>
      sha256.convert(utf8.encode(bvid)).toString().substring(0, 4);

  static String publicUserId(String privateId) {
    var value = privateId;
    for (var i = 0; i < 5000; i++) {
      value = sha256.convert(utf8.encode(value)).toString();
    }
    return value;
  }

  static List<SegmentItemModel> readBucket(
    Object? body, {
    required String bvid,
    required int cid,
  }) {
    if (body is! List) throw const FormatException('片段桶响应不是列表');
    final result = <SegmentItemModel>[];
    for (final bucket in body) {
      if (bucket is! Map ||
          bucket['videoID'] is! String ||
          bucket['segments'] is! List) {
        throw const FormatException('片段桶响应格式错误');
      }
      if (bucket['videoID'] != bvid) continue;
      for (final value in bucket['segments'] as List) {
        if (value is! Map) continue;
        final json = value.cast<String, dynamic>();
        if (json['cid']?.toString() != cid.toString()) continue;
        if (!const [
          'skip',
          'mute',
          'poi',
          'full',
        ].contains(json['actionType'] ?? 'skip')) {
          continue;
        }
        try {
          final item = SegmentItemModel.fromJson(json);
          if (_valid(item)) result.add(item);
        } on Object {
          // Unknown/malformed individual records cannot make valid peers unusable.
        }
      }
    }
    return result;
  }

  static List<SegmentItemModel> readSubmission(
    Object? body,
    Map<String, dynamic> submitted,
  ) {
    final drafts = submitted['segments'];
    if (body is! List || drafts is! List || body.length != drafts.length) {
      throw const FormatException('提交回执数量与片段不一致');
    }
    return List.generate(body.length, (index) {
      if (body[index] is! Map || drafts[index] is! Map) {
        throw const FormatException('提交回执格式错误');
      }
      final json = <String, dynamic>{
        ...(drafts[index] as Map).cast<String, dynamic>(),
        'cid': submitted['cid'],
        'videoDuration': submitted['videoDuration'],
        ...(body[index] as Map).cast<String, dynamic>(),
      };
      final item = SegmentItemModel.fromJson(json);
      if (!_valid(item)) throw const FormatException('提交片段范围或标识无效');
      return item;
    });
  }

  static bool _valid(SegmentItemModel item) =>
      item.segment.length == 2 &&
      item.segment[0] >= 0 &&
      item.segment[1] >= item.segment[0] &&
      item.uuid.isNotEmpty &&
      item.category.isNotEmpty;
}
