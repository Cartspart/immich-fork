# Fork patches

`0001-fork-all-features-on-Immich-v3-4-2-squashed...patch` is every fork change as one commit on top of the Immich
**v3.4.2** tag (code in `mobile/lib/fork/`, small `FORK(...)`-marked hooks in upstream files, tests, and the CI workflow).
The incremental history (0001-0054) is kept in git history of branch `fork/timeline-view-v3.4.2`.

Apply to a clean checkout: `patches/apply.sh` (uses `git am --3way`). For a new upstream version, rebase the branch
instead and then regenerate this file: see "Updating to a new upstream version" in `mobile/lib/fork/FORK_CHANGES.md`.

Regenerate after changes:
`git format-patch -1 <squashed-commit> -o patches` where the squashed commit is the branch tree (minus `patches/`)
on top of the upstream tag.
