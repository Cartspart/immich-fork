import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/hooks/scrub_scroll_hooks.dart';
import 'package:immich_mobile/fork/timeline_view/logic/bucket_regrouper.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/presentation/widgets/timeline/fixed/segment_builder.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';

// Newest first, like the main timeline: 5 assets on Nov 25, 9 on Oct 3, 3 on Sep 1 (2026).
final dayBuckets = <Bucket>[
  TimeBucket(date: DateTime(2026, 11, 25), assetCount: 5),
  TimeBucket(date: DateTime(2026, 10, 3), assetCount: 9),
  TimeBucket(date: DateTime(2026, 9, 1), assetCount: 3),
];

List<Segment> segmentsFor(TimelineGrouping grouping, {int columns = 4}) => FixedSegmentBuilder(
  buckets: regroupBuckets(dayBuckets, grouping),
  tileHeight: 100,
  columnCount: columns,
  spacing: 2,
).generate();

void main() {
  group('segments built from regrouped buckets', () {
    test('no grouping produces one headerless segment holding every row', () {
      final segments = segmentsFor(TimelineGrouping.none);
      expect(segments, hasLength(1));
      expect(segments.single.header, HeaderType.none);
      // 17 assets at 4 per row = 5 rows, plus the (zero height) header slot.
      expect(segments.single.lastIndex - segments.single.firstIndex + 1, 6);
    });

    test('year grouping uses the large header, the others the small day header', () {
      expect(segmentsFor(TimelineGrouping.year).single.header, HeaderType.month);
      for (final grouping in [TimelineGrouping.day, TimelineGrouping.week, TimelineGrouping.month]) {
        expect(segmentsFor(grouping).every((s) => s.header == HeaderType.day), isTrue, reason: grouping.name);
      }
    });

    test('no month separator header is ever produced when grouping by day', () {
      final segments = segmentsFor(TimelineGrouping.day);
      expect(segments, hasLength(3));
      expect(segments.any((s) => s.header == HeaderType.monthAndDay), isFalse);
    });

    test('every zoom level (2 to 6 columns) keeps all assets reachable in every grouping', () {
      for (final grouping in TimelineGrouping.values) {
        for (var columns = 2; columns <= 6; columns++) {
          final segments = segmentsFor(grouping, columns: columns);
          final lastAssetIndex = segments.last.firstAssetIndex + segments.last.bucket.assetCount;
          expect(lastAssetIndex, 17, reason: '${grouping.name} @ $columns columns');
        }
      }
    });

    test('fewer, larger sections need fewer rows than one section per day', () {
      int rows(TimelineGrouping g) => segmentsFor(g).fold<int>(0, (sum, s) => sum + (s.lastIndex - s.firstIndex));
      // Per-day sections waste a partly filled row each (2 + 3 + 1 = 6 rows); one section packs tightly (5 rows).
      expect(rows(TimelineGrouping.day), 6);
      expect(rows(TimelineGrouping.none), 5);
    });
  });

  group('scrubber anchors', () {
    test('one anchor per section for dated groupings', () {
      for (final grouping in [TimelineGrouping.day, TimelineGrouping.month, TimelineGrouping.year]) {
        final segments = segmentsFor(grouping);
        final anchors = timelineViewScrubberAnchors(segments);
        expect(anchors, hasLength(segments.length), reason: grouping.name);
        expect(anchors.map((a) => a.startOffset), segments.map((s) => s.startOffset));
      }
    });

    test('yearly sections label the scrubber with the year only', () {
      final anchor = timelineViewScrubberAnchors(segmentsFor(TimelineGrouping.year)).single;
      expect(anchor.label, '2026');
    });

    test('the continuous grid gets one anchor per month so the label still follows the date', () {
      final segments = segmentsFor(TimelineGrouping.none);
      final anchors = timelineViewScrubberAnchors(segments);
      expect(anchors.map((a) => a.date.month), [11, 10, 9]);
      expect(anchors.first.startOffset, segments.single.startOffset);
      for (var i = 1; i < anchors.length; i++) {
        expect(anchors[i].startOffset, greaterThan(anchors[i - 1].startOffset));
      }
      // Oct 3 starts after the 5 November assets: row 1 (4 columns). Sep 1 starts after 14 assets: row 3.
      final segment = segments.single;
      expect(anchors[1].startOffset, segment.indexToLayoutOffset(segment.gridIndex + 1));
      expect(anchors[2].startOffset, segment.indexToLayoutOffset(segment.gridIndex + 3));
    });
  });

  group('scroll to date', () {
    test('finds the row of the day inside a continuous grid', () {
      final segments = segmentsFor(TimelineGrouping.none);
      final offset = timelineViewScrollOffsetForDate(segments, DateTime(2026, 10, 3));
      expect(offset, segments.single.indexToLayoutOffset(segments.single.gridIndex + 1));
    });

    test('the first day of a section scrolls to the section start', () {
      final segments = segmentsFor(TimelineGrouping.month);
      expect(timelineViewScrollOffsetForDate(segments, DateTime(2026, 10, 3)), segments[1].startOffset);
    });

    test('a day with no photos is left to upstream', () {
      expect(timelineViewScrollOffsetForDate(segmentsFor(TimelineGrouping.week), DateTime(2020, 1, 1)), isNull);
    });
  });
}
