import 'package:PiliPlus/models/common/sponsor_block/source_config.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/services/sponsor_block/source_selector.dart';
import 'package:flutter_test/flutter_test.dart';

SegmentItemModel mark(
  String id,
  int start,
  int end, {
  int? votes,
  String action = 'skip',
}) => SegmentItemModel(
  uuid: id,
  category: 'sponsor',
  actionType: action,
  segment: [start, end],
  votes: votes,
  sources: [SegmentSourceRef('https://$id.test', id)],
);
SegmentSourceCandidate source(List<SegmentItemModel> items, int order) =>
    SegmentSourceCandidate(items, responseOrder: order);

void main() {
  test('no hardcoded defaults; cached addresses are normalized and invalid entries omitted', () {
    expect(SponsorBlockSourceConfig.read(null), isEmpty);
    expect(SponsorBlockSourceConfig.read([]), isEmpty);
    expect(
      SponsorBlockSourceConfig.read([
        'https://a.test/',
        'https://a.test',
        'invalid',
        'https://b.test/proxy/',
      ]),
      ['https://a.test', 'https://b.test/proxy'],
    );
    for (final address in [
      'https://user:secret@a.test',
      'https://a.test?a=1',
      'https://a.test#x',
      'file:///tmp/node',
    ]) {
      expect(
        () => SponsorBlockSourceConfig.normalize(address),
        throwsFormatException,
      );
    }
  });
  test('total votes win over longer/faster sources and selected records keep provenance', () {
    final winner = [
      mark('a1', 0, 1000, votes: 4),
      mark('a2', 2000, 3000, votes: 4),
    ];
    final result = selectSegmentSource([
      source([mark('b', 0, 10000, votes: 7)], 0),
      source(winner, 1),
    ]);
    expect(result.map((item) => item.uuid), ['a1', 'a2']);
    expect(result.first.sources, winner.first.sources);
  });
  test('equal votes prefer covered duration without double counting overlapping marks', () {
    final result = selectSegmentSource([
      source([mark('a', 0, 1000), mark('overlap', 0, 1000)], 0),
      source([mark('b', 0, 1500)], 1),
    ]);
    expect(result.single.uuid, 'b');
  });
  test('equal votes and coverage prefer actual arrival order rather than configured list order', () {
    final result = selectSegmentSource([
      source([mark('a', 0, 1000, votes: 2)], 2),
      source([mark('b', 0, 1000, votes: 2)], 0),
    ]);
    expect(result.single.uuid, 'b');
  });
  test('missing votes are zero, negative votes remain negative and empty sources cannot win', () {
    expect(
      selectSegmentSource([
        source([], 0),
        source([mark('a', 0, 1000, votes: -1)], 1),
        source([mark('b', 0, 500)], 2),
      ]).single.uuid,
      'b',
    );
    expect(selectSegmentSource([source([], 0)]), isEmpty);
  });
  test('point/full labels survive; duplicate UUIDs cannot inflate score and input lists are unchanged', () {
    final point = mark('point', 5000, 5000, votes: 1, action: 'poi');
    final label = mark('label', 0, 0, votes: 1, action: 'full');
    final input = [point, label];
    final result = selectSegmentSource([source(input, 0)]);
    expect(result.map((item) => item.uuid), ['label', 'point']);
    expect(input, [point, label]);
    expect(
      selectSegmentSource([
        source([
          mark('dup', 0, 1000, votes: 1),
          mark('dup', 0, 1000, votes: 1),
        ], 0),
        source([mark('b', 0, 2000, votes: 1)], 1),
      ]).single.uuid,
      'b',
    );
  });
}
