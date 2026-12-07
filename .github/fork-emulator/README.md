# Emulator tests (fork)

`.github/workflows/fork-android-emulator.yml` lets Claude (or you) test the real app without a phone.

**Run it:** Actions tab > "Fork - Android emulator test" > Run workflow. It is manual only, because one run takes 30-45
minutes of runner time (it counts against the private-repo minutes of the plan).

**What happens**
1. A throwaway Immich server (Docker, the version matching the app) starts on the runner and is filled with synthetic
   photos and three albums (`seed_server.sh`). Nothing comes from a real library.
2. An x86_64 *release* APK is built (the emulator cannot run the arm64 one) with `--dart-define=FORK_DIAG_STDOUT=true`, which
   makes the app's own diagnostic lines (memory, sorter positions, errors) show up in logcat.
3. An Android 14 emulator boots (hardware accelerated via KVM), the APK is installed and `drive.py` runs the scenario through
   adb: it reads the screen with `uiautomator dump`, taps and swipes, takes screenshots.
4. Results are uploaded as the artifact `emulator-results`: `summary.md`, numbered screenshots, `app_diagnostics.txt`,
   `crash_lines.txt`, `logcat_full.txt` (and `server.log` when something fails).

**Scenarios:** `smoke` (launch, log in, reach the main screen), `view-menu` (the timeline's View menu: opens, a second press closes it,
an outside tap closes it, re-sorting oldest/newest first changes the first date), `sorter` (album sorter: counts with and without
"Only unsorted photos", quick swipes advance several photos, filing keeps the total, undo), `all-ui` (view-menu then sorter in one
run) and `sorter-stress` (open the Album sorter and swipe quickly
N times, sampling memory and checking the app stays alive).

**Video:** every run records the screen in 3-minute chunks (`rec_1.mp4`, ...), found in the run's downloadable artifact `emulator-results`
(not on the `emulator-results` branch, which only keeps screenshots and texts).

**Re-running faster:** the APK is kept as artifact `emulator-apk`; pass the run id as `reuse_apk_from_run` to skip the build
when only the driver script (`drive.py`) changed.

**First runs are exploratory:** the login screens are matched by their visible labels, which are not known in advance, so
expect to adjust `drive.py` after the first screenshots.

## Going back to the plain build
`.github/workflows/fork-android-build.yml` is untouched and remains the normal, fast way to build the arm64 APK and publish
a release. The emulator workflow never publishes releases and never runs on push. The commit `e03ddbb9eb067f0da40346e4ffb92d58fcfa42c8` (also local tag `workflow-fast-build-backup`)
marks the commit just before the emulator workflow was added (`git checkout e03ddbb9eb067f0da40346e4ffb92d58fcfa42c8 -- .github`).

## Tailscale later
Nothing here needs changing for it, only extending:
- The emulator reaches the server at `server_url` (default `http://10.0.2.2:2283`, the runner). For a Tailscale test, add a
  step that installs Tailscale on the runner (`tailscale up --authkey ${{ secrets.TS_AUTHKEY }} --ephemeral`) and join the
  server to the same tailnet (or serve it with `tailscale serve`), then pass the tailnet address as `server_url`.
- The runner has open internet access, which Tailscale's relays need. The emulator has internet through the runner.
- Add a repository secret `TS_AUTHKEY` (reusable, ephemeral, tagged) when that day comes. The embedded client's own key goes
  in the app settings in the test via `drive.py`.

## Status (first runs, 2026-12-06)
Working: server + seeding, x86_64 build, emulator boot with KVM, install, app launch, reading the screen, results pushed to the
branch `emulator-results` (artifacts cannot be downloaded from Claude's sandbox, git can).
Not yet working: reaching the main screen. The 2-core standard runner starves the emulator (system UI ANRs, dropped keystrokes
while typing the server address), so login stalls. Ideas, in order: a smaller/lighter AVD (low-density profile, API 30),
typing in small chunks with pauses, or a larger (paid) runner with 4+ cores.
