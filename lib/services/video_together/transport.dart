import 'package:PiliPlus/services/video_together/models.dart';

abstract interface class TogetherTransport {
  bool get isConnected;
  bool get isConnecting;
  Duration get messageSilence;
  double get serverNow;
  Future<void> connect();
  Future<void> disconnect();
  Future<VideoTogetherRoom> joinRoom({
    required String roomName,
    required String password,
  });
  Future<VideoTogetherRoom>? updateRoom({
    required String tempUser,
    required String password,
    required String roomName,
    required double playbackRate,
    required double currentTime,
    required bool paused,
    required String url,
    required double lastUpdateClientTime,
    required double duration,
    required bool isProtected,
    required String videoTitle,
    bool waitForResponse = false,
  });
  void updateMember({
    required String roomName,
    required String password,
    required String userId,
    required bool isLoading,
    required String currentUrl,
  });
  void sendTextMessage({required String sender, required String text});
}
