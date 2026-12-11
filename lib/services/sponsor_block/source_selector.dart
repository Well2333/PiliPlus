import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';

class SegmentSourceCandidate {
  const SegmentSourceCandidate(this.segments, {required this.responseOrder});
  final List<SegmentItemModel> segments;
  final int responseOrder;
}

/// Select one complete source: total votes, covered duration, then arrival order.
/// Keep its original UUIDs and source references instead of combining ranges.
List<SegmentItemModel> selectSegmentSource(
  List<SegmentSourceCandidate> inputs,
) {
  List<SegmentItemModel> selected = const [];
  int? bestVotes;
  int bestLength = 0, bestOrder = 0;
  for (final input in inputs) {
    final seen = <String>{};
    final items = input.segments
        .where(
          (item) =>
              item.segment.length == 2 &&
              item.segment[0] >= 0 &&
              item.segment[1] >= item.segment[0] &&
              (item.uuid.isEmpty || seen.add(item.uuid)),
        )
        .toList();
    if (items.isEmpty) continue;
    final votes = items.fold<int>(0, (sum, item) => sum + (item.votes ?? 0));
    final length = _coveredLength(items);
    if (bestVotes == null ||
        votes > bestVotes ||
        (votes == bestVotes &&
            (length > bestLength ||
                (length == bestLength && input.responseOrder < bestOrder)))) {
      selected = items;
      bestVotes = votes;
      bestLength = length;
      bestOrder = input.responseOrder;
    }
  }
  return [...selected]..sort((a, b) => a.segment[0].compareTo(b.segment[0]));
}

int _coveredLength(List<SegmentItemModel> items) {
  final ranges = [...items]
    ..sort((a, b) => a.segment[0].compareTo(b.segment[0]));
  int length = 0, end = -1;
  for (final item in ranges) {
    final start = item.segment[0] > end ? item.segment[0] : end;
    if (item.segment[1] > start) length += item.segment[1] - start;
    if (item.segment[1] > end) end = item.segment[1];
  }
  return length;
}
