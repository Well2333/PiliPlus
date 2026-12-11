import 'package:PiliPlus/services/video_together/session.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class TogetherSyncOverlay extends StatelessWidget {
  const TogetherSyncOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Positioned(
        top: MediaQuery.paddingOf(context).top + 58,
        left: 16,
        right: 16,
        child: IgnorePointer(
          child: Obx(() {
            final session = VideoTogetherSession.instance;
            final warning = session.networkWarning.value;
            final text = warning ?? session.syncNotice.value;
            if (text == null) return const SizedBox.shrink();
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Material(
                  color: warning == null
                      ? const Color(0xCC000000)
                      : const Color(0xEE8A3B00),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          warning == null
                              ? Icons.sync
                              : Icons.warning_amber_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            text,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    ],
  );
}
