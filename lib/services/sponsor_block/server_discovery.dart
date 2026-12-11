import 'package:PiliPlus/services/sponsor_block/server_catalog.dart';

class ServerDiscoveryResult {
  const ServerDiscoveryResult(
    this.catalog, {
    this.fromCache = false,
    this.error,
  });
  final ServerCatalog catalog;
  final bool fromCache;
  final String? error;
}

/// Share startup/first-request discovery and persist only successful directories.
class ServerNodeDiscovery {
  ServerNodeDiscovery({
    required this.load,
    required this.cached,
    required this.save,
  });
  final Future<ServerCatalog> Function(String) load;
  final List<CatalogServer> Function() cached;
  final Future<void> Function(String, ServerCatalog) save;
  Future<ServerDiscoveryResult>? _pending;
  String? _pendingAddress;

  Future<ServerDiscoveryResult> ensureReady(String address) {
    if (_pending case final pending?) return pending;
    final nodes = cached();
    return nodes.isEmpty
        ? refresh(address)
        : Future.value(
            ServerDiscoveryResult(ServerCatalog(nodes), fromCache: true),
          );
  }

  Future<ServerDiscoveryResult> refresh(String address) {
    if (_pending case final pending?) {
      if (_pendingAddress == address) return pending;
      // A changed directory waits for the active update; no stale late overwrite.
      return pending.then(
        (_) => refresh(address),
        onError: (Object _, StackTrace _) => refresh(address),
      );
    }
    _pendingAddress = address;
    return _pending = _refresh(address).whenComplete(() {
      _pending = null;
      _pendingAddress = null;
    });
  }

  Future<ServerDiscoveryResult> _refresh(String address) async {
    try {
      final catalog = await load(address);
      if (catalog.servers.isEmpty) throw const FormatException('节点目录为空');
      await save(address, catalog);
      return ServerDiscoveryResult(catalog);
    } catch (error) {
      final nodes = cached();
      final message = error is FormatException
          ? error.message
          : '节点目录更新失败，请检查网络';
      if (nodes.isEmpty) throw FormatException(message);
      return ServerDiscoveryResult(
        ServerCatalog(nodes),
        fromCache: true,
        error: message,
      );
    }
  }
}
