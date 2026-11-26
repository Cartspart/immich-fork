import 'package:easy_localization/easy_localization.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

const String _rangeSeparator = ' – ';

/// Text of the section header for [bucket], or `null` when upstream's own day formatting should be used
/// ([TimelineGrouping.day] sections and [TimelineGrouping.none], which has no header at all).
///
/// [locale] defaults to the app's resolved date locale; it only exists so tests can pin it.
String? groupedHeaderLabel(GroupedTimeBucket bucket, {String? locale}) {
  final resolvedLocale = locale ?? resolvedDateTimeLocale();
  return switch (bucket.grouping) {
    TimelineGrouping.week => _formatRange(bucket.rangeStart, bucket.rangeEnd, resolvedLocale),
    TimelineGrouping.month => DateFormat.yMMMM(resolvedLocale).format(bucket.rangeStart),
    TimelineGrouping.year => DateFormat.y(resolvedLocale).format(bucket.rangeStart),
    TimelineGrouping.day || TimelineGrouping.none => null,
  };
}

/// Short label the scrubber shows while dragging, or `null` to keep upstream's "MMM yyyy".
/// Only yearly sections need an override, since "Jan 2024" would be wrong for a whole year.
String? groupedScrubberLabel(GroupedTimeBucket bucket, {String? locale}) {
  if (bucket.grouping != TimelineGrouping.year) {
    return null;
  }
  return DateFormat.y(locale ?? resolvedDateTimeLocale()).format(bucket.rangeStart);
}

/// "Nov 22 – Nov 28, 2026" within one year, "Dec 27, 2026 – Jan 2, 2027" across a year boundary.
String _formatRange(DateTime start, DateTime end, String locale) {
  final startFormat = start.year == end.year ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale);
  return '${startFormat.format(start)}$_rangeSeparator${DateFormat.yMMMd(locale).format(end)}';
}
