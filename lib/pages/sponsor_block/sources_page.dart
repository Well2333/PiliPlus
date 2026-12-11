import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';
import 'package:PiliPlus/services/sponsor_block/server_discovery.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

class SponsorBlockSourcesPage extends StatefulWidget {
  const SponsorBlockSourcesPage({super.key, this.refreshNodes});
  final Future<ServerDiscoveryResult> Function(String)? refreshNodes;
  @override
  State<SponsorBlockSourcesPage> createState() =>
      _SponsorBlockSourcesPageState();
}

class _SponsorBlockSourcesPageState extends State<SponsorBlockSourcesPage> {
  late final _controller = TextEditingController(
    text: Pref.blockServerCatalogUrl,
  );
  late List<CatalogServer> _servers = [
    for (final server in Pref.blockServers)
      Pref.blockServerMetadata[server] ?? CatalogServer(server),
  ];
  final _status = <String, String>{};
  bool _loading = false;
  bool _checking = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refresh(initial: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool initial = false}) async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final result =
          await (widget.refreshNodes ??
              (initial
                  ? SponsorBlock.availableServers
                  : SponsorBlock.refreshServers))(_controller.text.trim());
      if (!mounted) return;
      setState(() {
        _servers = result.catalog.servers;
        _status.clear();
        _message = result.error != null
            ? '目录更新失败，继续使用上次成功获取的节点。${result.error ?? ''}'
            : result.fromCache
            ? '已载入 ${_servers.length} 个缓存节点'
            : '已更新 ${_servers.length} 个节点${result.catalog.sourceUrl == sponsorBlockCatalogFallback ? '（使用 GitHub 备用目录）' : ''}';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = error is FormatException
              ? error.message
              : '目录更新失败，请检查地址或网络',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _status.clear();
    });
    await Future.wait(
      _servers.map((server) async {
        final result = await SponsorBlock.uptimeStatus(server: server.address);
        if (mounted) {
          setState(
            () => _status[server.address] = result.isSuccess
                ? '连接正常'
                : '连接失败：$result',
          );
        }
      }),
    );
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) => SimpleScaffold(
    appBar: AppBar(title: const Text('片段来源服务器')),
    body: Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            '启动时自动从目录更新节点，并发拉取全部节点的片段。固定按点赞量最多 → 标记总覆盖时长最长 → 最先响应选择来源。提交并发请求全部可写节点。',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _controller,
            enabled: !_loading,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '节点目录地址',
              helperText: '成功更新后保存；更新失败沿用上次成功获取的节点',
            ),
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _loading || _checking ? null : _refresh,
              child: Text(_loading ? '更新中…' : '立即更新节点'),
            ),
            TextButton(
              onPressed: _loading || _checking || _servers.isEmpty
                  ? null
                  : _check,
              child: Text(_checking ? '检查中…' : '检查全部连接'),
            ),
          ],
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_message!),
          ),
        const Divider(height: 1),
        Expanded(
          child: _servers.isEmpty
              ? const Center(child: Text('尚未获取节点，请更新目录'))
              : ListView(
                  children: [
                    for (final server in _servers)
                      ListTile(
                        title: Text(Uri.parse(server.address).host),
                        subtitle: Text(
                          [
                            server.address,
                            if (server.description.isNotEmpty)
                              server.description,
                            if (_status[server.address] != null)
                              _status[server.address]!,
                          ].join('\n'),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
}
