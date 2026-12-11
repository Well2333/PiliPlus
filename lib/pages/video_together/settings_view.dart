import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/services/pilisync/client.dart';
import 'package:PiliPlus/pages/setting/widgets/select_dialog.dart';
import 'package:PiliPlus/services/video_together/preferences.dart';
import 'package:PiliPlus/services/video_together/protocol.dart';
import 'package:PiliPlus/services/video_together/session.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class VideoTogetherSettingsPage extends StatefulWidget {
  const VideoTogetherSettingsPage({super.key, this.showAppBar = true});

  final bool showAppBar;

  @override
  State<VideoTogetherSettingsPage> createState() =>
      _VideoTogetherSettingsPageState();
}

class _VideoTogetherSettingsPageState extends State<VideoTogetherSettingsPage> {
  late final TextEditingController _serverController;
  late TogetherMode _mode;
  late final Map<TogetherMode, String> _servers;
  late final TextEditingController _nicknameController;
  late bool _passwordProtected;
  late bool _hidePlayerEntryWhenNotInRoom;

  @override
  void initState() {
    super.initState();
    _mode = VideoTogetherPreferences.mode;
    _servers = {
      TogetherMode.videoTogether: VideoTogetherPreferences.videoTogetherServer,
      TogetherMode.piliSync: VideoTogetherPreferences.piliSyncServer,
    };
    _serverController = TextEditingController(
      text: VideoTogetherPreferences.server,
    );
    _nicknameController = TextEditingController(
      text: VideoTogetherPreferences.nickname,
    );
    _passwordProtected = VideoTogetherPreferences.passwordProtected;
    _hidePlayerEntryWhenNotInRoom =
        VideoTogetherPreferences.hidePlayerEntryWhenNotInRoom;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('同步模式'),
          subtitle: Text(
            _mode == TogetherMode.videoTogether
                ? 'VideoTogether（默认）'
                : '同频（PiliSync）',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _selectMode,
        ),
        TextField(
          controller: _serverController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: '服务器地址',
            helperText: _mode == TogetherMode.videoTogether
                ? 'VideoTogether 兼容服务器'
                : '填写你部署的同频服务地址',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _resetServer,
                icon: const Icon(Icons.restore),
                label: Text(
                  _mode == TogetherMode.videoTogether ? '恢复默认' : '清空地址',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _testServer,
                icon: const Icon(Icons.network_check),
                label: const Text('测试连接'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _nicknameController,
          maxLength: 32,
          decoration: const InputDecoration(
            labelText: '文字消息显示名称',
            border: OutlineInputBorder(),
          ),
        ),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              '加入房间后自动同步播放、暂停、进度与倍速。同频误差目标为0.5秒；小偏差由慢端分档追赶，超过6秒由快端返回。加载问题会提示所有成员。',
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('未加入房间时隐藏'),
          subtitle: const Text('加入房间后，视频操作栏中的“一起看”入口始终显示'),
          value: _hidePlayerEntryWhenNotInRoom,
          onChanged: (value) =>
              setState(() => _hidePlayerEntryWhenNotInRoom = value),
        ),
        if (_mode == TogetherMode.videoTogether)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('密码保护房间'),
            subtitle: const Text('无密码房间仍可创建；关闭后加入者无需密码读取状态'),
            value: _passwordProtected,
            onChanged: (value) => setState(() => _passwordProtected = value),
          ),
        const Text('模式和服务器地址用于下次入房。同步行为统一执行；房间密码不写入设置或日志。'),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.save_outlined),
          label: const Text('保存设置'),
        ),
      ],
    );

    if (!widget.showAppBar) return body;
    return SimpleScaffold(
      appBar: AppBar(title: const Text('一起看设置')),
      body: body,
    );
  }

  void _resetServer() {
    _serverController.text = _mode == TogetherMode.videoTogether
        ? VideoTogetherProtocol.defaultServer
        : '';
  }

  Future<void> _selectMode() async {
    final result = await showDialog<TogetherMode>(
      context: context,
      builder: (context) => SelectDialog<TogetherMode>(
        title: '同步模式',
        value: _mode,
        values: const [
          (TogetherMode.videoTogether, 'VideoTogether（默认）'),
          (TogetherMode.piliSync, '同频（PiliSync）'),
        ],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _servers[_mode] = _serverController.text;
      _mode = result;
      _serverController.text = _servers[result]!;
    });
  }

  Future<void> _testServer() async {
    try {
      final base = VideoTogetherProtocol.serverUri(_serverController.text);
      if (_mode == TogetherMode.piliSync) {
        PiliSyncClient.socketUri(_serverController.text);
      }
      final uri = _mode == TogetherMode.videoTogether
          ? VideoTogetherProtocol.timestampUri(_serverController.text)
          : base.replace(path: '${base.path}/health');
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      try {
        final response = await dio.getUri<Map<String, dynamic>>(uri);
        final data = response.data;
        final compatible = _mode == TogetherMode.videoTogether
            ? (data?['timestamp'] is num)
            : (data?['service'] == 'pilisync' && data?['protocolVersion'] == 3);
        if (compatible) {
          SmartDialog.showToast('服务器连接成功');
        } else {
          throw const FormatException('服务器响应与所选同步模式不匹配');
        }
      } finally {
        dio.close();
      }
    } catch (error) {
      SmartDialog.showToast('连接失败：$error');
    }
  }

  Future<void> _save() async {
    try {
      final server = VideoTogetherProtocol.serverUri(_serverController.text)
          .toString();
      if (_mode == TogetherMode.piliSync) PiliSyncClient.socketUri(server);
      _servers[_mode] = server;
      final nickname = _nicknameController.text.trim();
      await GStorage.setting.putAll({
        VideoTogetherPreferences.modeKey: _mode.name,
        VideoTogetherPreferences.serverKey:
            _servers[TogetherMode.videoTogether],
        VideoTogetherPreferences.piliSyncServerKey:
            _servers[TogetherMode.piliSync],
        VideoTogetherPreferences.nicknameKey: nickname.isEmpty
            ? 'PiliPlus 用户'
            : nickname,
        VideoTogetherPreferences.passwordProtectedKey: _passwordProtected,
        VideoTogetherPreferences.hidePlayerEntryWhenNotInRoomKey:
            _hidePlayerEntryWhenNotInRoom,
      });
      VideoTogetherSession.instance.refreshPreferences();
      SmartDialog.showToast('设置已保存');
      if (widget.showAppBar) Get.back();
    } catch (error) {
      SmartDialog.showToast(error.toString());
    }
  }
}
