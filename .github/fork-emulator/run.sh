#!/usr/bin/env bash
# Runs inside the emulator step (see fork-android-emulator.yml): installs the APK, records the screen and runs the scenario.
set -uo pipefail
# No "App isn't responding" dialogs on a slow emulator: they would cover the app.
adb shell settings put global hide_error_dialogs 1
adb install -r -g "$APK_PATH"
adb logcat -c
mkdir -p emulator-out

# Screen recording: Android's screenrecord stops after 3 minutes per file, so it records in chunks (rec_1.mp4, rec_2.mp4 ...).
(
  n=1
  while true; do
    adb shell screenrecord --size 540x1200 --bit-rate 1500000 --time-limit 170 "/sdcard/rec_$n.mp4" || break
    n=$((n + 1))
  done
) &
REC_LOOP=$!

python3 .github/fork-emulator/drive.py "$SCENARIO" "$SERVER_URL" emulator-out --swipes "$SWIPES" --photos "${PHOTO_COUNT:-60}"
status=$?

# Stop the recorder cleanly (SIGINT lets it finish the mp4), then fetch the chunks.
kill "$REC_LOOP" 2>/dev/null
adb shell pkill -INT screenrecord 2>/dev/null
sleep 4
for f in $(adb shell ls /sdcard/rec_*.mp4 2>/dev/null | tr -d '\r'); do
  adb pull "$f" "emulator-out/$(basename "$f")" >/dev/null 2>&1 || true
done
exit $status
