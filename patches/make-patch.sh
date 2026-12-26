#!/usr/bin/env bash
# Build ONE patch with every fork change on top of a pristine Immich tag (default: v3.4.2).
# The branch history is the source of truth; this file is only generated on demand, so it can never be stale.
#
#   patches/make-patch.sh [upstream-tag] [output-file]
#   git fetch --depth=1 https://github.com/immich-app/immich.git refs/tags/vX.Y.Z:refs/tags/upstream-vX.Y.Z   # once
#
# Apply it to a clean Immich checkout of the same tag with:  git apply --3way fork.patch
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
base="${1:-upstream-v3.4.2}"
out="${2:-fork.patch}"
git diff --binary "$base" HEAD -- . ':!patches' > "$out"
echo "wrote $out ($(wc -l < "$out") lines) = fork changes on top of $base"
