# Fork changes (base: Immich mobile v3.4.2, commit b6b4b80)

Every fork change lives in `mobile/lib/fork/<feature>/` plus tiny upstream edits marked `FORK(<feature>)`.
Find every hook with: `git grep -n "FORK(timeline-view)" -- mobile/lib`

## Feature: timeline-view (grouping + sort on Photos tab and album view)

### What the user sees
- Photos tab (top-right) and album view (app bar): two popup buttons.
  - **Group**: Day (default), Week (Sun-Sat, range header), Month, Year (large header), No grouping.
  - **Sort**: Date taken (default), Date modified, Date added to Immich.
- The big month separator header is removed everywhere; only small date headers remain.
- Main tab and album choices are stored separately (settings table, key `fork.timeline_view.prefs`, JSON; no DB migration).
- Works at every zoom level (2-6 columns); scrubber labels and scroll-to-date follow the new sections.

### How it works
1. Upstream SQL still yields day buckets. `logic/bucket_regrouper.dart` merges adjacent day buckets in memory into
   `GroupedTimeBucket`s (week/month/year/none). Asset order is unchanged; only header boundaries move.
2. Sort modified/added use fork SQL (`data/sorted_timeline_sql.dart`, `sorted_timeline_queries.dart`) that mirrors the
   filters in `lib/data/db/main/query/merged_asset.drift`. Modified = `updated_at`; Added = `COALESCE(uploaded_at, created_at)`
   (device-only assets use their own dates). Date taken uses the untouched upstream query.
3. `providers/timeline_view_services.dart` builds the `TimelineService` for main/album, watching only its prefs.
4. Header type/labels, scrubber anchors and scroll offsets come from `hooks/`.

### Upstream hook points (re-apply these after an upstream update)
| File | Change |
|---|---|
| `presentation/widgets/timeline/fixed/segment_builder.dart` | header type = `timelineViewHeaderType(bucket) ?? <old switch without monthAndDay>`; removed `previousDate` logic |
| `presentation/widgets/timeline/header.widget.dart` | two `Text`s use `timelineViewHeaderLabel(bucket) ?? <old label>` |
| `presentation/widgets/timeline/scrubber.widget.dart` | `_buildSegments` iterates `timelineViewScrubberAnchors(...)`, label `anchor.label ?? formatter.format(date)` |
| `presentation/widgets/timeline/timeline.widget.dart` | `_scrollToDate` tries `timelineViewScrollOffsetForDate` first |
| `providers/infrastructure/timeline.provider.dart` | main service via `createTimelineViewMainService(ref, timelineUsers)` |
| `presentation/pages/dev/main_timeline.page.dart` | `appBar: timelineViewMainAppBar()`, `snapToMonth` from prefs |
| `presentation/pages/remote_album.page.dart` | service via `createTimelineViewAlbumService`, `snapToMonth` from prefs |
| `widgets/common/remote_album_sliver_app_bar.dart` | `const TimelineViewButtons.albumAppBar()` in `actions` |

### Behavior notes
- Removing `HeaderType.monthAndDay` use is global: all timelines using `FixedSegmentBuilder` lose month separators.
- UI strings are English constants in `widgets/timeline_view_buttons.dart` and `logic/header_labels.dart` (i18n JSON untouched).
- No-grouping view disables scrubber month snapping (`snapToMonth: false`); the scrubber label still follows dates.

### Tests
`mobile/test/fork/timeline_view/` (regrouper, models, labels, SQL, DB queries, segments/scrubber/scroll).
Run: `cd mobile && flutter test test/fork`

### Status / caveats
**Nothing has been compiled or run** (no Flutter SDK in the authoring environment). Symbols and SQL were verified by
reading upstream source. Before release run: `flutter pub get && dart run build_runner build && flutter analyze && flutter test && flutter build apk`.

## Updating to a new upstream version
1. `git fetch upstream && git rebase vX.Y.Z` (or `git am patches/*.patch` onto the new tag; resolve the hook files above).
2. Diff `lib/data/db/main/query/merged_asset.drift`; if filters changed, mirror them in `sorted_timeline_sql.dart`
   (`_remoteMainFilter`, `_localMainFilter`).
3. Re-check signatures: `TimelineQuery`, `Segment/FixedSegment`, `HeaderType`, `ImmichSliverAppBar`, `toDto`.
4. Run analyze + tests.

## Building in the cloud (GitHub Actions)
`.github/workflows/fork-android-build.yml` builds a release-mode, debug-signed APK and runs `flutter analyze` + `flutter test test/fork`
on GitHub's Linux runners (needs no secrets). Create a **private** repo, push the fork branch, then
Actions -> "Fork - Android build" -> Run workflow. Download the APK from the run's Artifacts
(`immich-fork-release-apk`). Local Windows builds are impractical: codegen needs mise, Rust, Java and openapi-generator.
