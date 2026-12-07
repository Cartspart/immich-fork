#!/usr/bin/env bash
# Runs inside the emulator step (see fork-android-emulator.yml): installs the APK and runs the chosen scenario.
set -uo pipefail
# No "App isn't responding" dialogs on a slow emulator: they would cover the app.
adb shell settings put global hide_error_dialogs 1
adb install -r -g "$APK_PATH"
adb logcat -c
python3 .github/fork-emulator/drive.py "$SCENARIO" "$SERVER_URL" emulator-out --swipes "$SWIPES" --photos "${PHOTO_COUNT:-60}"
status=$?
exit $status
