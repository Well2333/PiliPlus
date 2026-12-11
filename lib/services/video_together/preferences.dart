import 'package:PiliPlus/services/video_together/navigation.dart';
import 'package:PiliPlus/services/video_together/mode.dart';
import 'package:PiliPlus/services/video_together/protocol.dart';
import 'package:PiliPlus/utils/storage.dart';

export 'package:PiliPlus/services/video_together/mode.dart';

abstract final class VideoTogetherPreferences {
  static const modeKey = 'togetherSyncMode';
  static const piliSyncServerKey = 'piliSyncServer';
  static const piliSyncLastRoomNameKey = 'piliSyncLastRoomName';
  static const piliPublishKey = 'piliSyncPublishLocal';
  static const piliTransportKey = 'piliSyncFollowTransport';
  static const piliPositionKey = 'piliSyncFollowPosition';
  static const piliRateKey = 'piliSyncFollowRate';
  static const piliWaitKey = 'piliSyncWaitForOthers';
  static const piliWaitSecondsKey = 'piliSyncWaitSeconds';
  static const piliThresholdKey = 'piliSyncSeekThreshold';
  static TogetherMode resolveMode(Object? value) => resolveTogetherMode(value);
  static TogetherMode get mode => resolveMode(GStorage.setting.get(modeKey));
  static const serverKey = 'videoTogetherServer';
  static const nicknameKey = 'videoTogetherNickname';
  static const navigationModeKey = 'videoTogetherNavigationMode';
  // Kept for migrating settings saved before the four-mode selector existed.
  static const autoOpenVideoKey = 'videoTogetherAutoOpenVideo';
  static const syncPlaybackRateKey = 'videoTogetherSyncPlaybackRate';
  static const bidirectionalSyncKey = 'videoTogetherBidirectionalSync';
  static const waitForLoadingKey = 'videoTogetherWaitForLoading';
  static const passwordProtectedKey = 'videoTogetherPasswordProtected';
  static const syncThresholdKey = 'videoTogetherSyncThreshold';
  static const lastRoomNameKey = 'videoTogetherLastRoomName';
  // Keep the serialized key so existing exports retain the user's choice.
  static const hidePlayerEntryWhenNotInRoomKey =
      'videoTogetherHidePlayerMenuEntry';
  static const defaultSyncThreshold = 0.5;
  static const defaultHidePlayerEntryWhenNotInRoom = true;
  static const defaultNavigationMode = VideoTogetherNavigationMode.countdown;

  static String get videoTogetherServer => GStorage.setting.get(
    serverKey,
    defaultValue: VideoTogetherProtocol.defaultServer,
  );
  static String get piliSyncServer =>
      GStorage.setting.get(piliSyncServerKey, defaultValue: '');
  static String get server =>
      mode == TogetherMode.piliSync ? piliSyncServer : videoTogetherServer;
  static String get selectedLastRoomNameKey =>
      mode == TogetherMode.piliSync ? piliSyncLastRoomNameKey : lastRoomNameKey;

  static String get nickname =>
      GStorage.setting.get(nicknameKey, defaultValue: 'PiliPlus 用户');

  static VideoTogetherNavigationMode get navigationMode =>
      defaultNavigationMode;

  static VideoTogetherNavigationMode resolveNavigationMode({
    Object? storedMode,
    Object? legacyAutoOpen,
  }) {
    if (storedMode is VideoTogetherNavigationMode) return storedMode;
    if (storedMode is String) {
      for (final mode in VideoTogetherNavigationMode.values) {
        if (mode.name == storedMode) return mode;
      }
    }
    if (storedMode is int &&
        storedMode >= 0 &&
        storedMode < VideoTogetherNavigationMode.values.length) {
      return VideoTogetherNavigationMode.values[storedMode];
    }
    if (legacyAutoOpen is bool) {
      return legacyAutoOpen
          ? VideoTogetherNavigationMode.always
          : VideoTogetherNavigationMode.never;
    }
    return defaultNavigationMode;
  }

  static bool get syncPlaybackRate => true;

  static bool get bidirectionalSync => true;

  static Future<void> setBidirectionalSync(bool value) =>
      GStorage.setting.put(bidirectionalSyncKey, value);

  static bool get waitForLoading => false;

  static bool get passwordProtected =>
      GStorage.setting.get(passwordProtectedKey, defaultValue: true);

  static double get syncThreshold => 0.5;

  static String get lastRoomName =>
      GStorage.setting.get(selectedLastRoomNameKey, defaultValue: '');

  static bool get hidePlayerEntryWhenNotInRoom => GStorage.setting.get(
    hidePlayerEntryWhenNotInRoomKey,
    defaultValue: defaultHidePlayerEntryWhenNotInRoom,
  );
}
