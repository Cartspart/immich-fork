import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/logic/header_labels.dart';
import 'package:immich_mobile/fork/timeline_view/model/grouped_time_bucket.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

// Entry points called from upstream header code. Each returns `null` for buckets that did not come from the fork's
// regrouping, so upstream behaviour is the fallback everywhere else (favorites, archive, search, ...).
//
// Kept free of widget/segment imports on purpose: `header.widget.dart` imports this file, so importing segment code
// here would create an import cycle.

/// Header style for [bucket], or `null` to let upstream decide.
///
/// The year header reuses upstream's large "month" style (24pt, 80px) so it reads as a bigger time period than the
/// small day-style header used for day, week and month sections.
HeaderType? timelineViewHeaderType(Bucket bucket) {
  if (bucket is! GroupedTimeBucket) {
    return null;
  }
  return switch (bucket.grouping) {
    TimelineGrouping.none => HeaderType.none,
    TimelineGrouping.year => HeaderType.month,
    TimelineGrouping.day || TimelineGrouping.week || TimelineGrouping.month => HeaderType.day,
  };
}

/// Header text for [bucket], or `null` to let upstream format it from the bucket's date.
String? timelineViewHeaderLabel(Bucket bucket) {
  return bucket is GroupedTimeBucket ? groupedHeaderLabel(bucket) : null;
}
