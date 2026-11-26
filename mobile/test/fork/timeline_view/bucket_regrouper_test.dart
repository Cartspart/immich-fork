import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/logic/bucket_regrouper.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

TimeBucket day(int year, int month, int dayOfMonth, int count) =>
    TimeBucket(date: DateTime(year, month, dayOfMonth), assetCount: count);

List<GroupedTimeBucket> regroup(List<Bucket> buckets, TimelineGrouping grouping) =>
    regroupBuckets(buckets, grouping).cast<GroupedTimeBucket>();

void main() {
  // Calendar facts used below (2026-11-25 is a Wednesday):
  //   Sun 2026-11-22 .. Sat 2026-11-28 is one week; Sun 2026-11-29 starts the next.
  //   Thu 2026-12-31 and Fri 2027-01-01 share the week Sun 2026-12-27 .. Sat 2027-01-02.
  group('day', () {
    test('keeps one section per day with the original counts', () {
      final result = regroup([day(2026, 11, 25, 3), day(2026, 11, 24, 1)], TimelineGrouping.day);
      expect(result.map((b) => b.assetCount), [3, 1]);
      expect(result.map((b) => b.date), [DateTime(2026, 11, 25), DateTime(2026, 11, 24)]);
      expect(result.every((b) => b.grouping == TimelineGrouping.day), isTrue);
    });

    test('does not introduce month sections', () {
      final result = regroup([day(2026, 12, 1, 1), day(2026, 11, 30, 1)], TimelineGrouping.day);
      expect(result, hasLength(2));
    });
  });

  group('week (Sunday to Saturday)', () {
    test('Saturday and the following Sunday land in different weeks', () {
      final result = regroup([day(2026, 11, 29, 2), day(2026, 11, 28, 5)], TimelineGrouping.week);
      expect(result, hasLength(2));
      expect(result[0].rangeStart, DateTime(2026, 11, 29));
      expect(result[0].rangeEnd, DateTime(2026, 12, 5));
      expect(result[1].rangeStart, DateTime(2026, 11, 22));
      expect(result[1].rangeEnd, DateTime(2026, 11, 28));
    });

    test('merges every day of one week and sums the asset counts', () {
      final result = regroup([
        day(2026, 11, 28, 1),
        day(2026, 11, 25, 4),
        day(2026, 11, 22, 2),
      ], TimelineGrouping.week);
      expect(result, hasLength(1));
      expect(result.single.assetCount, 7);
      expect(result.single.days.map((d) => d.assetCount), [1, 4, 2]);
    });

    test('a week can span a year boundary', () {
      final result = regroup([day(2027, 1, 1, 1), day(2026, 12, 31, 1)], TimelineGrouping.week);
      expect(result, hasLength(1));
      expect(result.single.rangeStart, DateTime(2026, 12, 27));
      expect(result.single.rangeEnd, DateTime(2027, 1, 2));
    });
  });

  group('month', () {
    test('groups by calendar month and reports the real last day', () {
      final result = regroup([day(2026, 12, 3, 1), day(2026, 11, 30, 2), day(2026, 11, 1, 3)], TimelineGrouping.month);
      expect(result.map((b) => b.assetCount), [1, 5]);
      expect(result[1].rangeStart, DateTime(2026, 11, 1));
      expect(result[1].rangeEnd, DateTime(2026, 11, 30));
    });

    test('handles variable month lengths and leap years', () {
      expect(sectionEndFor(DateTime(2027, 2), TimelineGrouping.month), DateTime(2027, 2, 28));
      expect(sectionEndFor(DateTime(2028, 2), TimelineGrouping.month), DateTime(2028, 2, 29));
      expect(sectionEndFor(DateTime(2100, 2), TimelineGrouping.month), DateTime(2100, 2, 28));
      expect(sectionEndFor(DateTime(2000, 2), TimelineGrouping.month), DateTime(2000, 2, 29));
      expect(sectionEndFor(DateTime(2026, 4), TimelineGrouping.month), DateTime(2026, 4, 30));
      expect(sectionEndFor(DateTime(2026, 12), TimelineGrouping.month), DateTime(2026, 12, 31));
    });

    test('the same month in different years is not merged', () {
      final result = regroup([day(2026, 11, 2, 1), day(2025, 11, 2, 1)], TimelineGrouping.month);
      expect(result, hasLength(2));
    });
  });

  group('year', () {
    test('groups by calendar year', () {
      final result = regroup([day(2026, 1, 2, 1), day(2025, 12, 31, 2), day(2025, 1, 1, 3)], TimelineGrouping.year);
      expect(result.map((b) => b.assetCount), [1, 5]);
      expect(result[1].rangeStart, DateTime(2025));
      expect(result[1].rangeEnd, DateTime(2025, 12, 31));
    });
  });

  group('none', () {
    test('collapses everything into one section with the summed count', () {
      final result = regroup([day(2026, 11, 25, 3), day(2025, 1, 1, 4), day(2024, 6, 6, 5)], TimelineGrouping.none);
      expect(result, hasLength(1));
      expect(result.single.assetCount, 12);
      expect(result.single.days, hasLength(3));
      expect(result.single.rangeStart, DateTime(2024, 6, 6));
      expect(result.single.rangeEnd, DateTime(2026, 11, 25));
    });
  });

  group('shared behaviour', () {
    test('empty input stays empty for every grouping', () {
      for (final grouping in TimelineGrouping.values) {
        expect(regroupBuckets(const [], grouping), isEmpty);
      }
    });

    test('total asset count is preserved for every grouping', () {
      final input = [day(2027, 1, 1, 2), day(2026, 12, 31, 3), day(2026, 6, 15, 4), day(2025, 2, 28, 5)];
      for (final grouping in TimelineGrouping.values) {
        final total = regroupBuckets(input, grouping).fold<int>(0, (sum, b) => sum + b.assetCount);
        expect(total, 14, reason: grouping.name);
      }
    });

    test('works on ascending input (album with oldest-first order)', () {
      final result = regroup([day(2026, 11, 22, 1), day(2026, 11, 25, 1), day(2026, 11, 29, 1)], TimelineGrouping.week);
      expect(result.map((b) => b.rangeStart), [DateTime(2026, 11, 22), DateTime(2026, 11, 29)]);
      expect(result.map((b) => b.assetCount), [2, 1]);
    });

    test('non day-level buckets are returned untouched', () {
      const input = [Bucket(assetCount: 5)];
      expect(identical(regroupBuckets(input, TimelineGrouping.week), input), isTrue);
    });

    test('week start is stable across a daylight saving change', () {
      // US clocks change on 2026-11-01 (a Sunday) and 2026-03-08 (a Sunday).
      expect(sectionStartFor(DateTime(2026, 11, 3), TimelineGrouping.week), DateTime(2026, 11, 1));
      expect(sectionStartFor(DateTime(2026, 3, 10), TimelineGrouping.week), DateTime(2026, 3, 8));
    });
  });

  group('GroupedTimeBucket', () {
    test('equality includes grouping and range', () {
      final a = regroup([day(2026, 11, 25, 1)], TimelineGrouping.week).single;
      final b = regroup([day(2026, 11, 25, 1)], TimelineGrouping.week).single;
      final c = regroup([day(2026, 11, 25, 1)], TimelineGrouping.month).single;
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });
  });
}
