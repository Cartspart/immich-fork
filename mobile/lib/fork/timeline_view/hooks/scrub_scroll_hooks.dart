import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/logic/header_labels.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/presentation/widgets/timeline/fixed/segment.model.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';

// Entry points called from the upstream scrubber and from the timeline's "scroll to date" handling.

/// A point on the scrubber track: where it is, which date it stands for and (optionally) a custom label.
class TimelineViewScrubberAnchor {
  /// Offset from the top of the timeline content, same coordinate space as `Segment.startOffset`.
  final double startOffset;
  final DateTime date;

  /// `null` means "format [date] the way upstream does" (MMM yyyy).
  final String? label;

  const TimelineViewScrubberAnchor({required this.startOffset, required this.date, this.label});
}

/// The scrubber anchors for [segments]: one per segment, exactly like upstream, except that the single huge section of
/// [TimelineGrouping.none] is split into one anchor per month so the drag label still follows the dates while
/// scrubbing through a continuous grid.
///
/// Month snapping is switched off for that mode (see `TimelineViewPrefs.snapsToMonth`), so the extra anchors only
/// drive the label.
List<TimelineViewScrubberAnchor> timelineViewScrubberAnchors(List<Segment> segments) {
  final anchors = <TimelineViewScrubberAnchor>[];
  for (final segment in segments) {
    final bucket = segment.bucket;
    if (bucket is! GroupedTimeBucket) {
      // Not produced by the fork's regrouping: behave exactly like upstream (one anchor per dated segment).
      if (bucket is TimeBucket) {
        anchors.add(TimelineViewScrubberAnchor(startOffset: segment.startOffset, date: bucket.date));
      }
      continue;
    }

    if (bucket.grouping == TimelineGrouping.none && segment is FixedSegment) {
      anchors.addAll(_monthAnchors(segment, bucket));
    } else {
      anchors.add(
        TimelineViewScrubberAnchor(
          startOffset: segment.startOffset,
          date: bucket.date,
          label: groupedScrubberLabel(bucket),
        ),
      );
    }
  }
  return anchors;
}

List<TimelineViewScrubberAnchor> _monthAnchors(FixedSegment segment, GroupedTimeBucket bucket) {
  final anchors = <TimelineViewScrubberAnchor>[];
  var assetsBefore = 0;
  int? lastYear;
  int? lastMonth;
  for (final day in bucket.days) {
    if (day.date.year != lastYear || day.date.month != lastMonth) {
      anchors.add(
        TimelineViewScrubberAnchor(
          startOffset: assetsBefore == 0 ? segment.startOffset : _rowOffset(segment, assetsBefore),
          date: day.date,
        ),
      );
      lastYear = day.date.year;
      lastMonth = day.date.month;
    }
    assetsBefore += day.assetCount;
  }
  return anchors;
}

/// Layout offset of the row holding the asset that is [assetsBefore] assets into [segment].
double _rowOffset(FixedSegment segment, int assetsBefore) {
  final rowIndex = assetsBefore ~/ segment.columnCount;
  return segment.indexToLayoutOffset(segment.gridIndex + rowIndex);
}

/// Scroll offset that brings [date] into view, or `null` when no fork section contains that day (the caller then falls
/// back to upstream's behaviour).
///
/// Unlike upstream, which can only jump to a section's start, this finds the actual row of the day inside week, month,
/// year or continuous sections, so "show in timeline" lands in the right place whatever the grouping.
double? timelineViewScrollOffsetForDate(List<Segment> segments, DateTime date) {
  for (final segment in segments) {
    final bucket = segment.bucket;
    if (bucket is! GroupedTimeBucket) {
      continue;
    }

    var assetsBefore = 0;
    for (final day in bucket.days) {
      final d = day.date;
      if (d.year == date.year && d.month == date.month && d.day == date.day) {
        if (assetsBefore == 0 || segment is! FixedSegment) {
          return segment.startOffset;
        }
        return _rowOffset(segment, assetsBefore);
      }
      assetsBefore += day.assetCount;
    }
  }
  return null;
}
