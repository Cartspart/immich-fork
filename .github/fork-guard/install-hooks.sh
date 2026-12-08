#!/bin/sh
# Installs two local git hooks that run the leak guard before every commit (changes and message).
# Hooks live in .git/hooks and are never pushed, so run this once in every clone you commit from.
set -e
root="$(git rev-parse --show-toplevel)"
hooks="$(git rev-parse --git-path hooks)"
mkdir -p "$hooks"
cat > "$hooks/pre-commit" <<'HOOK'
#!/bin/sh
exec python3 "$(git rev-parse --show-toplevel)/.github/fork-guard/scan.py" --staged
HOOK
cat > "$hooks/commit-msg" <<'HOOK'
#!/bin/sh
exec python3 "$(git rev-parse --show-toplevel)/.github/fork-guard/scan.py" --message "$1"
HOOK
chmod +x "$hooks/pre-commit" "$hooks/commit-msg"
echo "Leak guard hooks installed in $hooks"
