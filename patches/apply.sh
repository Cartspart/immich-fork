#!/usr/bin/env bash
# Apply the fork patch series onto a clean Immich checkout (tested base: v3.4.2).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git am --3way patches/*.patch
git grep -c "FORK(timeline-view)" -- mobile/lib >/dev/null && echo "Applied. Now run: cd mobile && flutter analyze && flutter test test/fork"
