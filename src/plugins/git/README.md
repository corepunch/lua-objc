# Git native Lua plugin

`Git` is libgit2 (vendored at `vendor/libgit2`, a pinned submodule) exposed to
Lua. Apps use it instead of running a `git` executable through `io.popen`,
which iOS does not allow. On the Mac it is the standalone plugin
`build/Git.dylib`, found by `require("Git")` through `package.cpath`. The iOS
hosts (`make ios-host`, `scripts/ipad/build.mk`) link it statically and add it
to `package.preload`, so the same `require("Git")` works there.

`scripts/libgit2/libgit2.mk` builds `libgit2.a` directly with Apple Clang for
`macosx`, `iphoneos` or `iphonesimulator`; the project Makefiles call it. It uses
the system zlib, CommonCrypto and SecureTransport, so nothing else is vendored.
SSH, NTLM and GSSAPI are off. Run `git submodule update --init vendor/libgit2`
after cloning; building needs Xcode command-line tools and Make.

```lua
local Git = require("Git")
local repo = assert(Git.open(path) or Git.init(path))  -- init creates folders; branch "main"
repo:add()                                 -- like `git add --all`; takes a path or array of paths
local id = assert(repo:commit("Message", { name = "Ada", email = "ada@example.com" }))
for _, commit in ipairs(repo:log({ limit = 10 })) do print(commit.shortId, commit.summary) end
repo:close()                               -- also on __gc / __close
```

| Call | Result |
|---|---|
| `Git.version()` | libgit2 release, `"1.9.7"` |
| `Git.init(path [, {initialBranch, bare}])` | repository |
| `Git.open(path)` | repository at a worktree or `.git` folder; parents are not searched |
| `repo:workdir()` | worktree path with a trailing `/` |
| `repo:head()` | `{branch, id, unborn, detached}` |
| `repo:status()` | `{path, index?, worktree?, oldPath?, conflicted?}` per changed path; `oldPath` on renames |
| `repo:files()` | tracked paths (`git ls-files`) |
| `repo:add([paths])` / `repo:unstage([paths])` | stage new, changed and deleted files (`git add --all`) / restore from HEAD (`git restore --staged`) |
| `repo:commit(message [, author])` | commit id; without an author, `user.name`/`user.email` |
| `repo:log([{limit, from}])` | `{id, shortId, summary, message, author, email, time}` newest first |
| `repo:branches()` | `{name, id, current}` |
| `repo:createBranch(name [, from])` / `repo:checkout(name)` | `true`; checkout is safe, never overwriting edits |
| `repo:createAndCheckoutBranch(name, from)` | create a local branch at a pinned revision and switch to it; removes the new ref if safe checkout fails |
| `repo:checkoutCommit(id)` | detach at an exact revision; requires a clean index/worktree and refuses ignored/untracked path collisions |
| `repo:diff([{staged}])` | unified patch text |
| `repo:diffBetween(base, revision)` | `{path, status, oldPath?}` for an immutable commit-to-commit diff; a nil/empty base means the empty tree |
| `repo:show(revision, path)` | file bytes at a revision |
| `repo:mergePreview(oursOid, theirsOid)` | clean auto-merged changed files (`A`, `M`, `D`) plus per-path conflict sides and deletion flags; no index or worktree writes |
| `repo:commitMerge(oursOid, theirsOid, message, resolutions [, author])` | commit a reviewed merge with both parents; resolutions map conflict paths to `"ours"`, `"theirs"`, `"delete"`, or `{content = string}` |
| `repo:treeFiles(revision)` | sorted `{path, mode}` entries from a commit tree; reads objects only, never checks out files |
| `repo:compare(local, remote)` | `{ahead, behind, relation}` where relation is `equal`, `local`, `remote`, or `diverged` |
| `repo:fastForward(revision)` | move the checked-out local branch to a descendant commit; requires a clean worktree and protects ignored/untracked files |
| `repo:remotes()` | `{name, url, branch?}` for each configured remote |
| `repo:setRemote(name, url [, branch])` | create/update an HTTPS or local file remote; refuses embedded credentials |
| `repo:fetch(name, branch, {username, token}, callback)` | async fetch of one branch to `refs/remotes/<name>/<branch>`; never checks out fetched content |
| `repo:push(name, {username, token}, callback)` | async push of HEAD using the configured destination or checked-out branch |
| `repo:push(name, {username, token}, branch, callback)` | async push HEAD to an explicit `refs/heads/<branch>` destination |
| `transfer:cancel()` | request cancellation; completion never reports success after cancellation |

Repository failures return `nil, message`; wrong argument types raise errors.
Paths are a string or an array of strings; omitted, they match everything.
Options are an optional table.
Local repository calls are synchronous. Push and fetch use an independent
repository handle on a system background queue. Push captures the current
HEAD object ID when started; fetch requires the requested branch explicitly
and updates only its remote-tracking ref. Both preserve TLS validation, refuse
redirects while authenticating, and accept credentials only for the configured
HTTPS URL. Push never forces a ref, including explicit branch pushes. Keep the
returned transfer handle until completion; collecting it cancels the operation.
Lua state shutdown disposes the callback safely while outstanding native work
finishes. Tokens exist only in memory and never enter Git config.

Fetched trees are object data until the app chooses what to accept. To clone a
reviewed project, initialize a fresh empty repository, set its `origin`, fetch
the selected branch, record the returned tracking-ref commit ID, then create
and check out a local branch at that exact ID. This retains the fetched commit
history and remote without running a Git executable. `treeFiles`, `show`,
`diffBetween`, and `compare` inspect immutable revisions without changing the
worktree.

For divergence, call `mergePreview(oursOid, theirsOid)` with pinned full commit
IDs. It calculates a three-way merge from the common ancestor in memory and
returns auto-merged changed files (`status` is `A`, `M`, or `D`) and unresolved
conflicts with `base`, `ours`, `theirs`, and `baseDeleted` / `oursDeleted` /
`theirsDeleted` flags. Binary sides retain their bytes and set a corresponding
`*Binary` flag. The preview changes no repository state. The app validates the
proposed project and asks the user to accept it before calling
`commitMerge(oursOid, theirsOid, message, resolutions, author)`. `resolutions`
maps every conflict path to `"ours"`, `"theirs"`, `"delete"`, or
`{content = validatedString}`. The method rechecks exact parent IDs and HEAD,
requires a clean worktree, rejects ignored/untracked collisions, dry-runs a safe
checkout, and creates a commit with both parents. It does not push. Checkouts
and fast-forwards also reject ignored/untracked path collisions before writing
files.
Each call re-reads the index from disk, so separate handles to one repository
see each other's changes.
