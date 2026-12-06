#!/usr/bin/env bash
# Runs inside the emulator step (see fork-android-emulator.yml): installs the APK and runs the chosen scenario.
set -uo pipefail
adb install -r -g "$APK_PATH"
adb logcat -c
python3 .github/fork-emulator/drive.py "$SCENARIO" "$SERVER_URL" emulator-out --swipes "$SWIPES"
status=$?
exit $status
