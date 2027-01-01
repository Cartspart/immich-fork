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

## Feature: remember-uploads (uploaded photos show as backed up)
**Problem:** upstream only hashes (checksums) photos in albums selected for automatic backup. A photo uploaded from any
other album never gets a checksum, so the library's device-album view cannot match it to its server copy and keeps
showing the crossed-out cloud, even after re-uploading (the server de-duplicates, but nothing is written back locally).

**Fix, for every upload that goes through `ForegroundUploadService` (Upload button, upload-then-add-to-album, auto backup):**
upstream's `AssetService.stackEditedUpload` already fetches the server's checksum of an upload whose device photo had
none; the fork additionally stores it on the device photo (`updateHashes`). No scan of the library, one short string per
uploaded photo, no extra cache. Re-uploading an already uploaded photo also fixes it (the server answers "duplicate").

**Share sheet:** a shared file has no link to a device photo, so `lib/fork/remember_uploads/share_upload_matcher.dart`
hashes the (at most 20) device photos with the same file name and no checksum, and stores the checksum of the one whose
hash equals the uploaded file's. Best effort: a renamed or re-encoded file matches nothing.

| File | Change |
|---|---|
| `domain/services/asset.service.dart` | `stackEditedUpload`: `if (checksum == null) updateHashes({localId: uploadedChecksum})` in the `finally` |
| `services/foreground_upload.service.dart` | optional named ctor param `forkShareMatcher` (existing calls still compile), provider passes it, `uploadShareIntent` calls it on success, 1 import |
| `test/unit/services/asset_service_test.dart` | a stub for `updateHashes` plus two tests (marked FORK) |

**Safe with the rest of backup (by construction):**
- *Album later selected for backup:* the hasher only processes photos with no checksum, so it skips these; the stored
  checksum equals the server's, so the backup candidate query (which excludes photos whose checksum exists on the
  server for this user) will not upload them again.
- *Photo deleted from the server:* the sync removes the server row; the device photo keeps its checksum, simply no longer
  matches, and shows as not backed up again (and is re-uploaded if its album is selected), same as normal backup.
- *Photo deleted from the device:* the device row is removed together with its checksum; the server copy is untouched.
- *Photo edited on the device afterwards:* the new file has a different hash; it is treated as upstream treats any edit.
- Checksums live in the app's database: they survive updates but not an uninstall (hence the fixed signing key).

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

## Feature: device-albums ("On this device" screen)

### What the user sees
- Library tab -> "On this device" now lists, in this order: a virtual **Recents** album (every photo on the phone in one
  grid, for picking something to upload without knowing its folder), then **Synced** albums (backup selection =
  selected, cloud icon in the thumbnail corner), then **Not synced** albums (crossed-out cloud icon).
- Within each section albums are sorted by size (most photos first) by default. A sort button at the top right offers:
  Name (A-Z / Z-A), Size (largest / smallest first), Updated (newest / oldest first). The choice is remembered.
- Recents is never sorted, never backed up, and has the same group/sort buttons as other photo grids (surface `recents`).
  Upload, share, delete and add-to-album work from it like in any device album.
- The platform's own "Recent" album (Android) is hidden from the list, because Recents replaces it. Empty albums stay hidden
  (as upstream).
- There is **no "date created" sort**: the app stores no creation date for device albums, only a last-updated time.

### How it works
- `fork/device_albums/logic/device_album_organizer.dart`: pure function that splits and sorts the albums (unit tested).
- `fork/device_albums/data/recents_timeline_query.dart`: a `TimelineQuery` over all local assets (same shape as upstream's
  `TimelineRepository.localAlbum`, without the album filter; day buckets are counted in Dart from one timestamp column).
  The virtual album is the id `fork.recents`; it reuses `LocalTimelinePage` / `LocalTimelineRoute`, so no new route or codegen.
- Sort choice: one JSON row in the `settings` table, key `fork.device_albums.sort` (no migration).
- `TimelineViewSurface.recents` was appended to the enum (names are persisted; never reorder or rename).

### Upstream hook points
| File | Change |
|---|---|
| `presentation/pages/local_album.page.dart` | body uses `DeviceAlbumsSliverList()`; upstream `_AlbumList` kept but unused |
| `widgets/common/local_album_sliver_app_bar.dart` | `actions: [DeviceAlbumSortButton()]` + import |
| `presentation/pages/local_timeline.page.dart` | picks the Recents query / surface when the album id is `fork.recents` |
| `fork/timeline_view/model/timeline_view_models.dart` | enum value `recents` |

### Tests
`test/fork/device_albums/device_album_organizer_test.dart`.

## Follow-ups (round 4): sorting rules, file size, live cloud icons

- **Device albums and Recents have no sort button** (date taken only). Reasons: device photos have no "added to Immich"
  date, no file size is stored for them, and re-sorting 30,000 photos in memory would be slow. Grouping (day/week/...)
  stays. A sort saved earlier for these screens is ignored (`TimelineViewSurface.allowedSorts` in
  `timeline_view_models.dart`; `forSurface` applies it everywhere).
- **New sort: File size (largest first)** on the Photos tab and cloud albums only. Answered by SQL
  (`remote_exif_entity.file_size`, joined only for this sort), so no photos are loaded to sort. It is one ungrouped grid
  (no date headers; the group menu is disabled meanwhile). Device-only photos (Photos tab) have no known size and come
  last. Other server screens (favorites, archive, ...) offer the two date sorts only.
- **Cloud icon updates after an upload** while a device album / Recents is open: `fork/timeline_view/data/local_sync_refresh.dart`
  watches the count of device photos that match a server asset and re-emits the buckets when it changes, which makes the
  timeline service reload its loaded assets. Applied in `createTimelineViewService` for the `localAlbum` origin, so
  there is no extra upstream hook. If the server record only arrives after the next server sync, the icon updates then.
- Tests: `sorted_timeline_sql_test`, `sorted_timeline_queries_test` (size), `timeline_view_models_test`,
  `local_sync_refresh_test`.

## Feature: album-sorter

### What the user sees
A button (stacked-cards icon) in the Albums tab app bar opens the **Album sorter**.
1. **Start screen:** sort all photos or one album; order by date taken / modified / added to Immich, newest or oldest
   first; optionally pick the photo to start from (a grid of every photo in that order). Choices are remembered.
2. **Sorting screen:** a carousel shows one photo at a time (swipe to browse). Small round pictures of the albums the photo
   is already in sit in its top-right corner. Below is a grid of your albums:
   - **tap** an album: the photo goes into it and the carousel moves on. If the photo is already in that album (tile ticked)
     the tap takes it out again and stays on the photo.
   - **long press** an album: multi-select mode (ticks the albums the photo is already in); tap albums to tick/untick, then
     the check mark applies all changes and moves on (the X cancels).
   - the **top row** never scrolls: **New album** (asks for a name, creates it with the photo, adds its tile; while
     multi-selecting it is just ticked), **Trash** (Immich's trash, never a permanent delete; hidden if the server has no
     trash) and **Skip** (rightmost). The tiles share the full width.
   - **trashed photos** are dimmed with a big red bin on them; tapping the bin takes the photo out of the trash again. Album
     taps are ignored on a trashed photo until it is restored.
   - while multi-selecting, once at least one album is ticked **Skip turns into a Done check mark** (applies and moves on);
     with nothing ticked it is Skip again (which leaves multi-select).
   - **grid size:** pinch the album grid like a phone gallery: tiles slide and resize continuously around the top-left tile
     (the anchor), reflowing between rows, and snap to 3, 4 or 5 per row on release. Remembered (`gridColumns` pref). The
     grid is laid out by hand (positioned tiles, only visible ones built) and scrolled by hand outside reorder mode, so a
     second finger can turn a scroll into a pinch at any moment.
   - **zoom:** pinch or double-tap a photo; one finger pans while zoomed. While zoomed, a drag that starts on the very edge
     of the photo frame (about 30 px) swipes the carousel instead. `widgets/zoomable_photo.dart` reads raw pointer events
     and moves the carousel by hand (its own scroll physics is off), so a second finger arriving mid-swipe turns the swipe
     into a pinch: the carousel glides back to the photo and the zoom takes over. **Videos:** tap play to
     play in place with upstream's `NativeVideoViewer` (tap to pause/resume, X to stop); swiping away stops it. If your
     "autoplay videos" setting is off, tap play once more once it has loaded.
   - **favorite bubble:** a heart at the bottom right of each photo toggles favorite (instant, reverted if refused).
   - **continue later:** the start screen offers "Where you left off" per order (taken / modified / added). The app saves
     the timestamp of the last photo you filed, trashed or skipped (swiping past does not count; it only moves forward in the
     chosen direction), so it still works if that photo is deleted. It continues with the first photo after that time.
   - **reorder** (arrows icon in the app bar): long press a tile and drag; dragging near the top/bottom edge scrolls the grid.
     The arrangement is saved; albums you have never arranged (new ones) show first.
   - **undo** (app bar) reverts the last decision (albums, or restores from trash) and goes back to that photo.
   - small message chip ("Added to Cats"), light haptics, and an "All done" page with the count.
- Only server photos you own are sorted (archived/locked photos and photos only on the phone are not included). Only albums
  you own are shown as tiles.

### How it works
- `fork/album_sorter/logic/sorter_session.dart`: all state and rules (position, per-photo albums, multi-select, undo) as a
  `ChangeNotifier` over a small `AlbumSorterOps` interface, so it is unit tested with a fake. Changes show immediately and are
  sent to the server in order in the background; a refused change is reverted and reported.
- `data/album_sorter_sql.dart`: ids of the photos in order (same filters as the Photos tab) and album membership.
  `data/app_album_sorter_ops.dart` implements the ops with the app's own services (album notifier, `RemoteAlbumService.removeAssets`,
  `AssetService.trash/restoreTrash`), so the rest of the app stays in step.
- Prefs (order, direction, album arrangement, grid columns, per-order resume timestamps): one JSON row in the `settings` table, key `fork.album_sorter.prefs`.
- Screens are opened with a plain `MaterialPageRoute` on the root navigator: no new auto_route route, no codegen.

### Upstream hook points
| File | Change |
|---|---|
| `presentation/pages/album.page.dart` | one `IconButton` in the app bar `actions` calling `openAlbumSorter(context)` + 1 import |

(The sorter also reuses, unchanged, upstream's `NativeVideoViewer` and `videoPlayerProvider`.)

### Tests
`test/fork/album_sorter/album_sorter_logic_test.dart`, `sorter_session_test.dart`.

## Backup exclusions ("do not back up" list)

Keeps chosen phone photos from being backed up, even though they are in a backed-up album. Code: `mobile/lib/fork/backup_exclusions/`.

- **The list** holds, per photo, only: the file checksum, the date it was added and the phone album name (display only). It lives
  in the `settings` table (`fork.backup_exclusions`) and is what the backup queries read (local database only, no network).
- **Server copy:** mirrored into the description of a hidden server album named `Not backed up list (do not delete)` using
  existing album endpoints (no server change). Network use: one `GET /albums` per install to read it (backups stay paused
  until that has happened, so a reinstall cannot upload excluded photos), and one `PATCH` per batch of changes (3 s debounce,
  retried later if it fails). Nothing during normal backups.
- **Hidden album:** filtered out of `RemoteAlbumRepository.getAll`, so it is not listed anywhere in the app.
- **Empty trash:** if trashed server photos still exist on the phone in a backed-up album (and not in an excluded one), the
  dialog shows them in a scrollable list with an "Exclude from backup" switch (on by default). They are added to the list
  before the trash is emptied.
- **Backup screen:** an "Excluded photos" row opens the list (thumbnail, album, date added, tap to view the phone copy, button to
  allow backup again). Opening it also removes entries whose photo is no longer on the phone, but only when every phone
  photo has been hashed and the library is not empty.
- Editing a photo changes its checksum, so an edited copy is no longer excluded.

Hooks in upstream files:

| File | Hook |
|---|---|
| `infrastructure/repositories/backup.repository.dart` | `getCandidates` returns nothing until the list was initialised and skips excluded checksums; `getAllCounts` skips them too (`json_each(?4)`) |
| `infrastructure/repositories/remote_album.repository.dart` | `getAll` hides the list album |
| `providers/backup/backup.provider.dart` | `ensureInitialized` before foreground backup and before the iOS background sequence |
| `domain/services/background_worker.service.dart` | `ensureInitialized` before the Android background backup |
| `presentation/pages/trash.page.dart` | "Empty trash" tries the fork dialog first |
| `pages/backup/backup.page.dart` | one `ExcludedPhotosTile` row |

## Smart delete (trash button that knows where a photo lives)

Code: `mobile/lib/fork/smart_delete/smart_delete_action.dart`. Replaces the behaviour and icon of upstream's `DeleteAction`
(viewer bottom bar and every multi-select bottom sheet) while the delete is a trash, not a permanent delete.

- **Icon:** a trash can with a small cloud (server only), a small phone (device only), or both badges (on both / mixed).
- **Server only:** trashes on the server (with undo), as before.
- **Device only:** asks for Android's device-trash prompt (upstream's cleanup); the photo is also removed from the exclusion list.
- **On both:** a tap uses the remembered choice (default: both, which is what upstream does). A long press opens a sheet with
  *server and device* / *server only* (keeps the phone copy; the photo waits in the server trash and does **not** touch the
  exclusion list) / *device only* (keeps the server copy). The last choice is remembered in
  `settings` (`fork.smart_delete.dual_mode`). In a mixed selection the choice applies to the photos on both; the others follow
  their own rule. The phone prompt comes first, so declining it cancels everything (as upstream).
- Anything that upstream deletes permanently (already in the trash or the locked folder, or a server without trash) is untouched.
- Manual uploads also remove the photo from the exclusion list (`ForegroundUploadService._handleUploadSuccess`).
- The decision of what a delete touches is `planDelete` in `fork/photo_state/logic/photo_state_logic.dart` (unit tested).

| File | Hook |
|---|---|
| `presentation/actions/delete.action.dart` | `DeleteAction.create` asks `forkSmartDeleteItem` first |
| `presentation/actions/action.dart` | `ActionItem.iconWidget` |
| `presentation/actions/action.widget.dart`, `presentation/widgets/asset_viewer/bottom_bar.widget.dart` | pass `iconWidget` on |
| `packages/ui/lib/src/components/column_button.dart` | optional `iconWidget` |
| `services/foreground_upload.service.dart` | `forkOnUploaded` callback after a successful upload |

## Photo state model (keeps trash, exclusions, uploads and the phone consistent)

Code: `mobile/lib/fork/photo_state/` (pure rules in `logic/`, SQL in `data/photo_state_sql.dart`, service in
`data/photo_state_service.dart`, tests in `test/fork/photo_state/`). A photo's state is **derived** from three facts, matched
by checksum: on the phone? server: none / in trash / live? on the exclusion list? (`derivePhotoState`). Nothing else is stored,
except a small local-only "trash watch" (`settings` key `fork.photo_state.watch`, never sent to the server).

Rules:
- The exclusion list holds only photos that are on the phone and deliberately **not** on the server.
- Deleting (trash button) never adds to the list. A photo deleted from the server waits in the server trash (upstream's
  backup check already treats a trashed server copy as "on the server", so it is not re-uploaded).
- **Emptying the trash in the app:** the dialog excludes the photos that are still on the phone in a backed-up album
  (toggle, default on). Declined photos are taken off the watch so the purge does not exclude them anyway.
- **Trash watch:** while a photo is in the server trash and still on the phone in a backed-up album it is watched. If it
  later has no server record at all but is still on the phone (purged from the web, another device, or the automatic purge)
  it is excluded automatically, a local notification is posted, and a toast is shown the next time the app is open.
  If it comes back (restore/upload) or leaves the phone it is simply dropped. Nothing is concluded when no server photos
  are synced yet, or when the signed-in user changed.
- `PhotoStateService.reconcile()` also drops entries whose photo is live on the server (uploaded or restored) or gone from the
  phone (only when the phone data can be trusted). It runs after every successful remote sync, after a restore, after an
  in-app purge, and before a background backup (`foreground: false`: notification only).
- **Photos tab badge:** a phone photo waiting to upload keeps the crossed cloud; an excluded one shows a "blocked" icon.

| File | Hook |
|---|---|
| `providers/background_sync.provider.dart` | `onRemoteSyncComplete` calls `reconcile()` |
| `presentation/actions/restore.action.dart` | `reconcile()` after a restore |
| `services/foreground_upload.service.dart` | `forkOnUploaded` -> `PhotoStateService.onUploaded` |
| `domain/services/background_worker.service.dart` | `reconcile(foreground: false)` before the background backup |
| `presentation/widgets/images/thumbnail_tile.widget.dart` | excluded badge (`forkExcludedChecksumsProvider`) and trash badge |
| `presentation/pages/local_timeline.page.dart` | `sqlSorted` / `filteredSql` for device screens |

### Timeline filter, trash badge, smart delete round 2
- **Filter button** (Photos tab, cloud albums and the device screens, next to group/sort): check boxes plus a "Reset to default"
  button. Photos tab: synced, server only, device only (= waiting to upload *and* excluded, not told apart), in trash.
  Cloud albums: synced, server only, in trash. Device screens: synced (has a server record, what the cloud badge shows) and
  device only. Stored per screen in `fork.timeline_view.prefs` (`filter`). The default keeps upstream's own query; any other
  combination uses the fork's SQL (`SortedTimelineSql`, which can also sort by date taken). Trashed photos carry a trash-can
  badge (`thumbnail_tile.widget.dart`) and are skipped by smart delete.
- **Device screens** (`local_timeline.page.dart` hook) now offer date taken and date modified, answered by
  `SortedTimelineSql.deviceBuckets/deviceAssetOrder` (ids only, cached, pages hydrated; server links looked up per page).
- **One "View" button** (tune icon) replaces the separate group / sort / filter buttons on every screen that had them. It opens a
  short menu (Sort, Filter, Group; only the entries the screen had before). The menu closes on the first touch anywhere else
  (the touch still reaches the screen below, so scrolling starts at once); it is an overlay entry with a translucent
  pointer-down listener (`_showViewMenu`). Each entry opens a bottom sheet (choice list for sort/group, check boxes for the
  filter). One standard-size icon keeps the Immich logo's room in the app bar.
- **More sort orders:** `TimelineSortField` gained `takenOldest`, `modifiedOldest`, `addedOldest`, `sizeSmallest` (appended;
  `.field` / `.ascending` / `.isSize` helpers). SQL screens (photos tab, cloud albums, device screens) run them ascending in
  the database (unknown sizes stay last); other screens sort in memory. In an album, the newest-first sorts still follow the
  album's own order setting, the oldest/smallest-first ones always ascend.
- **Album sorter:** a playing video can be paged by dragging from the frame edge (`ZoomablePhoto(edgeOnly: true)`); tapping a
  photo, or a video outside its play button, opens Immich's regular viewer (`AssetViewerRoute` with a one-asset timeline).
- **Smart delete:** the icon follows the remembered choice for photos on both; "server only" trashes the server photos first,
  so declining Android's prompt for a phone-only photo in the same selection no longer cancels it. The icon uses the same
  size/box as the other action icons.

- **Shared settings store (cleanup):** `fork/common/fork_settings_store.dart` (`ForkSettingsStore<T>`) is the single place that
  reads/writes a fork value as one row of the existing `settings` table (missing/corrupt row -> fallback). The six per-feature
  stores (`TimelineViewPrefsStore`, `DeviceAlbumSortStore`, `BackupExclusionStore`, `AlbumSorterStore`, `WatchStore`,
  `SmartDeleteStore`) are thin subclasses; keys and stored formats are unchanged, so existing data keeps working and the
  `backup.repository.dart` hook is untouched.
- **View menu rewrite:** `_ViewMenuButton` (timeline_view_buttons.dart) uses `OverlayPortal` + `AnimationController`. The View
  button simply toggles the menu (open and close both animate and can be tapped rapidly; no timing hacks). A transparent layer
  closes the menu when a touch drags past the scroll slop or completes outside the menu; touches on the button itself are left
  to the button.

- **Exclusions remember their device:** each entry stores the random id of the install that excluded it (`d` in the JSON,
  mirrored to the server). "Photo is gone from the phone" only drops entries made by *this* install, so opening the fork on a
  new phone without the photos never clears the list. Entries from before this change are claimed once by the install that
  already had a list; entries read from the server by a fresh install stay unclaimed (never auto-dropped, still removed when
  the photo is live on the server or restored/deleted through the app).

- **Album sorter fast swiping:** `SorterPageController` (album_sorter/widgets/sorter_page_controller.dart) tracks the page the
  carousel is resting on *or heading to*. Swipes are measured from that destination, so a new swipe can start while the
  previous one is still settling (before, it was measured from the half-arrived page and settled back onto it, which felt like
  the photo could not be swiped until it stopped). Drag, settle and release rules live in that class; `ZoomablePhoto` only
  forwards finger events. The settle is driven by the controller itself (an `AnimationController` calling `jumpTo` each frame),
  **not** `ScrollPosition.animateTo`: Flutter ignores all touches on a scrollable while such an animation runs, which is what
  really blocked a second swipe.

- **Auto-exclusion switch:** Settings > Backup has "Exclude photos removed from server trash" (`AutoExcludeTile`, on by default,
  stored as `fork.photo_state.auto_exclude`). Off: `PhotoStateService.reconcile` still keeps the list tidy (step 1) but skips
  the trash watch and clears it, so nothing is excluded or notified, and turning it back on starts watching from what is in the
  trash at that moment (nothing emptied while it was off is excluded later). The "Empty trash" dialog's own "exclude" choice is
  unaffected. Upstream hook: one line in `widgets/settings/backup_settings/backup_settings.dart` (`FORK(photo-state)`).

- **Trash sort by date trashed:** the Trash screen's View > Sort also offers "Date trashed" (newest / oldest first), using the
  server's `deletedAt` that the app already syncs (no new queries). Enum values `trashed` / `trashedOldest` are offered on the
  trash surface only and sorted in memory like the other non-photos-tab screens.

- **Album sorter "Only unsorted photos":** a switch on the start screen (remembered in the sorter prefs, `onlyUnsorted`). All
  photos: only photos in no album. One album: only photos in that album and no other. It is a `NOT EXISTS` on the local
  album-membership table, so no extra network requests. The photo list is read once when a session starts, so a photo does not
  leave the carousel when it is filed during the session; the filter applies only the next time a session starts.

- **Diagnostics (crash log):** `fork/diagnostics/`. `ForkDiagnostics` keeps a small on-device log (two files of at most 200 KB in
  the app's private storage) that is flushed on every line, so it survives a crash: app start / foreground / background,
  memory use (process size and the image cache) every 20 s while the album sorter is open and every 10 photos, memory-pressure
  warnings, the sorter's actions with positions only (`add at=12/340 albums=9`), and errors (type, scrubbed message, scrubbed
  stack). **No photo, album, account or server names, addresses or ids are ever written**: callers log fixed words and
  numbers, and free text goes through `scrubMessage` / `scrubStack` (`redact.dart`, tested). It is never uploaded. If the
  last run ended while the app was in use, Settings > Advanced shows "closed unexpectedly" on the new **Share diagnostic log**
  tile. Hooks: `main.dart` (init + the two error handlers), `advanced_settings.dart` (tiles), the sorter session/page.
  Limitation: a kill by Android's memory manager leaves no error, only the last memory lines and the abrupt-end flag.

- **Emulator test workflow:** `.github/workflows/fork-android-emulator.yml` (manual only) + `.github/fork-emulator/` (seed script,
  adb driver, README). It builds an x86_64 release APK, starts a throwaway Immich server in Docker with synthetic photos,
  boots an Android emulator (KVM) and drives the app, uploading screenshots / logcat / the app's diagnostic lines. The
  existing `fork-android-build.yml` is untouched (it stays the fast build; commit `e03ddbb9eb067f0da40346e4ffb92d58fcfa42c8` is the
  state before the emulator workflow). Test builds use `--dart-define=FORK_DIAG_STDOUT=true`, which makes
  `ForkDiagnostics` also print its lines so logcat carries them. See `.github/fork-emulator/README.md` (incl. Tailscale plan).

## Updating to a new upstream version
See `patches/README.md` for the commands. In short: fetch the new tag, rebase, then `hooks.py --check` / `--write`
(`HOOKS.md` is the inventory of every upstream file the fork touches). Then, per feature:
1. `asset_list_settings.dart` still needs the `GroupSettings` removal (re-apply it if upstream moved the entry), and
   `TimelineFactory`/`timeline.state.dart` must not start reading `groupAssetsBy` again.
2. Diff `lib/data/db/main/query/merged_asset.drift`; if filters changed, mirror them in `sorted_timeline_sql.dart`
   (`_remoteMainFilter`, `_localMainFilter`).
3. Re-check signatures: `TimelineQuery`, `Segment/FixedSegment`, `HeaderType`, `ImmichSliverAppBar`, `toDto`,
   `TimelineRepository.trash/locked`, `ActionService.emptyTrash/restoreAllTrash`, the drag-select classes
   (`timeline_drag_region.dart`, `timeline_drag_selection.dart`, `timeline_pinch_zoom.dart`) and `LockedGuard`.
4. Run analyze + `flutter test test/fork`.
No data migration is ever needed: the fork adds no database tables or columns (it stores `fork.*` key/value settings rows and
server-side album descriptions); the only model change is reading the existing `isFavorite` column of a person.

## Building in the cloud (GitHub Actions)
`.github/workflows/fork-android-build.yml` builds a release-mode, debug-signed APK and runs `flutter analyze` + `flutter test test/fork`
on GitHub's Linux runners and publishes a pre-release GitHub release (`v3.4.2-tailscale.N`) that Obtainium installs from. It runs on every push to `fork/tailscale`.

**Signing (important):** add two repository secrets (Settings -> Secrets and variables -> Actions): `FORK_KEYSTORE_BASE64`
(base64 of a PKCS12 keystore with alias `fork`) and `FORK_KEYSTORE_PASSWORD` (store and key password). The build job never
sees them: it builds an APK with Gradle's throwaway debug key, and a separate small `sign` job (no dependency or build code)
re-signs it with `apksigner`, verifies it, and prints the certificate fingerprint in the run summary (use it to pin the
signature in Obtainium). The `release` job only runs after `sign` succeeds, and `sign` fails when the secrets are missing, so a
build signed with a throwaway key is never published. The key is unchanged, so updates install over the current app.
Keep the keystore safe: losing it means every installed copy must be uninstalled (wiping app data) before a build signed with
a new key can be installed.
Local Windows builds are impractical: codegen needs mise, Rust, Java and openapi-generator.

**Build speed (about 21 min before, measured per step):** the release build itself is ~10 min and codegen ~4 min (the free
private-repo runner has only 2 CPU cores). The workflow therefore: caches the Rust build in `native/target` (it used to cache
a directory that does not exist, so codegen recompiled every crate each time), caches the Android NDK/CMake/platform
(downloaded every build before), deletes the unused runner toolchains in the background, runs `flutter analyze` for errors right
after codegen so a compile error stops the run ~10 min earlier, and skips builds for pushes that only touch `*.md` or
`patches/`. Not done (riskier or needs a public repo): caching build_runner's output, a 4-core runner.

**Speed / delivery (workflow):** builds arm64 only, caches Gradle/pub/Rust, and skips analyze + tests on pushes (tick
`run_checks` when starting the workflow by hand to run them). Every push to a `fork/**` branch publishes the APK as a
pre-release (tag `v<upstream version>-fork.<run>`, e.g. `v3.4.2-fork.7`) on the repo's Releases page. The same string is the app's version name and the version code is upstream's plus the run number, so each build installs as an update and Obtainium can compare versions, so it can be downloaded straight on the phone.

## Feature: tailscale (reach the home server remotely, no other app)

Branch: `fork/tailscale` (builds are released as `v3.4.2-tailscale.N`; the main line stays `v3.4.2-fork.N`).
Library, security model and build: `mobile/fork_tailscale/README.md`.

### What the user sees
- Settings > Networking > **Tailscale**: an on/off switch, status (connected, this phone's Tailscale IP, tailnet name),
  **Sign in with Tailscale** (opens Tailscale's own sign-in page in the browser; Tailscale accounts have no passwords),
  an alternative **auth key** field, a device name, sign out, "forget this device here" and a privacy summary.
- Then use the server's Tailscale address in the normal login screen (`http://100.x.y.z:2283` or `http://homeserver:2283`).
  Everything else (public sites, LAN) keeps the normal route. Works next to another VPN: no Android VPN slot is used.
- Remembered across restarts (the node's identity), including background upload/sync.

### How it works
1. `mobile/fork_tailscale` (Go, `tailscale.com/tsnet`) is built by CI into `forktailscale.aar` and contains: a route rule, a
   peer-only name resolver, an encrypted state store, and a loopback proxy with a random password.
2. Kotlin `ForkTailscale` owns the node for the whole process (settings in SharedPreferences; keys encrypted by
   `KeystoreSealer`, an Android Keystore AES-GCM key). `ForkTailscaleProxy` is the OkHttp `ProxySelector` / authenticators.
3. OkHttp (API, uploads, WebSocket, images, video), Dart's `HttpClient` (socket.io) and the widgets' `java.net` calls send
   tailnet hosts to the proxy. A tailnet host with no proxy available **fails** instead of using the normal network.
4. While Tailscale is on, images and video use OkHttp instead of Cronet (Cronet cannot use the proxy), the same switch as mTLS.

### Upstream hook points (re-apply after an upstream update)
| File | Change |
|---|---|
| `android/.../core/HttpClientManager.kt` | `.proxySelector/.proxyAuthenticator/.addNetworkInterceptor` on the OkHttp builder; `usesOkHttpMedia` (was `isMtls`) in `createDataSourceFactory`; `forkRouteChanged()`; proxy credentials in the default `Authenticator` |
| `android/.../images/RemoteImagesImpl.kt` | `ImageFetcherManager.build()` uses `HttpClientManager.usesOkHttpMedia` |
| `android/.../widget/ImmichAPI.kt` | `url.openConnection()` -> `ForkTailscaleProxy.open(url)` (4 places) |
| `android/.../ImmichApp.kt` | `ForkTailscale.init(this)` |
| `android/.../MainActivity.kt` | `TailscaleChannel.setUp(...)` |
| `android/app/build.gradle`, `proguard-rules.pro`, `mobile/.gitignore` | AAR dependency, keep rules, ignore `android/app/libs/` |
| `lib/utils/bootstrap.dart` | `await installForkTailscale()` at the start of `initDomain` |
| `lib/widgets/settings/networking_settings/networking_settings.dart` | `const TailscaleTile()` (it used to be in Advanced) |
| `.github/workflows/fork-android-build.yml`, `fork-android-emulator.yml` | build the AAR first (composite action `.github/actions/fork-tailscale-aar`); non-main fork branches release as `-<branch>.N` |

### Tests
`mobile/fork_tailscale/internal/**` (Go: routing, peers, sealed store, proxy incl. CONNECT, WebSocket upgrade, auth, limits) and
`test/fork/tailscale/tailscale_test.dart` (route rule on the same JSON cases, status parsing, fail-closed routing).


## Feature: network-switch (local network <-> Tailscale / external, automatically)

Builds on Immich's own "Automatic URL switching" (Settings > Networking) instead of adding a second system. Code: `lib/fork/network_switch/`.

### What changes
1. **Live switching**: `NetworkWatcher` listens to connectivity changes (3 s debounce, ignores background and logged-out) and re-runs
   `setOpenApiServiceEndpoint()`; when the address changed it reconnects the websocket. Upstream only re-checked at start and resume.
2. **Wait for Tailscale**: before probing external addresses, if Tailscale is on and one is a tailnet address, wait up to 20 s for the
   node to be running (stops early if sign-in is needed). Non-Tailscale setups are not delayed.
3. **Detect home by reachability** (off by default): the local address answering (1.5 s probe) counts as home on any network; no
   location permission. Risk: another LAN with the same address would match. The saved Wi-Fi name check stays the default.
4. Two switches in Settings > Networking (stored as `fork.network_switch.prefs`), and a "What do these settings do?" help card that
   explains every option on the screen.
5. **Toast** (`NetworkToast`: a small rounded pill, centred, above the bottom bar, styled like Immich's own toast, which needs a page
   context that a background decision does not have): "Using local network / Tailscale /
   remote network" the first time the address is chosen after the app starts, and "Switched to ..." when it changes later (live
   switch or on resume). Nothing when it stays the same. At start it waits until you are logged in and the main screen is up.
6. **Tailscale address in External network**: while connected, the Tailscale page adds the address the app is logged in with (if it is
   a Tailscale address) to the top of External network; otherwise a "Server address on Tailscale" field checks an address and adds
   it. Tailscale addresses show a "Tailscale" tag in the list (derived from the address, nothing extra is stored). Automatic URL
   switching is not turned on for you.

### Upstream hook points
| File | Change |
|---|---|
| `lib/services/auth.service.dart` | reachability branch in `setOpenApiServiceEndpoint`; `NetworkAnnouncer.announce` at its end; `probeTimeout` on `_setLocalConnection`; `waitForTailscale` before the external loop |
| `lib/services/api.service.dart` | optional `probeTimeout` through `resolveAndSetEndpoint` / `resolveEndpoint` / `_isEndpointAvailable` (default 5 s, unchanged) |
| `lib/providers/app_life_cycle.provider.dart` | `appStateProvider` starts `networkWatcherProvider` |
| `lib/widgets/settings/networking_settings/networking_settings.dart` | `NetworkSwitchSection` |
| `lib/widgets/settings/networking_settings/endpoint_input.dart` | `title: TailscaleLabel(...)` |
| `lib/fork/tailscale/widgets/tailscale_settings_page.dart` | `TailscaleServerCard` while connected |

Tests: `test/fork/network_switch/network_switch_test.dart`, `endpoint_kind_test.dart`.


## Security hardening (audit follow-ups)

Everything in this section is about keeping the fork safe. Details of each item:

| Item | What changed | Where |
|---|---|---|
| Node restarts after an error | `Node.Start` treats a run that has already ended as stopped, so "Sign in" works again without switching Tailscale off and on | `mobile/fork_tailscale/forkts/node.go` |
| Proxy refuses sensitive ports | The local proxy never connects to remote-admin, file-sharing, mail, database and container-API ports (22, 3389, 445, 5432, 6379, ...) on tailnet devices; Immich's web port is unaffected | `internal/authproxy/proxy.go` (`PortDenied`, tests in `proxy_test.go`) |
| Fail closed when the platform side is missing | If `dart:io` routing cannot ask the native side whether Tailscale is on, addresses that can only be a tailnet (Tailscale IP, `.ts.net`) are refused instead of tried on the normal network | `lib/fork/tailscale/logic/tailscale_routing.dart`, `route_rule.dart` |
| Log scrubbing | Tailnet names, Tailscale IPv6 addresses and this device's / tailnet's own names are removed from copied and shared logs | `lib/fork/diagnostics/redact.dart`, `tailscale_controller.dart` |
| Reachability warning | "Detect home by reachability" shows an accurate warning (anything answering at the local address receives the login token); help text recommends the safest setup: empty Local network + Tailscale address in External network | `lib/fork/network_switch/widgets/network_switch_section.dart` |
| Least-privilege CI | Builds run with a read-only token; a separate `release` job (no third-party code) is the only one that can write. The emulator action is pinned to a commit; only its `test` job can write | `.github/workflows/fork-android-build.yml`, `fork-android-emulator.yml` |
| Go tests on every build | `go vet` + `go test -race` on the security-relevant Go packages run before the library is built | `.github/actions/fork-tailscale-aar/action.yml` |
| On-disk key check | The emulator `tailscale` scenario reads the app's private folder (rootable image) and fails if a private key is in clear text | `.github/fork-emulator/drive.py` |

### Leak guard (nothing about your network reaches the public repository)
`.github/fork-guard/scan.py` refuses IP addresses, Tailscale names and keys, e-mail addresses, MAC addresses, access tokens and
private keys, except an explicit list of made-up placeholders (`allow.txt`; every entry must be example data).
- **Build**: the first step of every build scans the fork's own files and stops before building or releasing.
- **Commits**: `sh .github/fork-guard/install-hooks.sh` installs hooks that scan staged changes and the commit message.
- **CI results**: emulator results have addresses, e-mails, names and MACs blanked and are then scanned; if anything is left,
  they are deleted instead of published (the `emulator-results` branch and the run's artifacts are public).
- **History**: `python3 .github/fork-guard/scan.py --history` scans every commit of the fork's authors, messages included.
Rule for contributors (including Claude): never write a real address, device name, tailnet name or key into code, docs, tests,
commit messages or CI output. Use `100.64.0.5`, `192.168.1.10`, `box.tail1234.ts.net` style examples.

## Feature: video-edit (trim the ends and crop a video, without bloating it)

Code: `mobile/lib/fork/video_edit/` (Dart) and `mobile/android/app/src/main/kotlin/app/alextran/immich/fork/videoedit/VideoEditChannel.kt`
(native export, Media3 Transformer 1.10.0). Entry: an "Edit" button in the viewer's bottom bar for videos, right after Share (also in the private view, not in the trash).

- **Trim only** is a lossless copy done by our own remux (`trimCopy` in VideoEditChannel.kt: MediaExtractor + MediaMuxer, no decoding,
  no re-encode, no quality loss). The start snaps back to the keyframe at or before it (up to a second or two earlier, the popup says
  so); the end is exact. If a file cannot be copied this way, the user is asked before anything is re-encoded (Media3 path).
- **Crop** needs a re-encode: same codec (or HEVC if the switch is on, shown for H.264 sources only, off by default), bitrate =
  source bitrate x kept area x 0.95. After export the size is compared with the budget and retried at a lower bitrate (max 2
  retries). A result bigger than the original is discarded with a message suggesting trim only. Audio is never re-encoded.
- **Pre-flight estimate** is shown in the editor (`logic/video_edit_logic.dart`, unit tested).
- **The original is never modified.** The edit is a new file named `<name>_edited.mp4`.
- **Inheritance**: phone copy goes to the same gallery folder with the original's date taken and favorite flag (MediaStore).
  If uploaded, the server gets the original's created date and favorite flag, is added to the same albums, and is trashed if
  the original was. Excluded originals: the copy is saved to the phone, added to the exclusion list (checksum) and not uploaded.
  Not uploaded originals: the copy stays on the phone only. Server-only originals: downloaded to the cache, edited, uploaded,
  nothing kept on the phone.
- **Trash popup** after saving: "Move the original to the trash" (default off, the last answer is remembered under
  `fork.video_edit.trash_original`). Synced originals go to both trashes (phone and server).
- Limitations (v1): embedded GPS/creation-time tags inside the file are not copied (the server copy gets date and favorite from
  the upload fields); inheritance runs right after upload and failures are listed in the popup (no retry queue yet).
- **Designed for later**: `EditPlan.segments` is a list so mid-video cuts can be added; those will need their own remux because
  Media3's trim optimization only handles a single clip.
- Editor: fixed controls at the bottom (trim slider, aspect presets, HEVC switch for H.264), a draggable crop frame (edges, corners,
  or the whole frame) over the preview with a buffer so it can reach the picture's edge, exact-frame preview while dragging the trim
  handles (`frameAt`, MediaMetadataRetriever), and a translucent old -> new size badge. Save progress falls back to output size vs
  estimate when Media3 reports none. Private/archived originals give private/archived copies.
- Hooks (all `FORK(video-edit)`): `presentation/widgets/asset_viewer/bottom_bar.widget.dart`, `MainActivity.kt`, `android/app/build.gradle`, `libs.versions.toml`.

## Locked folder: file size sort and a "Videos only" filter (part of timeline-view)

The locked folder now offers the same size sorts as the Photos tab (largest / smallest first, answered by the database via
`SortedTimelineQueries.locked`) and a Filter entry with "Videos only" (`TimelineFilter.videosOnly`, off by default, offered on
this screen only). Hook: `presentation/pages/locked_folder.page.dart` passes `sqlSorted` / `filteredSql` (FORK(timeline-view)).

### Video editor cache
A server-only video is downloaded to the app cache (`fork_video_edit`) as `src_<id>.mp4` (`.part` while downloading). It is kept
for 5 minutes after the editor closes, so editing the same video again reuses it; a timer then removes everything older than that,
and every app start clears the folder completely. Nothing is removed while an editor is open. Exported copies are deleted right
after they are saved or uploaded. Hooks: `providers/app_life_cycle.provider.dart` (FORK(video-edit)).

## Round: per-album resume, whole-stack delete, tap the trash toast

- **Album sorter "Where you left off" is per album** (and per order): saved under `<albumId or all>|<order>` in
  `fork.album_sorter` prefs (`AlbumSorterPrefs.resumeKey/resumeFor`). A point saved by an older version counts for "All photos" only.
- **Stacks:** long-pressing the trash button on a stacked photo opens a sheet with "This photo" / "Whole stack (N)". For photos on
  both the server and the phone the usual choice follows (server and device / server only / device only); a stack of server-only
  photos just offers "Move to trash". A tap still deletes only the photo you are looking at. (`smart_delete_action.dart`.)
- **Trash toast is tappable:** tapping "Moved to trash" opens the Trash scrolled to the photo's day (by date taken, or today when
  the trash is sorted by date trashed/modified; no scrolling in size order). Back returns to the previous screen.
  Hooks (FORK(trash-toast)): `packages/ui/lib/src/snackbar.dart` (`onTap`), `services/toast.service.dart` (`ToastOption.onTap`),
  `presentation/widgets/timeline/timeline.widget.dart` (`initialScrollDate`), `presentation/pages/trash.page.dart` (`focusDate`).

- **Trash message position / look:** in the photo viewer the "Moved to trash" message is drawn by `smart_delete/trash_toast.dart`
  (over the bottom bar, so it no longer covers the thumbnails of a stack) with Undo and the word "trash" underlined; elsewhere the
  normal snackbar is used, also with the word underlined (`ToastOption.linkWord`, FORK(trash-toast) in `snackbar.dart`).

## duplicates: review the server's duplicate groups

Settings > Free up space has a "Review duplicates" card. It opens `fork/duplicates/widgets/duplicate_review_page.dart`,
which lists Immich's duplicate groups (`GET /duplicates`) one by one.

- Two photos are shown at once (side by side or stacked, toggle in the app bar), each with name, date, size, pixel size,
  camera and a Keep / Delete switch. Pinch or double tap to zoom; the link button ties both zooms together.
- Groups with more than two photos get a thumbnail strip; tap one to swap it into the left or right slot.
- The expand icon opens the normal Immich viewer for that photo (favourite, share, trash and every other action).
- "Apply & next" trashes the photos marked Delete (restorable from Trash) and dismisses the group
  (`DELETE /duplicates/{id}`). Keeping both just dismisses the group. Deleting all asks for confirmation.
- Hooks: `widgets/settings/free_up_space_settings.dart` (`FORK(duplicates)`). The page is pushed with a plain
  `MaterialPageRoute`, so no generated route is needed. Server calls use the app's authenticated client; no server changes.

### trash message: bar everywhere, pill only in the duplicates screen
The "Moved to trash" message is Immich's usual bar everywhere (in the photo viewer it is drawn lower, by
`fork/smart_delete/trash_toast.dart`, so stack thumbnails stay tappable; tap it to open the Trash). The duplicates screen alone
uses a small click-through pill (`fork/duplicates/widgets/duplicate_pill.dart`): at the top, fading in and out, with Undo and a
tappable "trash"; the rest of it lets taps through.

Duplicates undo: the server has no way to bring a dismissed duplicate group back, so the app trashes the photos at once but only
dismisses the group about 7 seconds later (or when you leave the screen). Undo within that time restores the photos and
cancels the dismissal, so the group stays a real duplicate group on the server until you apply it again.

Duplicates pill: swipe it sideways or up to dismiss it early.

Duplicates picker polish: tapping a photo opens the normal viewer (no expand button; pinch, double tap and pan still work on
the photo itself); the reset-zoom button is gone; groups of three or more are all shown in one scrolling list (down when
stacked, right when side by side) instead of a thumbnail strip; "Top/Bottom" replaces "Left/Right" in the larger / more pixels
hint when stacked; the Delete label is red; "Group x of N" is larger and left aligned; each photo shows corner badges for the
largest file and the most pixels (only when one photo clearly wins). While a photo is zoomed, dragging pans it instead of scrolling.

Duplicates picker, more: groups of three or more show a scroll bar (right edge when stacked, bottom when side by side) and the third
photo peeks in at the edge. An "Oldest" badge marks the earliest photo. Default choices: favourites are always kept; otherwise, when
file size and pixels are identical, the oldest is kept; otherwise the server's suggestion.

Duplicates picker: the list only stops scrolling while a finger is on a zoomed photo (so it can pan); a drag on the info area or any unzoomed photo still scrolls.

## people-menu: hold a face in Library > People

Holding a face opens a menu in place (`fork/people_menu/widgets/person_menu.dart`): add/rename (the normal name dialog), add/change
birthday (the normal birthday dialog), change featured photo, hide person (with Undo), merge with another person, favorite.

- Featured photo: a grid of the person's photos (from the local database); the choice is sent as `featureFaceAssetId`, exactly
  as the web app does. The server redraws the picture in the background, so the grid refreshes it again after a few seconds.
- Merge: pick the other person, confirm the "can't be undone" warning. The person you held is the one that survives
  (`POST /people/merge`, first id wins; falls back to the older per-person route).
- Favorite / hide: `PUT /people/{id}` with `isFavorite` / `isHidden`, then mirrored in the local database at once.
- Favourites are listed first on the grid with a heart in the corner; search is unchanged.
- Upstream hooks (`FORK(people-menu)`): `domain/models/person.model.dart` (`isFavorite`), `data/db/main/dao/person.dart`,
  `presentation/pages/people_collection.page.dart`. Hidden people are not shown on the grid, so there is no way yet to un-hide one
  other than the Undo shown right after hiding (or the web app).

people-menu polish: faces use `PressableFace` (shrinks on touch, a hold of ~0.3 s gives a haptic buzz and a small pop, then the
menu springs open with rounded corners). Renaming a person (tap the name, or Rename in the menu) to a name someone else already
has offers to merge them, with the same "can't be undone" warning; the person who already had the name is kept. The featured photo
confirmation dialog now has a fixed size (the image could not be measured, so the dialog never opened).

## recents-guard: grey task switcher in the locked folder

While the locked folder is open its picture is hidden in the recent-apps switcher; screenshots still work (no `FLAG_SECURE`).
Android 13+: `setRecentsScreenshotEnabled(false)` through `fork/privacy/PrivacyChannel.kt` (the switcher then shows a blank
placeholder). Older Android: `fork/privacy/recents_guard.dart` puts a grey cover with a lock over every page as soon as the app is
no longer active. Hook: `presentation/pages/locked_folder.page.dart` (`FORK(recents-guard)`). Upstream's own blanking of the
page and PIN re-lock on leaving the app is unchanged.

## locked-albums: albums inside the locked (private) folder

Locked photos cannot be put in server albums, so the app keeps its own albums for them (`fork/locked_albums/`).

- **What is stored, and where.** Per album: a random meaningless id, a creation time and the **checksums** (hashes) of its photos.
  Locally in the settings table (`fork.locked_albums`) and mirrored to the description of one hidden server album named
  "Album Data (Do not delete)" (an earlier build called it "Private index (do not delete)"; it is found and renamed automatically; hidden from album lists like the "not backed up" album), written a few seconds after a change.
  **Album names are never stored on the server or in that description**: they live in a local-only setting
  (`fork.locked_albums.names`). A phone that never had a name shows "Private album xxxx" until it is renamed there.
- **Sync rules.** First run on an install reads the server copy and merges it in. Later, once per app run, the server copy is
  taken when this phone has no pending changes (another phone changed it); pending local changes are written to the server.
  Two phones editing at once: the last one to write wins.
- **Where it shows.** Locked folder app bar: "Private albums" button -> album list (create, sort by date created / name / number
  of photos, long-press to rename or delete) -> album screen (same group and sort buttons as other screens, own saved choice
  `lockedAlbum`; menu to rename/delete). "Add to private album" (pick one or several albums, or make a new one) is in the locked
  folder's selection bar and in the viewer's bottom bar for locked photos; "Remove from album" is in an album's selection bar.
  Removing from an album or deleting an album never deletes photos.
- **How an album's photos are found.** The locked folder's upstream query is filtered in memory by the album's checksum set
  (`data/checksum_filtered_query.dart`), then the normal grouping/sorting layer runs on top.
- Hooks (`FORK(locked-albums)`): `widgets/common/mesmerizing_sliver_app_bar.dart` (`extraActions`),
  `presentation/pages/locked_folder.page.dart`, `presentation/widgets/bottom_sheet/locked_folder_bottom_sheet.widget.dart`,
  `presentation/widgets/asset_viewer/bottom_bar.widget.dart`, `infrastructure/repositories/remote_album.repository.dart`
  (hides the index album), `fork/timeline_view/model/timeline_view_models.dart` (new surface `lockedAlbum`, appended).

### locked-albums: album home, auto albums, 5-minute resume and the locked trash

- **Opens on the album list.** The locked folder now opens on the album list (`widgets/locked_albums_page.dart`). Three auto
  tiles come first: **Recents** (every locked photo, the old locked timeline, surface `lockedFolder`), **Unsorted** (locked
  photos in no private album, surface `lockedUnsorted`, `checksumFilteredQuery(..., invert: true)`) and **Trash**. Then the
  private albums. Counts only count photos that are not trashed.
- **Stays open for 5 minutes.** Going to the background only records the time; coming back after 5 minutes (or a clock set
  back) re-locks the PIN and leaves the folder. (The PIN session lives on the server, see "PIN session" below.) The screen is
  still blanked while away. Logic: `lockedFolderTimedOut`.
- **Locked trash** (`widgets/locked_trash_page.dart`, `data/locked_trash_service.dart`, `locked_trash.actions.dart`).
  Locked photos = remote assets with visibility `locked`; trashed = `deleted_at` set (a normal server trash, so it is
  reversible). "Trash" replaces "Delete" in the locked folder's selection bars and the viewer's bottom bar. Album membership
  (checksums) is untouched by trashing, so **Restore** puts photos back into their old private albums. **Delete** (confirm)
  removes them for good and forgets their checksums in every album. Photos older than 30 days are deleted when the locked
  folder opens (`purgeExpiredLockedTrash`; the server's own trash retention also applies).
- **Separate from the regular Trash.** The regular Trash hides locked photos (`TimelineRepository.trash`), and its
  "Empty trash" / "Restore all" skip them (`ActionService`, `RemoteAssetRepository.trashedIds`).
- Hooks (`FORK(locked-albums)`): `infrastructure/repositories/timeline.repository.dart` (`trash` filter, new `lockedTrash`),
  `infrastructure/repositories/remote_asset.repository.dart`, `services/action.service.dart`,
  `presentation/pages/locked_folder.page.dart`, the two selection bars, the viewer bottom bar, and two surfaces appended to
  `TimelineViewSurface` (`lockedUnsorted`, `lockedTrash`).

### locked-albums: library-style home, favorites, size sort

- **Home** looks like the Library tab: full-width capsule buttons (Favorites, Trash) above the grid of Recents, Unsorted and
  the private albums (the Trash tile moved into a capsule).
- **Favorites** are stored exactly like an album (same description, same sync, checksums only) under the reserved id
  `kLockedFavoritesId`; they are never listed as an album and do not count as "sorted" for Unsorted. The heart
  (`LockedFavoriteAction`, toggles "Favorite"/"Unfavorite") is in the locked folder's selection bar, a private album's bar
  and the viewer's bottom bar. The Favorites screen is the album screen with that id.
- **Size sorts** (largest / smallest first) are now offered in private albums, Favorites and Unsorted: the SQL-sorted
  locked query is filtered by checksum with `checksumFilteredQuery(..., keepOrder: true)`, which keeps the upstream order.

### touch-guard: steadier drag selection on the photo grid

Reported: hold-and-drag selection stopped selecting (while still scrolling), the grid zoomed out mid-drag, and the drag was
mistaken for the edge "back" swipe. Causes found and fixed (upstream hooks marked `FORK(touch-guard)` in
`timeline_drag_region.dart`, `timeline_drag_selection.dart`, `timeline_pinch_zoom.dart`):
- **Selection froze under overlays.** The tile under the finger was found with a hit test, which returns nothing over the
  scrubber (right edge) and the bottom bar, so the selection stopped there. It now falls back to finding the tile by position.
- **No selection while auto-scrolling under a resting finger.** The tile under the finger is re-checked on every scroll tick.
- **Auto-scroll died after the first drag** (a cancelled timer was kept, so the next drag never started a new one) and a
  touch taken over by the system (cancel) never ended the drag. Both are reset/handled now.
- **Zoom during a drag.** The pinch recognizer accepted single-finger input and any stray second touch. It now needs two
  fingers and is off while a drag selection runs (`pinchMayZoom`).
- **Edge back-swipe.** While dragging, Android is asked (`fork/touch_guard`, `TouchEdgeChannel.kt`, Android 10+) to exclude
  a strip at both screen edges around the finger from the system back gesture. Android limits this to ~200dp of height per
  edge, so a hold that *starts* exactly at the screen edge can still be taken by the system.

#### touch-guard, round 2: smooth drag selection and scrolling

- **Auto-scroll** is now per frame (a `Ticker`) instead of a 175 px jump every 50 ms: it starts at 60 px/s when the finger
  enters the top/bottom 18% zone and grows linearly to 2400 px/s at the very edge (`dragAutoScrollSpeed`), so stopping on
  the wanted row is easy.
- **Less lag while dragging.** The selection changes in one state update (`MultiSelectNotifier.applyDragSelection`) instead
  of one per photo, only the difference to the previous range is applied, and a range outside the loaded window is loaded
  instead of ignored (the latest position wins).
- **Swipe momentum.** Round 1 made a cancelled long press (which happens on every normal swipe) run the "drag ended" code:
  a grid rebuild plus a platform call per swipe. It now only runs when a drag actually started.

#### locked-albums: Unsorted / album screens update in place

Adding a photo to a private album used to rebuild the whole timeline service of the Unsorted (and album) screen, because
the checksum set was `watch`ed inside the service provider: the grid jumped to the top, the selection looked stale and an
open full-screen viewer was left on a dead service (stuck loading, old photo on swipe back). The membership is now live
(`liveChecksums`, `LiveChecksums`): `checksumFilteredQuery` recomputes its buckets on the *same* service when an album
changes, like a photo that was trashed, so scroll position, selection handling and the viewer behave normally.

#### locked-albums: PIN session must never outlive the app (security fix)

The locked folder's PIN session is held by the **server** (it stays unlocked for a few minutes), not by the app. Since the
5-minute stay-open change no longer locks it when the app goes to the background, an app that was killed or updated
inside that window found the folder open on the next start. Now `lockedSessionNeedsLock` (`fork/privacy/locked_session.dart`)
is true at every app start and after any failed lock request, and `LockedGuard` locks the server session first, so the PIN
or fingerprint is asked on the first entry of every app run. Leaving the folder (back) and the 5-minute timeout still lock
it; if that request fails (offline) the next entry retries it before the check.

Fix: `checksumFilteredQuery` kept its "newest recompute wins" counter shared by all listeners of a query, so when the timeline
subscribed twice one listener's result was dropped and private albums / Unsorted showed grey placeholders. The counter is now per subscription.

#### locked-albums: manual order, last modified, one scrolling home; album sorter drag fix

- **Sort menu** of the locked folder: *Manual* (first), *Last modified*, date created, name, number of photos. Manual keeps the
  order of the stored list (the list order is part of the same hidden server description, so it syncs; nothing else changed
  there). While Manual is selected, holding an album drags it (rename/delete are in the album's own menu) and dropping it on
  another tile moves it there; the page scrolls near the top/bottom edge with the same linear speed as drag selection.
  "Last modified" is a new optional `m` field per album (stamped when photos are added/removed; albums from older builds read as
  their creation date, nothing is lost or rewritten).
- The Favorites/Trash capsules are part of the scrolling page (a `CustomScrollView`), not a fixed header.
- **Album sorter reorder bug:** the edge scrolling depended on the dragged tile's own `Draggable` callbacks, which stop once that
  tile scrolls out of the built window: the scroll direction then froze (could not scroll back down) and the timer kept
  running after the drop (the grid fought your swipes until you dropped something again). The finger position is now tracked
  by a `Listener`, the dragged tile always stays built, and a finger lift always stops the timer.

#### album-sorter: video playback and memory

A diagnostic log of a crash while starting a video in the sorter showed no Dart error: the process just vanished a few seconds
after the last swipe, on a phone that was reporting `memory-pressure` with ~400-500 MB in use (about 100 MB of that the
sorter's decoded-picture cache). Starting the native player is the likely last straw (killed by Android, not a Dart exception).
Before a video starts (play button, or opening it in the normal viewer) the sorter now empties the picture cache and logs
the memory before/after (`sorter-before-video`, `sorter-video-freed`), so the next log shows the real numbers if it still dies.

#### album-sorter: repeat last albums, tap-to-pick setting
- **Repeat button** (circular arrow, left of Skip): `SorterSession.repeatLast()` puts the current photo in the albums the last filed
  photo went in (single tap, multi-select confirm or new album all update it). Greyed out (`canRepeat`) until something was filed,
  and while multi-selecting or on a trashed photo. Undo works as for any filing.
- **"Tap to pick several albums"** (sorter start screen, pref `tapToMulti`): a plain tap ticks albums, nothing moves on, and Skip
  becomes **Next**, which files the ticked albums (or just moves on if none). Long press still works. Code: `SorterSession.tapToMulti`, `next()`.


- **Album sorter faster multi-pick hold:** album tiles use a `LongPressGestureRecognizer` of 220 ms (default is 500 ms) instead of the
  InkWell long press (`_AlbumTile` in album_sorter_page.dart).

- **Album sorter retries failed changes:** `SorterSession._send` retries a refused/timed-out change twice (after 0.6 s and 2 s,
  `retryDelays`) before reverting it and showing "Couldn't ...". Each retry is logged in the diagnostics log (error type only).
