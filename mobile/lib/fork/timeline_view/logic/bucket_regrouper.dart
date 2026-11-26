import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// Turns upstream's day-level buckets into the sections for [grouping].
///
/// This is the whole trick behind the grouping feature: the database keeps producing one bucket per calendar day, in
/// display order, and the assets are still fetched in that same order. Merging *adjacent* day buckets therefore never
/// changes which asset belongs to which row, it only changes where section boundaries (and headers) are drawn. That is
/// why no SQL has to change and why every zoom level (2 to 6 columns) keeps working: columns are applied later, per
/// section, by the segment builder.
///
/// Every returned bucket is a [GroupedTimeBucket], including for [TimelineGrouping.day], so the rest of the fork can
/// rely on a single code path. If the input is not day-level [TimeBucket]s (e.g. a plain count bucket), it is returned
/// untouched.
List<Bucket> regroupBuckets(List<Bucket> buckets, TimelineGrouping grouping) {
  if (buckets.isEmpty) {
    return buckets;
  }

  final days = <TimeBucket>[];
  for (final bucket in buckets) {
    if (bucket is! TimeBucket) {
      return buckets;
    }
    days.add(bucket);
  }

  return switch (grouping) {
    TimelineGrouping.day => _regroupByDay(days),
    TimelineGrouping.none => _regroupIntoSingleSection(days),
    TimelineGrouping.week || TimelineGrouping.month || TimelineGrouping.year => _regroupByRange(days, grouping),
  };
}

/// First calendar day of the [grouping] section containing [date] (local midnight).
///
/// Weeks start on Sunday. Built from calendar fields (not by subtracting a [Duration]) so daylight saving changes
/// cannot shift the result by an hour.
DateTime sectionStartFor(DateTime date, TimelineGrouping grouping) {
  return switch (grouping) {
    TimelineGrouping.week => DateTime(date.year, date.month, date.day - (date.weekday % DateTime.daysPerWeek)),
    TimelineGrouping.month => DateTime(date.year, date.month),
    TimelineGrouping.year => DateTime(date.year),
    TimelineGrouping.day || TimelineGrouping.none => DateTime(date.year, date.month, date.day),
  };
}

/// Last calendar day of the section that begins at [start] (local midnight). Leap years and month lengths are handled
/// by [DateTime] itself: day 0 of the following month is the last day of this one.
DateTime sectionEndFor(DateTime start, TimelineGrouping grouping) {
  return switch (grouping) {
    TimelineGrouping.week => DateTime(start.year, start.month, start.day + DateTime.daysPerWeek - 1),
    TimelineGrouping.month => DateTime(start.year, start.month + 1, 0),
    TimelineGrouping.year => DateTime(start.year, 12, 31),
    TimelineGrouping.day || TimelineGrouping.none => DateTime(start.year, start.month, start.day),
  };
}

List<Bucket> _regroupByDay(List<TimeBucket> days) {
  return [
    for (final day in days)
      GroupedTimeBucket(
        grouping: TimelineGrouping.day,
        rangeStart: sectionStartFor(day.date, TimelineGrouping.day),
        rangeEnd: sectionStartFor(day.date, TimelineGrouping.day),
        days: [day],
        date: day.date,
        assetCount: day.assetCount,
      ),
  ];
}

List<Bucket> _regroupIntoSingleSection(List<TimeBucket> days) {
  var total = 0;
  var earliest = sectionStartFor(days.first.date, TimelineGrouping.day);
  var latest = earliest;
  for (final day in days) {
    total += day.assetCount;
    final calendarDay = sectionStartFor(day.date, TimelineGrouping.day);
    if (calendarDay.isBefore(earliest)) {
      earliest = calendarDay;
    }
    if (calendarDay.isAfter(latest)) {
      latest = calendarDay;
    }
  }

  return [
    GroupedTimeBucket(
      grouping: TimelineGrouping.none,
      rangeStart: earliest,
      rangeEnd: latest,
      days: List.unmodifiable(days),
      date: days.first.date,
      assetCount: total,
    ),
  ];
}

List<Bucket> _regroupByRange(List<TimeBucket> days, TimelineGrouping grouping) {
  final result = <Bucket>[];
  DateTime? currentStart;
  var currentDays = <TimeBucket>[];

  void flush() {
    final start = currentStart;
    if (start == null || currentDays.isEmpty) {
      return;
    }
    var total = 0;
    for (final day in currentDays) {
      total += day.assetCount;
    }
    result.add(
      GroupedTimeBucket(
        grouping: grouping,
        rangeStart: start,
        rangeEnd: sectionEndFor(start, grouping),
        days: List.unmodifiable(currentDays),
        date: start,
        assetCount: total,
      ),
    );
    currentDays = <TimeBucket>[];
  }

  for (final day in days) {
    final start = sectionStartFor(day.date, grouping);
    if (start != currentStart) {
      flush();
      currentStart = start;
    }
    currentDays.add(day);
  }
  flush();

  return result;
}
