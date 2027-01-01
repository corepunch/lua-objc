# Lightweight workspaces

Goal: a fresh source workspace (a linked Git worktree) adds **less than 100 MB**
of storage. Dependencies a task needs are measured separately, and build growth
stays visible. The limit does not cap iOS builds, simulator data or rendered
media, which are task outputs.

The source test reserves 20 MB of headroom, so keep tracked files below 80 MB.

## Optional originals

Run `python3 scripts/restore-media.py` to recover all 100 originals from Git history.
Pass a directory such as `docs/issue100`, `docs/issue102`, `References/ClipJoin`,
`References/Screenshots` or `reels/elsewhere/videos` to restore one set.
The archive also includes the iPhone comparison baseline, Diskmap review screenshots,
Clip Join overview sheets and Adventure Arena icon concepts. Use their original paths
listed in the script to recover individual files or sets.
Existing files are preserved. The Elsewhere campaign restores missing shots automatically.
A shallow clone may need the fetch command printed by the script. Restored files are
ignored locally. Keep new masters in durable storage before removing local copies.

## What a workspace costs

| Part | Policy |
| --- | --- |
| Source checkout | Tracked files only, about 72 MB. `scripts/workspace-size.sh` measures it. |
| Git's record | `.git/worktrees/<id>`: a few hundred KB. History and objects stay shared with the main repository; never copy the repository to make a workspace, use `git worktree add`. |
| Submodules | Initialise only what the task needs, shallow: `git submodule update --init --depth 1 lua/vendor/etlua`. A Diskmap task does not need `apps/adventure-arena/zilscript` (about 41 MB); a task that does not touch the Git plugin does not need `vendor/libgit2` (about 61 MB). |
| Build output | `build/` is mutable and per worktree, so concurrent workspaces never share half-built files. |
| Compiled dependencies | Immutable, so they are cached once per pinned revision (see below) and cloned in. |

```sh
scripts/workspace-size.sh                              # source only
scripts/workspace-size.sh --submodules lua/vendor/etlua
LIMIT_MB=100 scripts/workspace-size.sh                 # nonzero above the limit
```

`tests/workspace_size.test.lua` fails when the tracked source passes the budget
or when the dependency cache is removed from the Makefile, so a space
regression shows up in `make test`.

## Dependency cache

`build/libgit2/<sdk>-<arch>/libgit2.a` is built from the pinned `vendor/libgit2`
revision with compiler inputs in `scripts/libgit2/`. The Makefile keys the
result by the source revision, those inputs, the SDK, the architecture and the
compiler version, stores it under `$(DEP_CACHE)/libgit2/<key>/` (default
`~/Library/Caches/lua-objc`), and copies it into `build/` with `cp -c`, an APFS
copy-on-write clone: the second and later workspaces use no extra space and
skip the compile. A changed revision or changed input gives a different key, so
a stale library is never reused.

## Reserve versus footprint

A desktop application's fixed free-space guard (a minimum free-space reserve
before it starts a task) is not part of a workspace's size, and shrinking this
repository does not remove it. Diskmap reports the bytes a worktree uses, never
the tool's reserve.
