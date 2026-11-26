import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/hooks/header_hooks.dart';
import 'package:immich_mobile/fork/timeline_view/logic/bucket_regrouper.dart';
import 'package:immich_mobile/fork/timeline_view/logic/header_labels.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

GroupedTimeBucket section(TimelineGrouping grouping, List<DateTime> days) {
  final buckets = [for (final d in days) TimeBucket(date: d, assetCount: 1)];
  return regroupBuckets(buckets, grouping).first as GroupedTimeBucket;
}

void main() {
  const locale = 'en_US';

  test('week label shows the Sunday to Saturday range', () {
    final bucket = section(TimelineGrouping.week, [DateTime(2026, 11, 25)]);
    expect(groupedHeaderLabel(bucket, locale: locale), 'Nov 22 – Nov 28, 2026');
  });

  test('week label includes both years when the week crosses New Year', () {
    final bucket = section(TimelineGrouping.week, [DateTime(2027, 1, 1)]);
    expect(groupedHeaderLabel(bucket, locale: locale), 'Dec 27, 2026 – Jan 2, 2027');
  });

  test('month and year labels', () {
    expect(
      groupedHeaderLabel(section(TimelineGrouping.month, [DateTime(2028, 2, 14)]), locale: locale),
      'February 2028',
    );
    expect(groupedHeaderLabel(section(TimelineGrouping.year, [DateTime(2028, 2, 14)]), locale: locale), '2028');
  });

  test('day and none use upstream formatting (no override)', () {
    expect(groupedHeaderLabel(section(TimelineGrouping.day, [DateTime(2026, 11, 25)]), locale: locale), isNull);
    expect(groupedHeaderLabel(section(TimelineGrouping.none, [DateTime(2026, 11, 25)]), locale: locale), isNull);
  });

  test('only yearly sections override the scrubber label', () {
    expect(groupedScrubberLabel(section(TimelineGrouping.year, [DateTime(2026, 5, 5)]), locale: locale), '2026');
    expect(groupedScrubberLabel(section(TimelineGrouping.month, [DateTime(2026, 5, 5)]), locale: locale), isNull);
    expect(groupedScrubberLabel(section(TimelineGrouping.week, [DateTime(2026, 5, 5)]), locale: locale), isNull);
  });

  group('header type', () {
    test('year reuses the large header, none removes it, the rest are small day headers', () {
      HeaderType? typeFor(TimelineGrouping g) => timelineViewHeaderType(section(g, [DateTime(2026, 5, 5)]));
      expect(typeFor(TimelineGrouping.year), HeaderType.month);
      expect(typeFor(TimelineGrouping.none), HeaderType.none);
      expect(typeFor(TimelineGrouping.day), HeaderType.day);
      expect(typeFor(TimelineGrouping.week), HeaderType.day);
      expect(typeFor(TimelineGrouping.month), HeaderType.day);
    });

    test('buckets from outside the fork are left to upstream', () {
      expect(timelineViewHeaderType(TimeBucket(date: DateTime(2026), assetCount: 1)), isNull);
      expect(timelineViewHeaderLabel(TimeBucket(date: DateTime(2026), assetCount: 1)), isNull);
    });
  });
}
