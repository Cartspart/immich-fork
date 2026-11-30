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

### Extended to every other photo view (second round)
The same group + sort buttons now exist on: Favorites, Archive, Trash, Locked folder, Recently added, Recently taken,
Videos, device albums (local album), partner photos, place pages, person pages and the "select photos to add to an
album" picker. Each screen keeps its **own** saved choice (`TimelineViewSurface`; the persisted JSON keeps the old
`main`/`album` keys and adds one key per surface, so older saved data still loads).

- Hook: each page's `timelineFactoryProvider....` line is replaced by
  `createTimelineViewService(ref, TimelineViewSurface.x, (repo, by) => repo.query(..., by))`
  (`providers/timeline_view_services.dart`). Grouping works on any query unchanged.
- Sorting by date modified / added on these screens is done **in memory** (`data/in_memory_sorted_query.dart`): the
  screen's own upstream query supplies its assets, the fork re-sorts them and rebuilds day buckets. The photos tab,
  albums and the picker still use the SQL versions. In-memory means very large sets (e.g. a huge archive) load
  all assets for that screen once.
- Buttons: `MesmerizingSliverAppBar` got an optional `viewSurface` parameter; `PersonSliverAppBar`,
  `SelectionSliverAppBar` (the picker's bar) and the Trash `SliverAppBar` got the buttons added to `actions`.
- Not yet changed: the scrubber month-snap toggle (`snapToMonth`) is only wired for the photos tab and albums.

### Upstream hook points for this round
| File | Change |
|---|---|
| `presentation/pages/{favorite,archive,trash,locked_folder,recently_added,recently_taken,video,local_timeline,partner_detail,place_detail,person,asset_selection_timeline}.page.dart` | service line replaced by `createTimelineViewService(...)` + 2 imports; Mesmerizing pages also pass `viewSurface:` |
| `widgets/common/mesmerizing_sliver_app_bar.dart` | optional `viewSurface` field + `actions` |
| `widgets/common/person_sliver_app_bar.dart` | `TimelineViewButtons(person)` in `actions` |
| `widgets/common/selection_sliver_app_bar.dart` | `TimelineViewButtons(picker)` in `actions` |

### Removed: the "Group assets by" setting (Settings -> Photos layout)
Upstream had a Day / Month toggle there. The fork's per-screen buttons replace it, so the toggle is gone and the saved
value is **ignored** (it can no longer change what the fork shows, even if an old value is stored).

| File | Change |
|---|---|
| `widgets/settings/asset_list_settings/asset_list_settings.dart` | `const GroupSettings()` entry and its import removed (the widget file `asset_list_group_settings.dart` is left untouched, now unused) |
| `domain/services/timeline.service.dart` | `TimelineFactory.groupBy` always returns `GroupAssetsBy.day`; `_settingsRepository` kept with `// ignore: unused_field` so the constructor is unchanged |
| `presentation/widgets/timeline/timeline.state.dart` | `groupBy = groupByArg ?? GroupAssetsBy.day` (no longer watches the setting; one less rebuild trigger); unused `settings.provider` import removed |

### Performance notes (why the code is shaped the way it is)
- Grouping never touches SQL: day buckets are merged in memory in one O(days) pass; changing zoom does not redo it.
- SQL sorts (modified / added) load the **ordered id list once** per data change (`_AssetOrder` in
  `data/sorted_timeline_queries.dart`) and serve pages as slices, hydrating only the visible page (rows + device-copy
  lookup by checksum, which is indexed). The first version re-sorted the whole library per page.
- In-memory sorts (`data/in_memory_sorted_query.dart`) re-run only when the upstream query emits.
- Header date formatters are created once per (format, locale) (`logic/header_labels.dart`).
- Each screen's service watches only its own saved prefs, so changing one screen never rebuilds another.
- Saving prefs is fire-and-forget after the in-memory update, so the UI reacts immediately.

## Feature: copy-image (copy to clipboard in the viewer's three-dot menu)
"Copy image" appears directly above "Download" for images (Android only).
- `lib/fork/copy_image/copy_image_service.dart` prepares one file: the on-device original if it is JPEG/PNG/WebP/GIF
  (and not server-edited), otherwise the server preview rendition (HEIC, edited photos), else any local file.
- Android native: `android/app/src/main/kotlin/app/alextran/immich/fork/CopyImageChannel.kt` (MethodChannel
  `fork.copy_image/clipboard`) wraps the file in a `content://` URI via a `FileProvider` and sets the clipboard.
- Hooks: `utils/action_button.utils.dart` (enum value `copyToClipboard` directly before `download`, `shouldShow`,
  `buildButton`, 2 imports), `AndroidManifest.xml` (`<provider>` with authority `${applicationId}.fork.copy_image`),
  `res/xml/fork_copy_image_paths.xml` (new), `MainActivity.kt` (2 lines; the file uses CRLF line endings, keep them).
- Server downloads use the app's authenticated `NetworkRepository.client` (a plain `dart:io` request is rejected: the login
  lives in the native client, and `ApiService.getRequestHeaders()` only holds custom headers). Failures show the reason in
  the toast ("Could not copy the image: <reason>").
- The paste target must accept images (messaging apps, notes, editors); some apps only accept images via their own
  attach button.

## Feature: remember-uploads (manually uploaded photos show as backed up)
**Problem:** upstream only hashes (checksums) photos in albums selected for automatic backup. A photo uploaded by hand
from any other album never gets a checksum, so the local-album view cannot match it to its server copy and keeps
showing the crossed-out cloud, even after re-uploading (the server de-duplicates, but nothing is written back locally).

**Fix:** right after a manual upload finishes, the fork hashes only the photos that were just uploaded and still have no
checksum, using the same native hasher as upstream, and stores the result (`LocalAssetRepository.updateHashes`).
No whole-library hashing, no extra cache beyond one checksum string per uploaded photo (kept in the existing database).
Re-uploading an already uploaded photo also fixes it (the server answers "duplicate" and the hash is then stored).
- Code: `lib/fork/remember_uploads/remember_uploads.dart`.
- Hook: `presentation/actions/upload.action.dart` (`uploadAssets`): one import plus one `await rememberManualUploads(...)`
  call after `uploadManual`.
- Limits: only the foreground "Upload" action is covered (the one used from the library/viewer). Uploading from the share
  sheet creates new device-less assets and is unaffected. Photos uploaded before this version stay unmatched until they
  are uploaded once more. The app data (including checksums) is deleted when the app is uninstalled, which is why CI
  builds use a fixed signing key (see "Building in the cloud").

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
2. Check that `asset_list_settings.dart` still needs the `GroupSettings` removal (re-apply it if upstream moved the entry), and that
   `TimelineFactory`/`timeline.state.dart` did not start reading `groupAssetsBy` again.
3. Diff `lib/data/db/main/query/merged_asset.drift`; if filters changed, mirror them in `sorted_timeline_sql.dart`
   (`_remoteMainFilter`, `_localMainFilter`).
4. Re-check signatures: `TimelineQuery`, `Segment/FixedSegment`, `HeaderType`, `ImmichSliverAppBar`, `toDto`.
5. Run analyze + tests.

## Building in the cloud (GitHub Actions)
`.github/workflows/fork-android-build.yml` builds a release-mode, debug-signed APK and runs `flutter analyze` + `flutter test test/fork`
on GitHub's Linux runners (needs no secrets). Create a **private** repo, push the fork branch, then
Actions -> "Fork - Android build" -> Run workflow. Download the APK from the run's Artifacts
(`immich-fork-release-apk`).

**Signing (important):** add two repository secrets (Settings -> Secrets and variables -> Actions): `FORK_KEYSTORE_BASE64`
(base64 of a PKCS12 keystore with alias `fork`) and `FORK_KEYSTORE_PASSWORD` (store and key password). The workflow writes
`mobile/android/key.jks`, which upstream's `app/build.gradle` already prefers for release builds. Keep the keystore safe:
losing it means every installed copy must be uninstalled (wiping app data) before a build signed with a new key can be
installed. Without the secrets each run is signed with a different throwaway key and cannot update the previous build.
Local Windows builds are impractical: codegen needs mise, Rust, Java and openapi-generator.
