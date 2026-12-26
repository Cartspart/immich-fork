# Moving the fork to a new Immich version

The fork is kept **small and marked**:

- all fork code lives in `mobile/lib/fork/<feature>/` (plus `mobile/fork_tailscale/` and `.../immich/fork/` for native code);
- the unavoidable edits to Immich's own files are tiny and carry a `FORK(<feature>)` marker;
- `mobile/lib/fork/HOOKS.md` lists every upstream file touched (generated, see below);
- `mobile/lib/fork/FORK_CHANGES.md` explains each feature and its hooks.

## Updating to a new Immich release

1. `git fetch --depth=1 https://github.com/immich-app/immich.git refs/tags/vX.Y.Z:refs/tags/upstream-vX.Y.Z`
2. Rebase (or merge) the fork branch onto that tag. Conflicts can only be in the files listed in `HOOKS.md`.
3. `python3 .github/fork-guard/hooks.py upstream-vX.Y.Z --check` (every touched upstream file must have a marker), then
   `--write` to refresh `HOOKS.md`.
4. Push; CI runs `flutter analyze` + the fork tests. Follow the checklist "Updating to a new upstream version" in `FORK_CHANGES.md`.

`patches/make-patch.sh [tag]` writes everything as a single patch file if you ever need one. No data is migrated by an update:
the fork adds no database tables or columns; its settings are `fork.*` key/value rows and server-side album descriptions.
