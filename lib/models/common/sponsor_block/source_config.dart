abstract final class SponsorBlockSourceConfig {
  static String normalize(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('请输入完整的 HTTP 或 HTTPS 地址，不含账号、查询参数或片段');
    }
    return uri
        .replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''))
        .toString();
  }

  static List<String> read(Object? stored) {
    final entries = stored is List
        ? stored.whereType<String>()
        : const <String>[];
    final result = <String>{};
    for (final entry in entries) {
      try {
        result.add(normalize(entry));
      } on FormatException {
        // A malformed imported entry must not make settings inaccessible.
      }
    }
    return result.toList();
  }
}

class SegmentSourceRef {
  const SegmentSourceRef(this.server, this.uuid);
  final String server;
  final String uuid;

  Map<String, String> toJson() => {'server': server, 'uuid': uuid};

  static List<SegmentSourceRef> fromJson(Object? value) => value is List
      ? value
            .whereType<Map>()
            .where((item) => item['server'] is String && item['uuid'] is String)
            .map(
              (item) => SegmentSourceRef(
                item['server'] as String,
                item['uuid'] as String,
              ),
            )
            .toList()
      : const [];

  @override
  bool operator ==(Object other) =>
      other is SegmentSourceRef && server == other.server && uuid == other.uuid;

  @override
  int get hashCode => Object.hash(server, uuid);
}
