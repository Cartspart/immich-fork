import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// A section of the timeline produced by the fork's regrouping.
///
/// It *is* a [TimeBucket] (so every upstream consumer, such as the scrubber, the bulk-select button and
/// `ScrollToDateEvent`, keeps working), but additionally remembers which [grouping] produced it, the calendar range it
/// covers and the original day-level buckets it was merged from.
///
/// [date] is the representative date upstream code reads: the first calendar day of [rangeStart]..[rangeEnd].
class GroupedTimeBucket extends TimeBucket {
  final TimelineGrouping grouping;

  /// First calendar day of the section (Sunday of the week, the 1st of the month, Jan 1st, ...), local midnight.
  final DateTime rangeStart;

  /// Last calendar day of the section (Saturday of the week, last day of the month, Dec 31st, ...), local midnight.
  final DateTime rangeEnd;

  /// The upstream day-level buckets merged into this section, in display order.
  /// Their asset counts add up to [assetCount].
  final List<TimeBucket> days;

  const GroupedTimeBucket({
    required this.grouping,
    required this.rangeStart,
    required this.rangeEnd,
    required this.days,
    required super.date,
    required super.assetCount,
  });

  @override
  bool operator ==(Object other) =>
      other is GroupedTimeBucket &&
      super == other &&
      grouping == other.grouping &&
      rangeStart == other.rangeStart &&
      rangeEnd == other.rangeEnd;

  @override
  int get hashCode => super.hashCode ^ grouping.hashCode ^ rangeStart.hashCode ^ rangeEnd.hashCode;

  @override
  String toString() =>
      'GroupedTimeBucket(${grouping.name}, $rangeStart..$rangeEnd, assets: $assetCount, days: ${days.length})';
}
