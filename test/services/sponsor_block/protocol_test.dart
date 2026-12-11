import 'package:PiliPlus/services/sponsor_block/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hash prefix and public user ID match the plugin SHA-256 contracts', () {
    expect(SponsorBlockProtocol.hashPrefix('abc'), 'ba78');
    expect(SponsorBlockProtocol.hashPrefix('BV1bY4y1v7Mb'), '7520');
    expect(
      SponsorBlockProtocol.publicUserId('test-user'),
      'e19a91bc8aa11de6d2effe43f00c28512db93248148d3f4cbb8267e58fb9dc5e',
    );
  });
  test(
    'hash collisions and other CIDs are never applied to the current part',
    () {
      Map<String, dynamic> mark(
        Object cid,
        List<num> range, {
        String action = 'skip',
      }) => {
        'UUID': 'uuid-$cid-$action',
        'cid': cid,
        'category': 'sponsor',
        'actionType': action,
        'segment': range,
      };
      final result = SponsorBlockProtocol.readBucket(
        [
          {
            'videoID': 'other-video',
            'segments': [
              mark('123', [0, 100]),
            ],
          },
          {
            'videoID': 'BV-test',
            'segments': [
              mark('456', [1, 8]),
              mark(123, [2, 3]),
              mark('123', [5], action: 'poi'),
              mark('123', [0, 0], action: 'full'),
              mark('123', [8, 9], action: 'unknown'),
            ],
          },
        ],
        bvid: 'BV-test',
        cid: 123,
      );
      expect(result.map((item) => item.actionType), ['skip', 'poi', 'full']);
      expect(result.map((item) => item.segment), [
        [2000, 3000],
        [5000, 5000],
        [0, 0],
      ]);
      expect(
        () => SponsorBlockProtocol.readBucket(
          [
            mark('123', [1, 3]),
          ],
          bvid: 'BV-test',
          cid: 123,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'UUID-only submission receipts reconstruct the submitted range and action',
    () {
      final result = SponsorBlockProtocol.readSubmission(
        [
          {'UUID': 'new-id'},
        ],
        {
          'cid': '123',
          'videoDuration': 100,
          'segments': [
            {
              'segment': [1.5, 4],
              'category': 'jumpscare',
              'actionType': 'mute',
            },
          ],
        },
      );
      expect(result.single.segment, [1500, 4000]);
      expect(result.single.actionType, 'mute');
      expect(result.single.cid, '123');
      expect(result.single.videoDuration, 100000);
      expect(
        () => SponsorBlockProtocol.readSubmission([], {
          'segments': [{}],
        }),
        throwsFormatException,
      );
    },
  );
}
