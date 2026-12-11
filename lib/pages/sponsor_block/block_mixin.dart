import 'dart:async' show StreamSubscription, Timer;

import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/services/sponsor_block/playback_policy.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

mixin BlockConfigMixin {
  late final pgcSkipType = Pref.pgcSkipType;
  late final enablePgcSkip = pgcSkipType != SkipType.disable;
  late final enableSponsorBlock = Pref.enableSponsorBlock;
  late final enableBlock = enableSponsorBlock || enablePgcSkip;
  late final blockColor = Pref.blockColor;
  late final blockLimit = Pref.blockLimit * 1000;
  late final blockSettings = Pref.blockSettings;
  late final enableList = blockSettings
      .where((item) => item.second != SkipType.disable)
      .map((item) => item.first.name)
      .toSet();

  Color _getColor(SegmentType segment) => blockColor[segment.index];
}

mixin BlockMixin on GetxController {
  BlockConfigMixin get blockConfig;
  StreamSubscription<Duration>? _blockListener;
  final _blockPolicy = SegmentPlaybackPolicy();
  final _muteState = SegmentMuteState();
  final _stateSubscriptions = <StreamSubscription>[];
  int _blockGeneration = 0;
  int? _ownSeekTarget;
  Player? _boundBlockPlayer;
  bool _volumeBusy = false;
  final _handledPrompts = <SegmentModel>{};
  final _trackedBlocks = <SegmentModel>{};
  Stream<Duration>? get blockSeekRequests => null;
  StreamSubscription<Duration>? get blockListener => _blockListener;
  late final List<SegmentModel> _segmentList = <SegmentModel>[];
  late final RxList<Segment> segmentProgressList = <Segment>[].obs;

  Timer? _skipTimer;
  late final listKey = GlobalKey<AnimatedListState>();
  late final List<Object> listData = [];

  RxString? get videoLabel => null;
  Player? get player;
  bool get autoPlay;
  int? get timeLength;
  bool get preInitPlayer;
  int get currPosInMilliseconds;
  bool get isFullScreen => false;

  bool get isUgc;
  bool get isFileSource => false;
  late final isBlock = isUgc || !blockConfig.enablePgcSkip;

  Future<void> querySponsorBlock({
    required String bvid,
    required int cid,
  }) async {
    resetBlock();
    final generation = _blockGeneration;
    final result = await SponsorBlock.getSkipSegments(bvid: bvid, cid: cid);
    if (isClosed || generation != _blockGeneration) return;
    switch (result) {
      case Success<List<SegmentItemModel>>(:final response):
        handleSBData(response);
      case Error(:final code) when code != 404:
        SmartDialog.showToast('空降助手拉取失败，请在片段来源服务器中检查连接');
        if (kDebugMode) {
          debugPrint('sponsorblock: $result');
        }
      default:
    }
  }

  Future<void> initSkip() {
    final current = player;
    if (isClosed || current == null || _segmentList.isEmpty) {
      return Future.value();
    }
    cancelBlockListener();
    _boundBlockPlayer = current;
    _blockListener = current.stream.position.listen(_onPosChanged);
    _stateSubscriptions.addAll([
      current.stream.playing.listen(
        (_) => _onPosChanged(current.state.position),
      ),
      current.stream.buffering.listen(
        (_) => _onPosChanged(current.state.position),
      ),
    ]);
    final seekRequests = blockSeekRequests;
    if (seekRequests != null) {
      _stateSubscriptions.add(
        seekRequests.listen((target) {
          if (_ownSeekTarget == target.inMilliseconds) return;
          _blockPolicy.userSeek(
            target.inMilliseconds,
            _segmentList,
            skipOnSeek: Pref.blockSkipOnSeek,
          );
        }),
      );
    }
    _onPosChanged(current.state.position);
    return Future.value();
  }

  void _onPosChanged(Duration position) {
    final current = player;
    if (isClosed || current == null || !identical(current, _boundBlockPlayer)) {
      return;
    }
    final plan = _blockPolicy.evaluate(
      _segmentList,
      position: position.inMilliseconds,
      playing: current.state.playing,
      buffering: current.state.buffering,
    );
    for (final item in plan.confirmed) {
      item.hasSkipped = true;
      if (_trackedBlocks.add(item)) _skipToast(item);
    }
    for (final item in [...listData].whereType<SegmentModel>()) {
      if (!plan.prompts.contains(item)) _removePrompt(item);
    }
    for (final item in plan.prompts) {
      onAddItem(item);
    }
    if (!_volumeBusy) {
      final owned = _muteState.owned;
      final target = _muteState.update(
        current: current.state.volume,
        active: plan.mute.isNotEmpty,
        canStart: current.state.playing && !current.state.buffering,
      );
      if (owned && !_muteState.owned && plan.mute.isNotEmpty) {
        _blockPolicy.releaseMute(plan.mute);
      }
      if (target != null) _setBlockVolume(current, target);
      if (_muteState.applied && plan.mute.isNotEmpty) {
        _blockPolicy.confirmMute(plan.mute);
        for (final item in plan.mute) {
          if (_trackedBlocks.add(item)) _skipToast(item);
        }
      }
    }
    if (plan.seek case final target?) {
      _blockPolicy.beginSeek(target, plan.skipped);
      _seekForBlock(current, target);
    }
  }

  Future<void> _setBlockVolume(Player current, double target) async {
    final generation = _blockGeneration;
    _volumeBusy = true;
    bool failed = false;
    try {
      await current.setVolume(target);
    } catch (_) {
      failed = true;
      if (generation == _blockGeneration) _muteState.clear();
    } finally {
      if (generation == _blockGeneration) {
        _volumeBusy = false;
        if (!failed && !isClosed && identical(current, player)) {
          _onPosChanged(current.state.position);
        }
      }
    }
  }

  Future<void> _seekForBlock(Player current, int target) async {
    final generation = _blockGeneration;
    bool failed = false;
    _ownSeekTarget = target;
    try {
      await seekTo(Duration(milliseconds: target));
    } catch (_) {
      failed = true;
      if (generation == _blockGeneration) _blockPolicy.cancelSeek();
    } finally {
      if (generation == _blockGeneration) {
        _ownSeekTarget = null;
        if (!failed && identical(current, player)) {
          _onPosChanged(current.state.position);
        }
      }
    }
  }

  void _removePrompt(SegmentModel item) {
    final index = listData.indexOf(item);
    if (index < 0) return;
    listData.removeAt(index);
    listKey.currentState?.removeItem(
      index,
      (context, animation) => buildItem(item, animation),
    );
  }

  void handleSBData(List<SegmentItemModel> list) {
    if (isClosed) return;

    if (list.isNotEmpty) {
      try {
        final duration = list.first.videoDuration ?? timeLength!;
        // segmentList
        _segmentList.addAll(
          list
              .where(
                (item) =>
                    blockConfig.enableList.contains(item.category) &&
                    item.segment[1] >= item.segment[0],
              )
              .map(
                (item) {
                  final segmentModel = SegmentModel.fromItemModel(
                    item,
                    isBlock ? blockConfig : null,
                  );
                  if (segmentModel.actionType == ActionType.full) {
                    videoLabel?.value +=
                        '${videoLabel!.value.isNotEmpty ? '/' : ''}${segmentModel.segmentType.title}';
                  }

                  return segmentModel;
                },
              ),
        );

        // _segmentProgressList
        segmentProgressList.clear();
        segmentProgressList.addAll(
          _segmentList.map((e) {
            double start = (e.segment.$1 / duration).clamp(0.0, 1.0);
            double end = (e.segment.$2 / duration).clamp(0.0, 1.0);
            return Segment(
              start: start,
              end: end,
              color: blockConfig._getColor(e.segmentType),
            );
          }),
        );

        if (_blockListener == null && (autoPlay || preInitPlayer)) {
          initSkip();
        }
      } catch (e) {
        if (kDebugMode) debugPrint('failed to parse sponsorblock: $e');
      }
    }
  }

  void onAddItem(Object item) {
    if (listData.contains(item)) return;
    listData.insert(0, item);
    listKey.currentState?.insertItem(0);
    if (item is SegmentModel) return;
    _skipTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
      final index = listData.lastIndexWhere((item) => item is! SegmentModel);
      if (index >= 0) {
        onRemoveItem(index, listData[index]);
      } else {
        _stopSkipTimer();
      }
    });
  }

  void onRemoveItem(int index, Object item) {
    if (item is SegmentModel) {
      if (!_handledPrompts.remove(item)) _blockPolicy.dismiss(item);
      _removePrompt(item);
      return;
    }
    EasyThrottle.throttle(
      'onRemoveItem',
      const Duration(milliseconds: 500),
      () {
        try {
          listData.removeAt(index);
          if (listData.isEmpty) {
            _stopSkipTimer();
          }
          listKey.currentState?.removeItem(
            index,
            (context, animation) => buildItem(item, animation),
          );
        } catch (_) {}
      },
    );
  }

  Widget buildItem(Object item, Animation<double> animation) =>
      throw UnimplementedError();

  void _stopSkipTimer() {
    if (_skipTimer != null) {
      _skipTimer!.cancel();
      _skipTimer = null;
    }
  }

  Future<void>? seekTo(Duration duration);

  void _skipToast(SegmentModel item) {
    if (Pref.blockToast) {
      _showBlockToast(
        '${item.actionType == ActionType.poi
            ? '已空降至'
            : item.actionType == ActionType.mute
            ? '已静音'
            : '已跳过'}${item.segmentType.shortTitle}片段',
      );
    }
    if (isBlock && Pref.blockTrack) {
      SponsorBlock.viewedVideoSponsorTime(item.uuid, sources: item.sources);
    }
  }

  Future<void> onSkip(SegmentModel item, {bool isSkip = true}) async {
    try {
      if (item.actionType == ActionType.full) return;
      if (isSkip && listData.contains(item)) _handledPrompts.add(item);
      if (isSkip && item.actionType == ActionType.mute) {
        _blockPolicy.toggleMute(item);
        if (player case final current?) _onPosChanged(current.state.position);
        _showBlockToast('已切换${item.segmentType.shortTitle}片段静音');
        return;
      }
      final target = isSkip && item.actionType == ActionType.skip
          ? item.segment.$2
          : item.segment.$1;
      if (!isSkip) {
        _blockPolicy.userSeek(target, _segmentList, skipOnSeek: false);
      }
      if (isSkip) _blockPolicy.beginSeek(target, [item]);
      if (player case final current?) await _seekForBlock(current, target);
      if (!isSkip) {
        _showBlockToast('已跳至${item.segmentType.shortTitle}');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('failed to skip: $e');
      if (isSkip) {
        _showBlockToast('${item.segmentType.shortTitle}片段跳过失败');
      } else {
        _showBlockToast('跳转失败');
      }
    }
  }

  void _showBlockToast(String msg) {
    SmartDialog.showToast(
      msg,
      alignment: isFullScreen ? const Alignment(0, 0.7) : null,
    );
  }

  void _showVoteDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: [
          DialogOption(
            child: const Text('赞成票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment, 1);
            },
          ),
          DialogOption(
            child: const Text('反对票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment, 0);
            },
          ),
          DialogOption(
            child: const Text('更改类别', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _showCategoryDialog(segment);
            },
          ),
        ],
      ),
    );
  }

  void _doVote(SegmentModel segment, int type) =>
      SponsorBlock.voteOnSponsorTime(
        uuid: segment.uuid,
        sources: segment.sources,
        type: type,
      ).then((i) => SmartDialog.showToast(i.isSuccess ? '投票成功' : '投票失败: $i'));

  void _showCategoryDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: SegmentType.values
            .where((item) => item.toActionType.contains(segment.actionType))
            .map(
              (item) => ListTile(
                dense: true,
                onTap: () {
                  Get.back();
                  SponsorBlock.voteOnSponsorTime(
                    uuid: segment.uuid,
                    sources: segment.sources,
                    category: item,
                  ).then((i) {
                    SmartDialog.showToast(
                      '类别更改${i.isSuccess ? '成功' : '失败: $i'}',
                    );
                  });
                },
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void showSBDetail() {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: _segmentList
            .map(
              (item) => ListTile(
                onTap: () {
                  Get.back();
                  if (isBlock) {
                    _showVoteDialog(item);
                  }
                },
                dense: true,
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item.segmentType),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.segmentType.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                subtitle: Text(
                  '${DurationUtils.formatDuration(item.segment.$1 / 1000)} 至 ${DurationUtils.formatDuration(item.segment.$2 / 1000)}',
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.skipType.label,
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (item.actionType != ActionType.full)
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          tooltip: item.skipType == SkipType.showOnly
                              ? '跳至此片段'
                              : '${item.actionLabel}此片段',
                          onPressed: () {
                            Get.back();
                            onSkip(
                              item,
                              isSkip: item.skipType != SkipType.showOnly,
                            );
                          },
                          style: IconButton.styleFrom(
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            item.skipType == SkipType.showOnly
                                ? Icons.my_location
                                : MdiIcons.debugStepOver,
                            size: 18,
                            color: ColorScheme.of(
                              context,
                            ).onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 10),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void cancelBlockListener() {
    if (_blockListener != null) {
      _blockListener!.cancel();
      _blockListener = null;
    }
    for (final subscription in _stateSubscriptions) {
      subscription.cancel();
    }
    _stateSubscriptions.clear();
    _boundBlockPlayer = null;
  }

  void resetBlock() {
    _blockGeneration++;
    final current = player;
    final original = _muteState.original;
    if (current != null &&
        original != null &&
        (current.state.volume == 0 ||
            (!_muteState.applied && current.state.volume == original))) {
      current.setVolume(original).catchError((Object _) {});
    }
    _muteState.clear();
    _volumeBusy = false;
    _blockPolicy.reset();
    _handledPrompts.clear();
    _trackedBlocks.clear();
    _ownSeekTarget = null;
    for (final item in [...listData].whereType<SegmentModel>()) {
      _removePrompt(item);
    }
    cancelBlockListener();
    videoLabel?.value = '';
    _segmentList.clear();
    segmentProgressList.clear();
  }

  @override
  void onClose() {
    _stopSkipTimer();
    if (blockConfig.enableBlock) {
      resetBlock();
    }
    super.onClose();
  }
}
