import 'dart:convert';

import 'package:PiliPlus/models/common/sponsor_block/source_config.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:dio/dio.dart';

/// Formats and limits follow plugin/src/config/serverImport.ts (GPL-3.0).
const sponsorBlockCatalogUrl =
    'https://nkbe.top/bilisponsorblock/servers.v4.json';
const sponsorBlockCatalogFallback =
    'https://raw.githubusercontent.com/BilibiliSponsorBlock/server_list/main/data/servers.json';

class CatalogServer {
  const CatalogServer(
    this.address, {
    this.role = '',
    this.region = '',
    this.mode = '',
    this.provider = '',
  });
  final String address;
  final String role;
  final String region;
  final String mode;
  final String provider;
  String get description => [
    if (role == 'primary') '主节点' else if (role == 'mirror') '镜像',
    region,
    mode == 'read-only'
        ? '只读'
        : mode == 'upstream-first'
        ? '优先上游'
        : mode == 'read-write'
        ? '可读写'
        : '',
    provider,
  ].where((value) => value.isNotEmpty).join(' · ');
  Map<String, String> toJson() => {
    'address': address,
    'role': role,
    'region': region,
    'mode': mode,
    'provider': provider,
  };
  static CatalogServer fromJson(Map value) => CatalogServer(
    SponsorBlockSourceConfig.normalize(value['address'] as String),
    role: _text(value['role'], 32),
    region: _text(value['region'], 32),
    mode: _text(value['mode'], 32),
    provider: _text(value['provider'], 80),
  );
  static String _text(Object? value, int max) => value is String
      ? value.trim().substring(0, value.trim().length.clamp(0, max))
      : '';
}

class ServerCatalog {
  const ServerCatalog(this.servers, {this.sourceUrl});
  final List<CatalogServer> servers;
  final String? sourceUrl;

  static const maxBytes = 64 * 1024;

  static ServerCatalog parse(String text) {
    if (utf8.encode(text).length > maxBytes) {
      throw const FormatException('服务器目录超过 64 KiB');
    }
    Object? data;
    try {
      data = jsonDecode(text.replaceFirst('\uFEFF', '').trim());
    } on FormatException {
      data = text.trim().split(RegExp(r'[\s,]+'));
    }
    List values;
    bool catalog = false;
    if (data is List) {
      values = data;
    } else if (data is Map && data['servers'] is List) {
      values = data['servers'] as List;
      catalog = true;
    } else if (data is Map && data['primary'] is String) {
      if (data['mirrors'] != null && data['mirrors'] is! List) {
        throw const FormatException('备用地址格式错误');
      }
      values = [data['primary'], ...?data['mirrors'] as List?];
    } else {
      final nodes = data is Map
          ? data['nodes'] ??
                (data['data'] is Map ? data['data']['nodes'] : null)
          : null;
      if (nodes is! List) throw const FormatException('不支持的服务器目录格式');
      values = nodes
          .map((node) => node is Map ? node['address'] : null)
          .toList();
    }
    if (values.isEmpty || values.length > 32) {
      throw const FormatException('目录须包含 1 至 32 个服务器');
    }
    final entries = <String, CatalogServer>{};
    for (final value in values) {
      final address = catalog && value is Map ? value['url'] : value;
      if (address is! String || address.length > 2048) {
        throw const FormatException('目录包含无效地址');
      }
      final normalized = SponsorBlockSourceConfig.normalize(address);
      final meta = catalog && value is Map ? value : const {};
      final provider = meta['provider'];
      entries.putIfAbsent(
        normalized,
        () => CatalogServer(
          normalized,
          role: meta['role'] == 'primary'
              ? 'primary'
              : catalog
              ? 'mirror'
              : '',
          region: CatalogServer._text(meta['region'], 32),
          mode:
              const [
                'read-write',
                'read-only',
                'upstream-first',
              ].contains(meta['mode'])
              ? meta['mode'] as String
              : '',
          provider: provider is Map
              ? CatalogServer._text(provider['name'], 80)
              : '',
        ),
      );
    }
    final servers = entries.values.toList();
    if (catalog) {
      return ServerCatalog([
        ...servers.where((entry) => entry.role == 'primary'),
        ...servers.where((entry) => entry.role != 'primary'),
      ]);
    }
    return ServerCatalog(servers);
  }
}

class ServerCatalogClient {
  ServerCatalogClient(this.dio, {this.timeout = const Duration(seconds: 10)});
  final Dio dio;
  final Duration timeout;

  Future<ServerCatalog> load(String address) {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !uri.path.toLowerCase().endsWith('.json')) {
      throw const FormatException('请输入 HTTP/HTTPS 的 JSON 目录地址，不含账号或片段');
    }
    Future<ServerCatalog> attempt(Uri target, Duration budget) {
      final token = CancelToken();
      return _load(target, token).timeout(
        budget,
        onTimeout: () {
          token.cancel('目录请求超时');
          throw const FormatException('拉取服务器目录超时');
        },
      );
    }

    if (uri.toString() != sponsorBlockCatalogUrl) return attempt(uri, timeout);
    final half = Duration(milliseconds: timeout.inMilliseconds ~/ 2);
    return attempt(uri, half).catchError(
      (Object _) => attempt(Uri.parse(sponsorBlockCatalogFallback), half),
    );
  }

  Future<ServerCatalog> _load(Uri uri, CancelToken token) async {
    final response = await dio.get<ResponseBody>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
        headers: {'accept-encoding': 'identity'},
        extra: {'account': const NoAccount()},
      ),
      cancelToken: token,
    );
    if (response.statusCode != 200 || response.data == null) {
      token.cancel('目录读取失败');
      throw FormatException('拉取失败（HTTP ${response.statusCode}）');
    }
    final chunks = <int>[];
    await for (final chunk in response.data!.stream) {
      if (chunks.length + chunk.length > ServerCatalog.maxBytes) {
        token.cancel('目录过大');
        throw const FormatException('服务器目录超过 64 KiB');
      }
      chunks.addAll(chunk);
    }
    final parsed = ServerCatalog.parse(utf8.decode(chunks));
    return ServerCatalog(parsed.servers, sourceUrl: uri.toString());
  }
}
