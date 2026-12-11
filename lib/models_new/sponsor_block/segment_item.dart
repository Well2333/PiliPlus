import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/source_config.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

class SegmentItemModel {
  String? cid;
  String category;
  String? actionType;
  List<int> segment;
  String uuid;
  num? videoDuration;
  int? votes;
  List<SegmentSourceRef> sources;

  SegmentItemModel({
    this.cid,
    required this.category,
    this.actionType,
    required this.segment,
    required this.uuid,
    this.videoDuration,
    this.votes,
    this.sources = const [],
  });

  factory SegmentItemModel.fromJson(Map<String, dynamic> json) =>
      SegmentItemModel(
        cid: json["cid"]?.toString(),
        category: json["category"],
        actionType: json["actionType"],
        segment: _readRange(json["segment"]),
        uuid: json["UUID"],
        videoDuration: json["videoDuration"] == null
            ? null
            : (json["videoDuration"] as num) * 1000,
        votes: json["votes"],
      );

  static List<int> _readRange(Object? value) {
    if (value is! List ||
        value.isEmpty ||
        value.length > 2 ||
        value.any((item) => item is! num || !item.isFinite)) {
      throw const FormatException('片段时间格式错误');
    }
    final range = value.map((item) => ((item as num) * 1000).round()).toList();
    if (range.length == 1) range.add(range.first);
    return range;
  }

  factory SegmentItemModel.fromPgcJson(
    Map<String, dynamic> json,
    num? videoDuration,
  ) => SegmentItemModel(
    category: switch (json['clipType']) {
      'CLIP_TYPE_OP' => SegmentType.intro.name,
      'CLIP_TYPE_ED' => SegmentType.outro.name,
      _ => SegmentType.sponsor.name,
    },
    segment: [
      ((json['start'] as num) * 1000).round(),
      ((json['end'] as num) * 1000).round(),
    ],
    uuid: '',
    videoDuration: videoDuration,
  );

  Map<String, dynamic> toJson() => {
    'cid': ?cid,
    'category': category,
    'actionType': ?actionType,
    'segment': segment,
    'UUID': uuid,
    'videoDuration': ?videoDuration,
    'votes': ?votes,
    if (sources.isNotEmpty)
      'sources': sources.map((item) => item.toJson()).toList(),
  };

  factory SegmentItemModel.fromNormalizedJson(Map<String, dynamic> json) =>
      SegmentItemModel(
        cid: json["cid"]?.toString(),
        category: json["category"],
        actionType: json["actionType"],
        segment: (json["segment"] as List).fromCast<int>(),
        uuid: json["UUID"],
        videoDuration: json["videoDuration"],
        votes: json["votes"],
        sources: SegmentSourceRef.fromJson(json['sources']),
      );

  static List<SegmentItemModel>? fromCache(dynamic segments) {
    if (segments == null) return null;
    try {
      return (segments as List?)
          ?.map((e) => SegmentItemModel.fromNormalizedJson(e))
          .toList();
    } catch (_) {
      if (kDebugMode) rethrow;
    }
    return null;
  }
}
