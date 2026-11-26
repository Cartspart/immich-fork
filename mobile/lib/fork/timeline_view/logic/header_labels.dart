import 'package:easy_localization/easy_localization.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

const String _rangeSeparator = ' – ';

// Building a DateFormat parses its pattern and loads locale data, which is too slow to repeat for every header that
// scrolls into view. There are only a handful of (pattern, locale) combinations, so each is created once.
final Map<(String, String), DateFormat> _formats = {};

DateFormat _cached(String skeleton, String locale, DateFormat Function(String locale) create) =>
    _formats.putIfAbsent((skeleton, locale), () => create(locale));

// Named constructors on purpose: they build *localized* skeletons ("MMMd" -> "Nov 22" / "22 nov."), unlike the
// plain DateFormat('...') constructor which treats its argument as a literal pattern.
DateFormat _yearMonth(String locale) => _cached('yMMMM', locale, DateFormat.yMMMM);
DateFormat _yearOnly(String locale) => _cached('y', locale, DateFormat.y);
DateFormat _monthDay(String locale) => _cached('MMMd', locale, DateFormat.MMMd);
DateFormat _yearMonthDay(String locale) => _cached('yMMMd', locale, DateFormat.yMMMd);

/// Text of the section header for [bucket], or `null` when upstream's own day formatting should be used
/// ([TimelineGrouping.day] sections and [TimelineGrouping.none], which has no header at all).
///
/// [locale] defaults to the app's resolved date locale; it only exists so tests can pin it.
String? groupedHeaderLabel(GroupedTimeBucket bucket, {String? locale}) {
  final resolvedLocale = locale ?? resolvedDateTimeLocale();
  return switch (bucket.grouping) {
    TimelineGrouping.week => _formatRange(bucket.rangeStart, bucket.rangeEnd, resolvedLocale),
    TimelineGrouping.month => _yearMonth(resolvedLocale).format(bucket.rangeStart),
    TimelineGrouping.year => _yearOnly(resolvedLocale).format(bucket.rangeStart),
    TimelineGrouping.day || TimelineGrouping.none => null,
  };
}

/// Short label the scrubber shows while dragging, or `null` to keep upstream's "MMM yyyy".
/// Only yearly sections need an override, since "Jan 2024" would be wrong for a whole year.
String? groupedScrubberLabel(GroupedTimeBucket bucket, {String? locale}) {
  if (bucket.grouping != TimelineGrouping.year) {
    return null;
  }
  return _yearOnly(locale ?? resolvedDateTimeLocale()).format(bucket.rangeStart);
}

/// "Nov 22 – Nov 28, 2026" within one year, "Dec 27, 2026 – Jan 2, 2027" across a year boundary.
String _formatRange(DateTime start, DateTime end, String locale) {
  final startFormat = start.year == end.year ? _monthDay(locale) : _yearMonthDay(locale);
  return '${startFormat.format(start)}$_rangeSeparator${_yearMonthDay(locale).format(end)}';
}
