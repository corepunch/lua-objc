/*
 * Git: libgit2 repositories for Lua, without a git executable. iOS has no
 * process spawning, so Lua Studio cannot shell out to git; the same module
 * serves the Mac as a standalone plugin (build/Git.dylib, `require("Git")`)
 * and is statically linked and preloaded by the iOS hosts.
 *
 * Local operations are synchronous; push runs on a system background queue.
 * Failures of the repository return
 * `nil, message` like io.open; wrong argument types raise errors.
 */
#include <git2.h>
#include <git2/transaction.h>
#include <lauxlib.h>
#include <lua.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <sys/stat.h>
#include <stdatomic.h>
#include <dispatch/dispatch.h>

#define REPOSITORY "Git.Repository"
#define STATUS_FIELDS 6

typedef struct {
	git_repository *repo;
} Repository;

static int push_failure(lua_State *L) {
	const git_error *error = git_error_last();
	lua_pushnil(L);
	lua_pushstring(L, error && error->message ? error->message : "git operation failed");
	return 2;
}

static git_repository *check_repo(lua_State *L) {
	Repository *self = luaL_checkudata(L, 1, REPOSITORY);
	if (!self->repo) luaL_error(L, "repository is closed");
	return self->repo;
}

static int push_repo(lua_State *L, git_repository *repo) {
	Repository *self = lua_newuserdatauv(L, sizeof(Repository), 0);
	self->repo = repo;
	luaL_setmetatable(L, REPOSITORY);
	return 1;
}

static void push_oid(lua_State *L, const git_oid *oid) {
	char hex[GIT_OID_MAX_HEXSIZE + 1];
	git_oid_tostr(hex, sizeof(hex), oid);
	lua_pushstring(L, hex);
}

/* A string or array of strings as a pathspec; nil matches every path. The
 * pointer array is a userdata left on the stack, so it lives as long as the
 * call; the strings stay referenced by the argument itself. */
static git_strarray check_pathspec(lua_State *L, int index) {
	git_strarray pathspec = {NULL, 0};
	if (lua_isnoneornil(L, index)) return pathspec;
	if (lua_type(L, index) == LUA_TSTRING) {
		pathspec.strings = lua_newuserdatauv(L, sizeof(char *), 0);
		pathspec.strings[0] = (char *)lua_tostring(L, index);
		pathspec.count = 1;
		return pathspec;
	}
	luaL_argexpected(L, lua_istable(L, index), index, "string or array of paths");
	size_t count = (size_t)luaL_len(L, index);
	pathspec.strings = lua_newuserdatauv(L, (count ? count : 1) * sizeof(char *), 0);
	for (size_t i = 0; i < count; i++) {
		if (lua_rawgeti(L, index, (lua_Integer)i + 1) != LUA_TSTRING)
			luaL_error(L, "path %d must be a string", (int)i + 1);
		pathspec.strings[i] = (char *)lua_tostring(L, -1);
		lua_pop(L, 1);
	}
	pathspec.count = count;
	return pathspec;
}

/* An optional options table: absent or nil, else it must be a table. */
static int check_options(lua_State *L, int index) {
	if (lua_isnoneornil(L, index)) return 0;
	luaL_checktype(L, index, LUA_TTABLE);
	return 1;
}

/* A string field of a table argument, or fallback when absent. The string
 * stays referenced by the table. */
static const char *opt_string_field(lua_State *L, int index, const char *field, const char *fallback) {
	int type = lua_getfield(L, index, field);
	const char *value = fallback;
	if (type == LUA_TSTRING) value = lua_tostring(L, -1);
	else if (type != LUA_TNIL) luaL_error(L, "%s must be a string", field);
	lua_pop(L, 1);
	return value;
}

/* libgit2 caches a repository's index in memory; re-read it so a change made
 * through another handle or process is neither missed nor overwritten. */
static int open_index(git_index **out, git_repository *repo) {
	int result = git_repository_index(out, repo);
	if (result == 0 && (result = git_index_read(*out, 0)) < 0) {
		git_index_free(*out);
		*out = NULL;
	}
	return result;
}

static int git_lua_version(lua_State *L) {
	int major, minor, patch;
	git_libgit2_version(&major, &minor, &patch);
	lua_pushfstring(L, "%d.%d.%d", major, minor, patch);
	return 1;
}

/* Git.init(path [, {initialBranch = "main"}]) creates missing parent folders. */
static int git_lua_init(lua_State *L) {
	const char *path = luaL_checkstring(L, 1);
	git_repository_init_options options = GIT_REPOSITORY_INIT_OPTIONS_INIT;
	options.flags = GIT_REPOSITORY_INIT_MKPATH;
	options.initial_head = "main";
	if (check_options(L, 2)) {
		options.initial_head = opt_string_field(L, 2, "initialBranch", "main");
		lua_getfield(L, 2, "bare");
		if (lua_toboolean(L, -1)) options.flags |= GIT_REPOSITORY_INIT_BARE;
		lua_pop(L, 1);
	}
	git_repository *repo = NULL;
	if (git_repository_init_ext(&repo, path, &options) < 0) return push_failure(L);
	return push_repo(L, repo);
}

/* Git.open(path) opens the repository whose worktree or .git folder is path.
 * It does not search parent folders: an app that keeps a repository in its
 * documents must not silently adopt an enclosing one. */
static int git_lua_open(lua_State *L) {
	const char *path = luaL_checkstring(L, 1);
	git_repository *repo = NULL;
	if (git_repository_open_ext(&repo, path, GIT_REPOSITORY_OPEN_NO_SEARCH, NULL) < 0) return push_failure(L);
	return push_repo(L, repo);
}

static int repo_close(lua_State *L) {
	Repository *self = luaL_checkudata(L, 1, REPOSITORY);
	if (self->repo) git_repository_free(self->repo);
	self->repo = NULL;
	return 0;
}

static int repo_tostring(lua_State *L) {
	Repository *self = luaL_checkudata(L, 1, REPOSITORY);
	if (!self->repo) lua_pushliteral(L, "Git.Repository (closed)");
	else lua_pushfstring(L, "Git.Repository (%s)", git_repository_path(self->repo));
	return 1;
}

static int repo_workdir(lua_State *L) {
	const char *workdir = git_repository_workdir(check_repo(L));
	if (workdir) lua_pushstring(L, workdir); else lua_pushnil(L);
	return 1;
}

/* {branch, id, unborn, detached}; an unborn branch has a name but no id. */
static int repo_head(lua_State *L) {
	git_repository *repo = check_repo(L);
	lua_createtable(L, 0, 4);
	lua_pushboolean(L, git_repository_head_detached(repo) == 1);
	lua_setfield(L, -2, "detached");
	git_reference *head = NULL;
	int result = git_repository_head(&head, repo);
	if (result == GIT_EUNBORNBRANCH || result == GIT_ENOTFOUND) {
		lua_pushboolean(L, 1);
		lua_setfield(L, -2, "unborn");
		git_reference *symbolic = NULL;
		if (git_reference_lookup(&symbolic, repo, "HEAD") == 0) {
			const char *target = git_reference_symbolic_target(symbolic);
			if (target && strncmp(target, "refs/heads/", 11) == 0) {
				lua_pushstring(L, target + 11);
				lua_setfield(L, -2, "branch");
			}
			git_reference_free(symbolic);
		}
		return 1;
	}
	if (result < 0) return push_failure(L);
	lua_pushboolean(L, 0);
	lua_setfield(L, -2, "unborn");
	if (git_reference_is_branch(head)) {
		lua_pushstring(L, git_reference_shorthand(head));
		lua_setfield(L, -2, "branch");
	}
	push_oid(L, git_reference_target(head));
	lua_setfield(L, -2, "id");
	git_reference_free(head);
	return 1;
}

static const struct {
	unsigned int flag;
	const char *field;
	const char *value;
} STATUS_NAMES[] = {
	{GIT_STATUS_INDEX_NEW, "index", "added"},
	{GIT_STATUS_INDEX_MODIFIED, "index", "modified"},
	{GIT_STATUS_INDEX_DELETED, "index", "deleted"},
	{GIT_STATUS_INDEX_RENAMED, "index", "renamed"},
	{GIT_STATUS_INDEX_TYPECHANGE, "index", "typechange"},
	{GIT_STATUS_WT_NEW, "worktree", "untracked"},
	{GIT_STATUS_WT_MODIFIED, "worktree", "modified"},
	{GIT_STATUS_WT_DELETED, "worktree", "deleted"},
	{GIT_STATUS_WT_RENAMED, "worktree", "renamed"},
	{GIT_STATUS_WT_TYPECHANGE, "worktree", "typechange"},
	{GIT_STATUS_WT_UNREADABLE, "worktree", "unreadable"},
};

/* Array of {path, index?, worktree?, oldPath?, conflicted?}, sorted by path;
 * oldPath is set on renames. Ignored files are left out, and untracked
 * folders are listed file by file. */
static int repo_status(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_status_options options = GIT_STATUS_OPTIONS_INIT;
	options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
	options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS
		| GIT_STATUS_OPT_SORT_CASE_SENSITIVELY | GIT_STATUS_OPT_RENAMES_HEAD_TO_INDEX;
	git_status_list *list = NULL;
	if (git_status_list_new(&list, repo, &options) < 0) return push_failure(L);
	size_t count = git_status_list_entrycount(list);
	lua_createtable(L, (int)count, 0);
	for (size_t i = 0; i < count; i++) {
		const git_status_entry *entry = git_status_byindex(list, i);
		const git_diff_delta *delta = entry->index_to_workdir ? entry->index_to_workdir : entry->head_to_index;
		lua_createtable(L, 0, STATUS_FIELDS);
		lua_pushstring(L, delta->new_file.path ? delta->new_file.path : delta->old_file.path);
		lua_setfield(L, -2, "path");
		if (delta->status == GIT_DELTA_RENAMED) {
			lua_pushstring(L, delta->old_file.path);
			lua_setfield(L, -2, "oldPath");
		}
		for (size_t n = 0; n < sizeof(STATUS_NAMES) / sizeof(STATUS_NAMES[0]); n++) {
			if (!(entry->status & STATUS_NAMES[n].flag)) continue;
			lua_pushstring(L, STATUS_NAMES[n].value);
			lua_setfield(L, -2, STATUS_NAMES[n].field);
		}
		if (entry->status & GIT_STATUS_CONFLICTED) {
			lua_pushboolean(L, 1);
			lua_setfield(L, -2, "conflicted");
		}
		lua_rawseti(L, -2, (lua_Integer)i + 1);
	}
	git_status_list_free(list);
	return 1;
}

/* Tracked paths in the index, like `git ls-files`. */
static int repo_files(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_index *index = NULL;
	if (open_index(&index, repo) < 0) return push_failure(L);
	size_t count = git_index_entrycount(index);
	lua_createtable(L, (int)count, 0);
	for (size_t i = 0; i < count; i++) {
		lua_pushstring(L, git_index_get_byindex(index, i)->path);
		lua_rawseti(L, -2, (lua_Integer)i + 1);
	}
	git_index_free(index);
	return 1;
}

/* repo:add([paths]) stages new, modified and deleted files matching the
 * pathspecs, like `git add --all`. */
static int repo_add(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_strarray pathspec = check_pathspec(L, 2);
	git_index *index = NULL;
	if (open_index(&index, repo) < 0) return push_failure(L);
	int result = git_index_add_all(index, &pathspec, GIT_INDEX_ADD_DEFAULT, NULL, NULL);
	if (result == 0) result = git_index_update_all(index, &pathspec, NULL, NULL);
	if (result == 0) result = git_index_write(index);
	git_index_free(index);
	if (result < 0) return push_failure(L);
	lua_pushboolean(L, 1);
	return 1;
}

/* repo:unstage([paths]) restores index entries from HEAD, like
 * `git restore --staged`. Before the first commit it removes them. */
static int repo_unstage(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_strarray pathspec = check_pathspec(L, 2);
	git_object *head = NULL;
	int result = git_revparse_single(&head, repo, "HEAD");
	if (result == GIT_ENOTFOUND) {
		git_index *index = NULL;
		result = open_index(&index, repo);
		if (result == 0) result = git_index_remove_all(index, &pathspec, NULL, NULL);
		if (result == 0) result = git_index_write(index);
		git_index_free(index);
	} else if (result == 0) {
		result = git_reset_default(repo, head, &pathspec);
		git_object_free(head);
	}
	if (result < 0) return push_failure(L);
	lua_pushboolean(L, 1);
	return 1;
}

static int check_signature(lua_State *L, int index, git_repository *repo, git_signature **out) {
	if (!check_options(L, index)) return git_signature_default(out, repo);
	const char *name = opt_string_field(L, index, "name", NULL);
	const char *email = opt_string_field(L, index, "email", NULL);
	luaL_argcheck(L, name && email, index, "author needs name and email");
	return git_signature_now(out, name, email);
}

/* repo:commit(message [, {name, email}]) commits the index on HEAD and
 * returns the new commit id. Without an author, the repository's
 * user.name/user.email configuration is used. */
static int repo_commit(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *message = luaL_checkstring(L, 2);
	git_signature *author = NULL;
	git_index *index = NULL;
	git_tree *tree = NULL;
	git_commit *parent = NULL;
	git_oid tree_id, commit_id;
	int result = check_signature(L, 3, repo, &author);
	if (result == 0) result = open_index(&index, repo);
	if (result == 0) result = git_index_write_tree(&tree_id, index);
	if (result == 0) result = git_tree_lookup(&tree, repo, &tree_id);
	if (result == 0) {
		git_object *head = NULL;
		int found = git_revparse_single(&head, repo, "HEAD^{commit}");
		if (found == 0) parent = (git_commit *)head;
		else if (found != GIT_ENOTFOUND) result = found;
	}
	if (result == 0) {
		const git_commit *parents[] = {parent};
		result = git_commit_create(&commit_id, repo, "HEAD", author, author, NULL, message,
			tree, parent ? 1 : 0, parents);
	}
	git_commit_free(parent);
	git_tree_free(tree);
	git_index_free(index);
	git_signature_free(author);
	if (result < 0) return push_failure(L);
	push_oid(L, &commit_id);
	return 1;
}

static void push_commit(lua_State *L, git_commit *commit) {
	const git_signature *author = git_commit_author(commit);
	char short_id[8];
	git_oid_tostr(short_id, sizeof(short_id), git_commit_id(commit));
	lua_createtable(L, 0, 8);
	push_oid(L, git_commit_id(commit));
	lua_setfield(L, -2, "id");
	lua_pushstring(L, short_id);
	lua_setfield(L, -2, "shortId");
	lua_pushstring(L, git_commit_summary(commit) ? git_commit_summary(commit) : "");
	lua_setfield(L, -2, "summary");
	lua_pushstring(L, git_commit_message(commit));
	lua_setfield(L, -2, "message");
	lua_pushstring(L, author->name);
	lua_setfield(L, -2, "author");
	lua_pushstring(L, author->email);
	lua_setfield(L, -2, "email");
	lua_pushinteger(L, (lua_Integer)author->when.time);
	lua_setfield(L, -2, "time");
	if (git_commit_parentcount(commit) > 0) {
		push_oid(L, git_commit_parent_id(commit, 0));
		lua_setfield(L, -2, "parent");
	}
}

/* repo:log([{limit, from}]) lists commits reachable from `from` (default
 * HEAD), newest first. An unborn branch has an empty log. */
static int repo_log(lua_State *L) {
	git_repository *repo = check_repo(L);
	lua_Integer limit = -1;
	const char *from = "HEAD";
	if (check_options(L, 2)) {
		if (lua_getfield(L, 2, "limit") != LUA_TNIL) {
			int exact = 0;
			limit = lua_tointegerx(L, -1, &exact);
			if (!exact || limit < 0) luaL_error(L, "limit must be a non-negative integer");
		}
		lua_pop(L, 1);
		from = opt_string_field(L, 2, "from", "HEAD");
	}
	git_object *start = NULL;
	int result = git_revparse_single(&start, repo, from);
	if (result == GIT_ENOTFOUND && strcmp(from, "HEAD") == 0) {
		lua_newtable(L);
		return 1;
	}
	if (result < 0) return push_failure(L);
	git_revwalk *walk = NULL;
	result = git_revwalk_new(&walk, repo);
	if (result == 0) result = git_revwalk_sorting(walk, GIT_SORT_TOPOLOGICAL | GIT_SORT_TIME);
	if (result == 0) result = git_revwalk_push(walk, git_object_id(start));
	git_object_free(start);
	if (result < 0) {
		git_revwalk_free(walk);
		return push_failure(L);
	}
	lua_newtable(L);
	git_oid id;
	lua_Integer count = 0;
	while ((limit < 0 || count < limit) && (result = git_revwalk_next(&id, walk)) == 0) {
		git_commit *commit = NULL;
		if ((result = git_commit_lookup(&commit, repo, &id)) < 0) break;
		push_commit(L, commit);
		git_commit_free(commit);
		lua_rawseti(L, -2, ++count);
	}
	git_revwalk_free(walk);
	if (result < 0 && result != GIT_ITEROVER) return push_failure(L);
	return 1;
}

/* Local branches: array of {name, id, current}. */
static int repo_branches(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_branch_iterator *iterator = NULL;
	if (git_branch_iterator_new(&iterator, repo, GIT_BRANCH_LOCAL) < 0) return push_failure(L);
	lua_newtable(L);
	git_reference *ref = NULL;
	git_branch_t type;
	lua_Integer count = 0;
	int result;
	while ((result = git_branch_next(&ref, &type, iterator)) == 0) {
		const char *name = NULL;
		git_branch_name(&name, ref);
		lua_createtable(L, 0, 3);
		lua_pushstring(L, name);
		lua_setfield(L, -2, "name");
		if (git_reference_target(ref)) {
			push_oid(L, git_reference_target(ref));
			lua_setfield(L, -2, "id");
		}
		lua_pushboolean(L, git_branch_is_head(ref) == 1);
		lua_setfield(L, -2, "current");
		lua_rawseti(L, -2, ++count);
		git_reference_free(ref);
	}
	git_branch_iterator_free(iterator);
	if (result != GIT_ITEROVER) return push_failure(L);
	return 1;
}

/* repo:createBranch(name [, from]) branches from a revision (default HEAD)
 * without checking it out. */
static int repo_create_branch(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2);
	const char *from = luaL_optstring(L, 3, "HEAD");
	git_object *target = NULL;
	git_reference *branch = NULL;
	int result = git_revparse_single(&target, repo, from);
	if (result == 0) {
		git_commit *commit = NULL;
		result = git_commit_lookup(&commit, repo, git_object_id(target));
		if (result == 0) result = git_branch_create(&branch, repo, name, commit, 0);
		git_commit_free(commit);
	}
	git_object_free(target);
	git_reference_free(branch);
	if (result < 0) return push_failure(L);
	lua_pushboolean(L, 1);
	return 1;
}

typedef struct { char *blocked_path; git_tree *target_tree; } CheckoutGuard;

static int checkout_guard(git_checkout_notify_t why, const char *path,
	const git_diff_file *baseline, const git_diff_file *target,
	const git_diff_file *workdir, void *payload) {
	CheckoutGuard *guard = payload;
	if (why & GIT_CHECKOUT_NOTIFY_CONFLICT) {
		guard->blocked_path = strdup(path ? path : "unknown path");
		return GIT_EUSER;
	}
	return 0;
}

static void protect_checkout(git_checkout_options *options, CheckoutGuard *guard, git_tree *target_tree) {
	options->notify_flags = GIT_CHECKOUT_NOTIFY_CONFLICT;
	options->notify_cb = checkout_guard;
	options->notify_payload = guard;
	guard->target_tree = target_tree;
}

typedef struct { git_repository *repo; git_index *index; CheckoutGuard *guard; } CheckoutCollision;

static int checkout_collision_cb(const char *root, const git_tree_entry *entry, void *payload) {
	if (git_tree_entry_type(entry) == GIT_OBJECT_TREE) return 0;
	CheckoutCollision *check = payload;
	const char *name = git_tree_entry_name(entry);
	const char *prefix = root ? root : "";
	char *path = malloc(strlen(prefix) + strlen(name) + 1);
	if (!path) return GIT_ERROR;
	sprintf(path, "%s%s", prefix, name);
	if (git_index_get_bypath(check->index, path, 0)) { free(path); return 0; }
	const char *workdir = git_repository_workdir(check->repo);
	char *disk_path = malloc(strlen(workdir) + strlen(path) + 1);
	if (!disk_path) { free(path); return GIT_ERROR; }
	sprintf(disk_path, "%s%s", workdir, path);
	struct stat info;
	int exists = stat(disk_path, &info) == 0;
	free(disk_path);
	if (exists) {
		check->guard->blocked_path = path;
		return GIT_EUSER;
	}
	free(path);
	return 0;
}

/* libgit2's SAFE checkout can replace ignored files without treating them as
 * conflicts. Inspect the target tree before checkout and refuse any target
 * path that exists on disk but is absent from the current index. */
static int protect_untracked_collisions(git_repository *repo, git_tree *tree, CheckoutGuard *guard) {
	git_index *index = NULL;
	int result = open_index(&index, repo);
	if (result == 0) {
		CheckoutCollision check = { repo, index, guard };
		result = git_tree_walk(tree, GIT_TREEWALK_PRE, checkout_collision_cb, &check);
	}
	git_index_free(index);
	return result;
}

static int checkout_failure(lua_State *L, int result, CheckoutGuard *guard) {
	if (guard->blocked_path) {
		lua_pushnil(L);
		lua_pushfstring(L, "Checkout would replace an untracked or ignored file: %s", guard->blocked_path);
		free(guard->blocked_path);
		return 2;
	}
	return push_failure(L);
}

/* repo:checkout(branch) switches to a local branch. The checkout is safe:
 * it fails instead of overwriting uncommitted changes to affected files. */
static int repo_checkout(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2);
	git_reference *branch = NULL;
	git_object *tree = NULL;
	git_checkout_options options = GIT_CHECKOUT_OPTIONS_INIT;
	CheckoutGuard guard = {0};
	options.checkout_strategy = GIT_CHECKOUT_SAFE;
	int result = git_branch_lookup(&branch, repo, name, GIT_BRANCH_LOCAL);
	if (result == 0) result = git_reference_peel(&tree, branch, GIT_OBJECT_TREE);
	protect_checkout(&options, &guard, (git_tree *)tree);
	if (result == 0) result = protect_untracked_collisions(repo, (git_tree *)tree, &guard);
	if (result == 0) result = git_checkout_tree(repo, tree, &options);
	if (result == 0) result = git_repository_set_head(repo, git_reference_name(branch));
	git_object_free(tree);
	git_reference_free(branch);
	if (result < 0) return checkout_failure(L, result, &guard);
	free(guard.blocked_path);
	lua_pushboolean(L, 1);
	return 1;
}

/* Create a named branch from a pinned revision and switch to it. If SAFE
 * checkout rejects a conflicting ignored/untracked path, remove the new ref
 * so a failed preservation attempt leaves no orphan branch behind. */
static int repo_create_and_checkout_branch(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2), *from = luaL_optstring(L, 3, "HEAD");
	git_status_options status_options = GIT_STATUS_OPTIONS_INIT;
	status_options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
	status_options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS;
	git_status_list *status = NULL;
	int result = git_status_list_new(&status, repo, &status_options);
	if (result == 0 && git_status_list_entrycount(status) > 0) {
		git_status_list_free(status);
		lua_pushnil(L); lua_pushliteral(L, "Cannot switch branches with local changes"); return 2;
	}
	git_status_list_free(status);
	git_object *object = NULL;
	git_commit *commit = NULL;
	git_reference *branch = NULL;
	git_object *tree = NULL;
	CheckoutGuard guard = {0};
	git_checkout_options options = GIT_CHECKOUT_OPTIONS_INIT;
	options.checkout_strategy = GIT_CHECKOUT_SAFE;
	if (result == 0) result = git_revparse_single(&object, repo, from);
	if (result == 0) result = git_commit_lookup(&commit, repo, git_object_id(object));
	if (result == 0) result = git_branch_create(&branch, repo, name, commit, 0);
	if (result == 0) result = git_reference_peel(&tree, branch, GIT_OBJECT_TREE);
	protect_checkout(&options, &guard, (git_tree *)tree);
	if (result == 0) result = protect_untracked_collisions(repo, (git_tree *)tree, &guard);
	if (result == 0) result = git_checkout_tree(repo, tree, &options);
	if (result == 0) result = git_repository_set_head(repo, git_reference_name(branch));
	if (result < 0 && branch) git_branch_delete(branch);
	git_object_free(tree);
	git_reference_free(branch);
	git_commit_free(commit);
	git_object_free(object);
	if (result < 0) return checkout_failure(L, result, &guard);
	free(guard.blocked_path);
	lua_pushboolean(L, 1);
	return 1;
}

/* A revision checkout is detached and only allowed when no worktree/index
 * changes exist. SAFE also protects ignored and untracked files that status
 * intentionally does not report. */
static int repo_checkout_commit(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *revision = luaL_checkstring(L, 2);
	git_status_options status_options = GIT_STATUS_OPTIONS_INIT;
	status_options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
	status_options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS;
	git_status_list *status = NULL;
	int result = git_status_list_new(&status, repo, &status_options);
	if (result == 0 && git_status_list_entrycount(status) > 0) {
		git_status_list_free(status);
		lua_pushnil(L); lua_pushliteral(L, "Cannot switch revisions with local changes"); return 2;
	}
	git_status_list_free(status);
	git_object *object = NULL;
	git_commit *commit = NULL;
	git_tree *tree = NULL;
	git_checkout_options options = GIT_CHECKOUT_OPTIONS_INIT;
	CheckoutGuard guard = {0};
	options.checkout_strategy = GIT_CHECKOUT_SAFE;
	if (result == 0) result = git_revparse_single(&object, repo, revision);
	if (result == 0) result = git_commit_lookup(&commit, repo, git_object_id(object));
	if (result == 0) result = git_commit_tree(&tree, commit);
	protect_checkout(&options, &guard, tree);
	if (result == 0) result = protect_untracked_collisions(repo, tree, &guard);
	if (result == 0) result = git_checkout_tree(repo, (git_object *)commit, &options);
	if (result == 0) result = git_repository_set_head_detached(repo, git_commit_id(commit));
	git_commit_free(commit);
	git_tree_free(tree);
	git_object_free(object);
	if (result < 0) return checkout_failure(L, result, &guard);
	free(guard.blocked_path);
	lua_pushboolean(L, 1);
	return 1;
}

/* `repo:treeFiles(revision)` is an inspection primitive: it reads the object
 * database only and never checks out or executes a tree. */
static int tree_file_cb(const char *root, const git_tree_entry *entry, void *payload) {
	if (git_tree_entry_type(entry) == GIT_OBJECT_TREE) return 0;
	lua_State *L = payload;
	lua_pushstring(L, root);
	lua_pushstring(L, git_tree_entry_name(entry));
	lua_concat(L, 2);
	lua_createtable(L, 0, 2);
	lua_pushvalue(L, -2); lua_setfield(L, -2, "path");
	lua_pushinteger(L, git_tree_entry_filemode(entry)); lua_setfield(L, -2, "mode");
	lua_rawseti(L, -3, (lua_Integer)lua_rawlen(L, -3) + 1);
	lua_pop(L, 1);
	return 0;
}

static int repo_tree_files(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *revision = luaL_checkstring(L, 2);
	git_object *object = NULL;
	git_commit *commit = NULL;
	git_tree *tree = NULL;
	int result = git_revparse_single(&object, repo, revision);
	if (result == 0) result = git_commit_lookup(&commit, repo, git_object_id(object));
	if (result == 0) result = git_commit_tree(&tree, commit);
	git_commit_free(commit);
	git_object_free(object);
	if (result < 0) { git_tree_free(tree); return push_failure(L); }
	lua_newtable(L);
	result = git_tree_walk(tree, GIT_TREEWALK_PRE, tree_file_cb, L);
	git_tree_free(tree);
	if (result < 0) return push_failure(L);
	return 1;
}

/* Reports commit ancestry without changing refs or the worktree. */
static int repo_compare(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *local_ref = luaL_checkstring(L, 2), *remote_ref = luaL_checkstring(L, 3);
	git_object *local_object = NULL, *remote_object = NULL;
	git_commit *local_commit = NULL, *remote_commit = NULL;
	int result = git_revparse_single(&local_object, repo, local_ref);
	if (result == 0) result = git_revparse_single(&remote_object, repo, remote_ref);
	if (result == 0) result = git_commit_lookup(&local_commit, repo, git_object_id(local_object));
	if (result == 0) result = git_commit_lookup(&remote_commit, repo, git_object_id(remote_object));
	git_object_free(local_object); git_object_free(remote_object);
	if (result < 0) { git_commit_free(local_commit); git_commit_free(remote_commit); return push_failure(L); }
	size_t ahead = 0, behind = 0;
	result = git_graph_ahead_behind(&ahead, &behind, repo, git_commit_id(local_commit), git_commit_id(remote_commit));
	git_oid merge_base;
	int base_result = result == 0 ? git_merge_base(&merge_base, repo,
		git_commit_id(local_commit), git_commit_id(remote_commit)) : result;
	int unrelated = base_result == GIT_ENOTFOUND;
	git_commit_free(local_commit); git_commit_free(remote_commit);
	if (result < 0) return push_failure(L);
	if (base_result < 0 && !unrelated) return push_failure(L);
	lua_createtable(L, 0, 3);
	lua_pushinteger(L, (lua_Integer)ahead); lua_setfield(L, -2, "ahead");
	lua_pushinteger(L, (lua_Integer)behind); lua_setfield(L, -2, "behind");
	lua_pushstring(L, unrelated ? "unrelated" : ahead == 0 && behind == 0 ? "equal" : behind == 0 ? "local" : ahead == 0 ? "remote" : "diverged");
	lua_setfield(L, -2, "relation");
	return 1;
}

static int repo_fast_forward(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *revision = luaL_checkstring(L, 2);
	git_status_options status_options = GIT_STATUS_OPTIONS_INIT;
	status_options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
	status_options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS;
	git_status_list *status = NULL;
	int result = git_status_list_new(&status, repo, &status_options);
	if (result == 0 && git_status_list_entrycount(status) > 0) {
		git_status_list_free(status);
		lua_pushnil(L); lua_pushliteral(L, "Cannot fast-forward with local changes"); return 2;
	}
	git_status_list_free(status);
	git_reference *head = NULL;
	git_reference *updated_head = NULL;
	git_object *object = NULL;
	git_commit *current = NULL, *target = NULL;
	if (result == 0) result = git_repository_head(&head, repo);
	if (result == 0 && !git_reference_is_branch(head)) {
		lua_pushnil(L); lua_pushliteral(L, "Fast-forward requires a checked-out local branch");
		git_reference_free(head); return 2;
	}
	if (result == 0) result = git_commit_lookup(&current, repo, git_reference_target(head));
	if (result == 0) result = git_revparse_single(&object, repo, revision);
	if (result == 0) result = git_commit_lookup(&target, repo, git_object_id(object));
	if (result == 0 && git_graph_descendant_of(repo, git_commit_id(target), git_commit_id(current)) != 1) {
		git_reference_free(head); git_object_free(object); git_commit_free(current); git_commit_free(target);
		lua_pushnil(L); lua_pushliteral(L, "Target is not a fast-forward of the current branch"); return 2;
	}
	git_checkout_options options = GIT_CHECKOUT_OPTIONS_INIT;
	CheckoutGuard guard = {0};
	git_tree *target_tree = NULL;
	options.checkout_strategy = GIT_CHECKOUT_SAFE;
	if (result == 0) result = git_commit_tree(&target_tree, target);
	protect_checkout(&options, &guard, target_tree);
	if (result == 0) result = protect_untracked_collisions(repo, target_tree, &guard);
	if (result == 0) result = git_checkout_tree(repo, (git_object *)target, &options);
	if (result == 0) result = git_reference_set_target(&updated_head, head, git_commit_id(target), "Fast-forward branch");
	git_tree_free(target_tree);
	git_reference_free(updated_head); git_reference_free(head); git_object_free(object); git_commit_free(current); git_commit_free(target);
	if (result < 0) return checkout_failure(L, result, &guard);
	free(guard.blocked_path);
	lua_pushboolean(L, 1);
	return 1;
}

/* Returns changed paths between two immutable commits, without touching the
 * index or worktree. */
static int changed_file_cb(const git_diff_delta *delta, float progress, void *payload) {
	lua_State *L = payload;
	lua_createtable(L, 0, 3);
	lua_pushstring(L, delta->new_file.path ? delta->new_file.path : delta->old_file.path); lua_setfield(L, -2, "path");
	char status[2] = { git_diff_status_char(delta->status), '\0' };
	lua_pushstring(L, status); lua_setfield(L, -2, "status");
	if (delta->status == GIT_DELTA_RENAMED) { lua_pushstring(L, delta->old_file.path); lua_setfield(L, -2, "oldPath"); }
	lua_rawseti(L, -2, (lua_Integer)lua_rawlen(L, -2) + 1);
	return 0;
}

static int repo_diff_between(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *base_ref = luaL_optstring(L, 2, ""), *target_ref = luaL_checkstring(L, 3);
	git_object *base_object = NULL, *target_object = NULL;
	git_commit *base_commit = NULL, *target_commit = NULL;
	git_tree *base_tree = NULL, *target_tree = NULL;
	int result = *base_ref ? git_revparse_single(&base_object, repo, base_ref) : 0;
	if (result == 0) result = git_revparse_single(&target_object, repo, target_ref);
	if (result == 0 && base_object) result = git_commit_lookup(&base_commit, repo, git_object_id(base_object));
	if (result == 0) result = git_commit_lookup(&target_commit, repo, git_object_id(target_object));
	if (result == 0 && base_commit) result = git_commit_tree(&base_tree, base_commit);
	if (result == 0) result = git_commit_tree(&target_tree, target_commit);
	git_object_free(base_object); git_object_free(target_object);
	git_commit_free(base_commit); git_commit_free(target_commit);
	git_diff *diff = NULL;
	if (result == 0) result = git_diff_tree_to_tree(&diff, repo, base_tree, target_tree, NULL);
	git_tree_free(base_tree); git_tree_free(target_tree);
	if (result < 0) { git_diff_free(diff); return push_failure(L); }
	lua_newtable(L);
	result = git_diff_foreach(diff, changed_file_cb, NULL, NULL, NULL, L);
	git_diff_free(diff);
	if (result < 0) return push_failure(L);
	return 1;
}

/* repo:diff([{staged = true}]) returns a unified patch: unstaged changes
 * (index to worktree) by default, staged ones (HEAD to index) on request. */
static int repo_diff(lua_State *L) {
	git_repository *repo = check_repo(L);
	int staged = 0;
	if (check_options(L, 2)) {
		lua_getfield(L, 2, "staged");
		staged = lua_toboolean(L, -1);
		lua_pop(L, 1);
	}
	git_diff *diff = NULL;
	int result;
	if (staged) {
		git_object *tree = NULL;
		result = git_revparse_single(&tree, repo, "HEAD^{tree}");
		if (result == GIT_ENOTFOUND) result = 0;
		if (result == 0) result = git_diff_tree_to_index(&diff, repo, (git_tree *)tree, NULL, NULL);
		git_object_free(tree);
	} else {
		result = git_diff_index_to_workdir(&diff, repo, NULL, NULL);
	}
	git_buf patch = GIT_BUF_INIT;
	if (result == 0) result = git_diff_to_buf(&patch, diff, GIT_DIFF_FORMAT_PATCH);
	git_diff_free(diff);
	if (result < 0) {
		git_buf_dispose(&patch);
		return push_failure(L);
	}
	lua_pushlstring(L, patch.ptr ? patch.ptr : "", patch.size);
	git_buf_dispose(&patch);
	return 1;
}

/* repo:show(revision, path) returns a file's bytes at a revision, like
 * `git show revision:path`. */
static int repo_show(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *revision = luaL_checkstring(L, 2);
	const char *path = luaL_checkstring(L, 3);
	lua_pushfstring(L, "%s:%s", revision, path);
	git_object *object = NULL;
	int result = git_revparse_single(&object, repo, lua_tostring(L, -1));
	lua_pop(L, 1);
	if (result < 0) return push_failure(L);
	if (git_object_type(object) != GIT_OBJECT_BLOB) {
		git_object_free(object);
		lua_pushnil(L);
		lua_pushfstring(L, "%s is not a file at %s", path, revision);
		return 2;
	}
	git_blob *blob = (git_blob *)object;
	lua_pushlstring(L, git_blob_rawcontent(blob), (size_t)git_blob_rawsize(blob));
	git_object_free(object);
	return 1;
}

static int lookup_merge_commits(git_repository *repo, const char *ours_ref, const char *theirs_ref,
	git_commit **ours, git_commit **theirs, git_commit **base) {
	git_object *ours_object = NULL, *theirs_object = NULL;
	int result = git_revparse_single(&ours_object, repo, ours_ref);
	if (result == 0) result = git_revparse_single(&theirs_object, repo, theirs_ref);
	if (result == 0) result = git_commit_lookup(ours, repo, git_object_id(ours_object));
	if (result == 0) result = git_commit_lookup(theirs, repo, git_object_id(theirs_object));
	git_oid base_id;
	if (result == 0) result = git_merge_base(&base_id, repo, git_commit_id(*ours), git_commit_id(*theirs));
	if (result == 0) result = git_commit_lookup(base, repo, &base_id);
	git_object_free(ours_object); git_object_free(theirs_object);
	return result;
}

static int push_blob_entry(lua_State *L, git_repository *repo, const git_index_entry *entry) {
	if (!entry) { lua_pushnil(L); return 0; }
	git_blob *blob = NULL;
	if (git_blob_lookup(&blob, repo, &entry->id) < 0) { lua_pushnil(L); return 0; }
	int binary = git_blob_is_binary(blob);
	lua_pushlstring(L, git_blob_rawcontent(blob), (size_t)git_blob_rawsize(blob));
	git_blob_free(blob);
	return binary;
}

static void push_tree_blob(lua_State *L, git_repository *repo, git_tree *tree, const char *path, int *binary) {
	git_tree_entry *entry = NULL;
	*binary = 0;
	if (!tree || git_tree_entry_bypath(&entry, tree, path) < 0 || git_tree_entry_type(entry) != GIT_OBJECT_BLOB) {
		lua_pushnil(L); return;
	}
	git_blob *blob = NULL;
	if (git_blob_lookup(&blob, repo, git_tree_entry_id(entry)) < 0) { git_tree_entry_free(entry); lua_pushnil(L); return; }
	*binary = git_blob_is_binary(blob);
	lua_pushlstring(L, git_blob_rawcontent(blob), (size_t)git_blob_rawsize(blob));
	git_blob_free(blob); git_tree_entry_free(entry);
}

static int merge_conflicts_to_lua(lua_State *L, git_repository *repo, git_index *index,
	git_tree *base_tree, git_tree *ours_tree, git_tree *theirs_tree) {
	lua_newtable(L);
	git_index_conflict_iterator *iterator = NULL;
	int result = git_index_conflict_iterator_new(&iterator, index);
	if (result < 0) return result;
	const git_index_entry *ancestor, *ours, *theirs;
	int n = 0;
	while ((result = git_index_conflict_next(&ancestor, &ours, &theirs, iterator)) == 0) {
		const char *path = ours ? ours->path : theirs ? theirs->path : ancestor->path;
		lua_createtable(L, 0, 9);
		lua_pushstring(L, path); lua_setfield(L, -2, "path");
		lua_pushliteral(L, "C"); lua_setfield(L, -2, "status");
		lua_pushboolean(L, ancestor == NULL); lua_setfield(L, -2, "baseDeleted");
		lua_pushboolean(L, ours == NULL); lua_setfield(L, -2, "oursDeleted");
		lua_pushboolean(L, theirs == NULL); lua_setfield(L, -2, "theirsDeleted");
		int binary = 0;
		push_tree_blob(L, repo, base_tree, path, &binary); lua_setfield(L, -2, "base");
		if (binary) { lua_pushboolean(L, 1); lua_setfield(L, -2, "baseBinary"); }
		push_tree_blob(L, repo, ours_tree, path, &binary); lua_setfield(L, -2, "ours");
		if (binary) { lua_pushboolean(L, 1); lua_setfield(L, -2, "oursBinary"); }
		push_tree_blob(L, repo, theirs_tree, path, &binary); lua_setfield(L, -2, "theirs");
		if (binary) { lua_pushboolean(L, 1); lua_setfield(L, -2, "theirsBinary"); }
		lua_rawseti(L, -2, ++n);
	}
	git_index_conflict_iterator_free(iterator);
	return result == GIT_ITEROVER ? 0 : result;
}

typedef struct { lua_State *L; git_index *index; int count; } MergeDeletionList;
static int merge_deletion_cb(const char *root, const git_tree_entry *entry, void *payload) {
	MergeDeletionList *list = payload;
	if (git_tree_entry_type(entry) == GIT_OBJECT_TREE) return 0;
	char *path = malloc(strlen(root) + strlen(git_tree_entry_name(entry)) + 1);
	strcpy(path, root); strcat(path, git_tree_entry_name(entry));
	const git_index_entry *ancestor = NULL, *ours = NULL, *theirs = NULL;
	if (git_index_conflict_get(&ancestor, &ours, &theirs, list->index, path) == 0) { free(path); return 0; }
	if (!git_index_get_bypath(list->index, path, 0)) {
		lua_State *L = list->L;
		lua_createtable(L, 0, 2);
		lua_pushstring(L, path); lua_setfield(L, -2, "path");
		lua_pushliteral(L, "D"); lua_setfield(L, -2, "status");
		lua_rawseti(L, -2, ++list->count);
	}
	free(path);
	return 0;
}

/* In-memory merge review. This only reads commit trees and returns changed
 * clean results plus unresolved paths; it never writes the index or worktree. */
static int repo_merge_preview(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *ours_ref = luaL_checkstring(L, 2), *theirs_ref = luaL_checkstring(L, 3);
	git_commit *ours = NULL, *theirs = NULL, *base = NULL;
	int result = lookup_merge_commits(repo, ours_ref, theirs_ref, &ours, &theirs, &base);
	if (result < 0) { git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return push_failure(L); }
	git_tree *base_tree = NULL, *ours_tree = NULL, *theirs_tree = NULL;
	result = git_commit_tree(&base_tree, base);
	if (result == 0) result = git_commit_tree(&ours_tree, ours);
	if (result == 0) result = git_commit_tree(&theirs_tree, theirs);
	git_index *index = NULL;
	if (result == 0) result = git_merge_trees(&index, repo, base_tree, ours_tree, theirs_tree, NULL);
	if (result < 0) { git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return push_failure(L); }
	lua_createtable(L, 0, 5);
	push_oid(L, git_commit_id(base)); lua_setfield(L, -2, "base");
	push_oid(L, git_commit_id(ours)); lua_setfield(L, -2, "ours");
	push_oid(L, git_commit_id(theirs)); lua_setfield(L, -2, "theirs");
	lua_newtable(L);
	int file_count = 0;
	for (size_t i = 0; i < git_index_entrycount(index); i++) {
		const git_index_entry *entry = git_index_get_byindex(index, i);
		if (GIT_INDEX_ENTRY_STAGE(entry) != 0) continue;
		git_tree_entry *old = NULL;
		int old_result = git_tree_entry_bypath(&old, ours_tree, entry->path);
		int unchanged = old_result == 0 && git_oid_equal(git_tree_entry_id(old), &entry->id)
			&& git_tree_entry_filemode(old) == entry->mode;
		git_tree_entry_free(old);
		if (unchanged) continue;
		lua_createtable(L, 0, 4);
		lua_pushstring(L, entry->path); lua_setfield(L, -2, "path");
		lua_pushstring(L, old_result == GIT_ENOTFOUND ? "A" : "M"); lua_setfield(L, -2, "status");
		int binary = push_blob_entry(L, repo, entry);
		lua_setfield(L, -2, "content");
		if (binary) { lua_pushboolean(L, 1); lua_setfield(L, -2, "binary"); }
		lua_rawseti(L, -2, ++file_count);
	}
	MergeDeletionList deletions = {L, index, file_count};
	result = git_tree_walk(ours_tree, GIT_TREEWALK_PRE, merge_deletion_cb, &deletions);
	if (result < 0) {
		lua_pop(L, 2); git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree);
		git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return push_failure(L);
	}
	lua_setfield(L, -2, "files");
	int conflict_result = merge_conflicts_to_lua(L, repo, index, base_tree, ours_tree, theirs_tree);
	if (conflict_result == 0) lua_setfield(L, -2, "conflicts");
	git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree);
	git_commit_free(ours); git_commit_free(theirs); git_commit_free(base);
	if (conflict_result < 0) return push_failure(L);
	return 1;
}

static int repo_commit_merge(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *ours_ref = luaL_checkstring(L, 2), *theirs_ref = luaL_checkstring(L, 3);
	const char *message = luaL_checkstring(L, 4);
	luaL_checktype(L, 5, LUA_TTABLE);
	git_reference *head = NULL;
	int result = git_repository_head(&head, repo);
	if (result < 0) return push_failure(L);
	if (!git_reference_is_branch(head)) { git_reference_free(head); lua_pushnil(L); lua_pushliteral(L, "Merge requires a checked-out local branch"); return 2; }
	git_commit *ours = NULL, *theirs = NULL, *base = NULL;
	result = lookup_merge_commits(repo, ours_ref, theirs_ref, &ours, &theirs, &base);
	if (result == 0) {
		char ours_hex[GIT_OID_MAX_HEXSIZE + 1], theirs_hex[GIT_OID_MAX_HEXSIZE + 1];
		git_oid_tostr(ours_hex, sizeof(ours_hex), git_commit_id(ours));
		git_oid_tostr(theirs_hex, sizeof(theirs_hex), git_commit_id(theirs));
		if (strcmp(ours_ref, ours_hex) || strcmp(theirs_ref, theirs_hex)) result = GIT_EINVALIDSPEC;
	}
	if (result == 0 && !git_oid_equal(git_reference_target(head), git_commit_id(ours))) {
		lua_pushnil(L); lua_pushliteral(L, "Merge preview is stale: HEAD changed"); result = 1;
	}
	if (result != 0) { git_reference_free(head); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); if (result == 1) return 2; return push_failure(L); }
	git_status_options status_options = GIT_STATUS_OPTIONS_INIT;
	status_options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR;
	status_options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS;
	git_status_list *status = NULL;
	result = git_status_list_new(&status, repo, &status_options);
	if (result == 0 && git_status_list_entrycount(status) > 0) {
		git_status_list_free(status); git_reference_free(head); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base);
		lua_pushnil(L); lua_pushliteral(L, "Cannot merge with local changes"); return 2;
	}
	git_status_list_free(status);
	git_tree *base_tree = NULL, *ours_tree = NULL, *theirs_tree = NULL;
	if (result == 0) result = git_commit_tree(&base_tree, base);
	if (result == 0) result = git_commit_tree(&ours_tree, ours);
	if (result == 0) result = git_commit_tree(&theirs_tree, theirs);
	git_index *index = NULL;
	if (result == 0) result = git_merge_trees(&index, repo, base_tree, ours_tree, theirs_tree, NULL);
	if (result < 0) goto merge_cleanup;
	git_index_conflict_iterator *iterator = NULL;
	result = git_index_conflict_iterator_new(&iterator, index);
	if (result < 0) goto merge_cleanup;
	const git_index_entry *ancestor, *ours_entry, *theirs_entry;
	while ((result = git_index_conflict_next(&ancestor, &ours_entry, &theirs_entry, iterator)) == 0) {
		const char *path = ours_entry ? ours_entry->path : theirs_entry ? theirs_entry->path : ancestor->path;
		lua_getfield(L, 5, path);
		if (lua_isnil(L, -1)) { lua_pop(L, 1); result = GIT_ECONFLICT; break; }
		int choice = lua_type(L, -1) == LUA_TSTRING ? 1 : lua_type(L, -1) == LUA_TTABLE ? 2 : 0;
		int choice_type = choice;
		const git_index_entry *selected = NULL;
		if (choice == 1) {
			const char *value = lua_tostring(L, -1);
			if (strcmp(value, "ours") == 0) selected = ours_entry;
			else if (strcmp(value, "theirs") == 0) selected = theirs_entry;
			else if (strcmp(value, "delete") != 0) choice = 0;
		} else if (choice == 2) {
			lua_getfield(L, -1, "content");
			if (lua_type(L, -1) != LUA_TSTRING) choice = 0;
		}
		git_index_entry selected_copy = {0};
		char *selected_path = NULL;
		if (selected) { selected_copy = *selected; selected_path = strdup(selected->path); selected_copy.path = selected_path; }
		unsigned int replacement_mode = selected ? selected_copy.mode : ours_entry ? ours_entry->mode : theirs_entry ? theirs_entry->mode : GIT_FILEMODE_BLOB;
		if (choice == 0) { lua_pop(L, choice_type == 2 ? 2 : 1); free(selected_path); result = GIT_EINVALIDSPEC; break; }
		char *path_copy = strdup(path);
		int remove_result = git_index_conflict_remove(index, path_copy);
		if (remove_result == 0 && choice == 2) {
			size_t size; const char *content = lua_tolstring(L, -1, &size); git_oid oid;
			remove_result = git_blob_create_frombuffer(&oid, repo, content, size);
			if (remove_result == 0) {
				git_index_entry replacement = {0}; replacement.path = path_copy; replacement.id = oid;
				replacement.mode = replacement_mode;
				remove_result = git_index_add(index, &replacement);
			}
		} else if (remove_result == 0 && selected) {
			git_index_entry replacement = selected_copy; replacement.path = path_copy;
			remove_result = git_index_add(index, &replacement);
		}
		free(selected_path); free(path_copy); lua_pop(L, choice_type == 2 ? 2 : 1);
		if (remove_result < 0) { result = remove_result; break; }
	}
	git_index_conflict_iterator_free(iterator);
	if (result == GIT_ITEROVER) result = 0;
	if (result < 0) {
		if (result == GIT_ECONFLICT) { lua_pushnil(L); lua_pushliteral(L, "Every merge conflict needs a resolution"); result = 1; goto merge_cleanup; }
		if (result == GIT_EINVALIDSPEC) { lua_pushnil(L); lua_pushliteral(L, "Resolution must be ours, theirs, delete, or {content = string}"); result = 1; goto merge_cleanup; }
		goto merge_cleanup;
	}
	/* Refuse stale resolution maps too: every provided path must still be a
	 * conflict in this exact merge, preventing UI edits from silently vanishing. */
	git_oid tree_id;
	result = git_index_write_tree_to(&tree_id, index, repo);
	git_tree *merged_tree = NULL;
	if (result == 0) result = git_tree_lookup(&merged_tree, repo, &tree_id);
	git_checkout_options checkout = GIT_CHECKOUT_OPTIONS_INIT;
	CheckoutGuard guard = {0};
	checkout.checkout_strategy = GIT_CHECKOUT_SAFE | GIT_CHECKOUT_DRY_RUN;
	protect_checkout(&checkout, &guard, merged_tree);
	if (result == 0) result = protect_untracked_collisions(repo, merged_tree, &guard);
	if (result == 0) result = git_checkout_tree(repo, (git_object *)merged_tree, &checkout);
	if (result < 0) { free(guard.blocked_path); git_tree_free(merged_tree); goto merge_cleanup; }
	git_reference *latest_head = NULL;
	result = git_reference_lookup(&latest_head, repo, git_reference_name(head));
	if (result == 0 && !git_oid_equal(git_reference_target(latest_head), git_commit_id(ours))) {
		lua_pushnil(L); lua_pushliteral(L, "Merge preview is stale: HEAD changed"); result = 1;
	}
	git_reference_free(latest_head);
	if (result != 0) { free(guard.blocked_path); git_tree_free(merged_tree); goto merge_cleanup; }
	git_signature *author = NULL;
	result = check_signature(L, 6, repo, &author);
	const git_commit *parents[] = { ours, theirs };
	git_oid commit_id;
	if (result == 0) result = git_commit_create(&commit_id, repo, NULL, author, author, NULL, message, merged_tree, 2, parents);
	git_signature_free(author);
	checkout.checkout_strategy = GIT_CHECKOUT_SAFE;
	git_transaction *transaction = NULL;
	if (result == 0) result = git_transaction_new(&transaction, repo);
	if (result == 0) result = git_transaction_lock_ref(transaction, git_reference_name(head));
	if (result == 0) {
		git_reference *locked_head = NULL;
		result = git_reference_lookup(&locked_head, repo, git_reference_name(head));
		if (result == 0 && !git_oid_equal(git_reference_target(locked_head), git_commit_id(ours))) {
			lua_pushnil(L); lua_pushliteral(L, "Merge preview is stale: HEAD changed"); result = 1;
		}
		git_reference_free(locked_head);
	}
	if (result == 0) result = git_transaction_set_target(transaction, git_reference_name(head), &commit_id, NULL, "Merge reviewed changes");
	int worktree_updated = 0;
	if (result == 0) {
		result = git_checkout_tree(repo, (git_object *)merged_tree, &checkout);
		worktree_updated = result == 0;
	}
	if (result == 0) result = git_transaction_commit(transaction);
	if (result < 0 && worktree_updated) {
		const git_error *error = git_error_last();
		char *failure = strdup(error && error->message ? error->message : "branch update failed");
		checkout.checkout_strategy = GIT_CHECKOUT_SAFE;
		int rollback = git_checkout_tree(repo, (git_object *)ours_tree, &checkout);
		lua_pushnil(L);
		if (rollback == 0) lua_pushfstring(L, "Merge commit was not applied; worktree restored: %s", failure);
		else lua_pushfstring(L, "Merge ref update failed and worktree restore failed: %s", failure);
		free(failure);
		result = 1;
	}
	git_transaction_free(transaction); git_tree_free(merged_tree); free(guard.blocked_path);
	if (result == 0) { push_oid(L, &commit_id); goto merge_cleanup_return; }
merge_cleanup:
	if (result < 0) { git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree); git_reference_free(head); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return push_failure(L); }
	/* A nil + explanatory message was already pushed. */
	git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree); git_reference_free(head); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return 2;
merge_cleanup_return:
	git_index_free(index); git_tree_free(base_tree); git_tree_free(ours_tree); git_tree_free(theirs_tree); git_reference_free(head); git_commit_free(ours); git_commit_free(theirs); git_commit_free(base); return 1;
}

/* Network work owns an independent repository handle and a captured HEAD.
 * Lua is touched only on the main queue. The transfer userdata clears the
 * state pointer during lua_close, even if a worker is still finishing. */
#define TRANSFER "Git.Transfer"
typedef struct {
	_Atomic int references;
	_Atomic int cancelled;
	lua_State *L;
	int callback;
	char *path, *url, *refspec, *username, *token, *error;
	char *tracking_ref, *temporary_ref;
	int fetch;
	unsigned int attempts;
} GitTransfer;
typedef struct { GitTransfer *transfer; } TransferRef;

static void transfer_release(GitTransfer *job) {
	if (atomic_fetch_sub(&job->references, 1) != 1) return;
	if (job->token) { memset_s(job->token, strlen(job->token), 0, strlen(job->token)); free(job->token); }
	free(job->path); free(job->url); free(job->refspec); free(job->username); free(job->error);
	free(job->tracking_ref); free(job->temporary_ref); free(job);
}
static int transfer_cancel(lua_State *L) {
	TransferRef *ref = luaL_checkudata(L, 1, TRANSFER);
	if (ref->transfer) atomic_store(&ref->transfer->cancelled, 1);
	return 0;
}
static int transfer_gc(lua_State *L) {
	TransferRef *ref = lua_touserdata(L, 1);
	if (!ref || !ref->transfer) return 0;
	GitTransfer *job = ref->transfer;
	atomic_store(&job->cancelled, 1);
	if (job->L && job->callback != LUA_NOREF) luaL_unref(L, LUA_REGISTRYINDEX, job->callback);
	job->L = NULL;
	ref->transfer = NULL;
	transfer_release(job);
	return 0;
}
static int remote_credentials(git_credential **out, const char *url, const char *username, unsigned int allowed, void *payload) {
	GitTransfer *job = payload;
	/* Never forward a credential after a redirect or retry bad credentials. */
	if (atomic_load(&job->cancelled) || strcmp(url, job->url) || !job->token) return GIT_EAUTH;
	if (allowed & GIT_CREDENTIAL_USERNAME) return git_credential_username_new(out, job->username);
	if (allowed & GIT_CREDENTIAL_USERPASS_PLAINTEXT) {
		if (job->attempts++) return GIT_EAUTH;
		return git_credential_userpass_plaintext_new(out, job->username, job->token);
	}
	return GIT_PASSTHROUGH;
}
static int remote_progress(unsigned int current, unsigned int total, size_t bytes, void *payload) {
	return atomic_load(&((GitTransfer *)payload)->cancelled) ? GIT_EUSER : 0;
}
static int remote_pack_progress(int stage, uint32_t current, uint32_t total, void *payload) {
	return atomic_load(&((GitTransfer *)payload)->cancelled) ? GIT_EUSER : 0;
}
static int remote_fetch_progress(const git_indexer_progress *stats, void *payload) {
	return atomic_load(&((GitTransfer *)payload)->cancelled) ? GIT_EUSER : 0;
}
static int remote_update(const char *refname, const char *status, void *payload) {
	GitTransfer *job = payload;
	if (status && !job->error) job->error = strdup(status);
	return 0;
}
static void remote_complete(void *payload) {
	GitTransfer *job = payload;
	if (job->fetch && job->temporary_ref) {
		git_repository *repo = NULL;
		git_reference *temporary = NULL, *updated = NULL;
		int result = git_repository_open(&repo, job->path);
		if (result == 0 && !atomic_load(&job->cancelled) && !job->error) {
			result = git_reference_lookup(&temporary, repo, job->temporary_ref);
			if (result == 0) result = git_reference_create(&updated, repo, job->tracking_ref,
				git_reference_target(temporary), 1, "Fetch remote branch");
		}
		if (result < 0 && !atomic_load(&job->cancelled) && !job->error) {
			const git_error *error = git_error_last();
			job->error = strdup(error && error->message ? error->message : "Could not update remote-tracking ref");
		}
		git_reference_free(updated);
		git_reference_free(temporary);
		if (repo && job->temporary_ref) {
			git_reference *stale = NULL;
			if (git_reference_lookup(&stale, repo, job->temporary_ref) == 0) {
				git_reference_delete(stale);
				git_reference_free(stale);
			}
		}
		git_repository_free(repo);
	}
	lua_State *L = job->L;
	if (L && job->callback != LUA_NOREF) {
		lua_rawgeti(L, LUA_REGISTRYINDEX, job->callback);
		luaL_unref(L, LUA_REGISTRYINDEX, job->callback);
		job->callback = LUA_NOREF;
		if (atomic_load(&job->cancelled) || job->error) {
			lua_pushnil(L);
			lua_pushstring(L, atomic_load(&job->cancelled) ? (job->fetch ? "Fetch cancelled" : "Push cancelled") : job->error);
		} else { lua_pushboolean(L, 1); lua_pushnil(L); }
		if (lua_pcall(L, 2, 0, 0) != LUA_OK) lua_pop(L, 1);
	}
	job->L = NULL;
	transfer_release(job);
}
static void remote_worker(void *payload) {
	GitTransfer *job = payload;
	git_repository *repo = NULL;
	git_remote *remote = NULL;
	int result = git_repository_open(&repo, job->path);
	if (result == 0) result = git_remote_create_anonymous(&remote, repo, job->url);
	if (result == 0 && !atomic_load(&job->cancelled) && job->fetch) {
		git_fetch_options options = GIT_FETCH_OPTIONS_INIT;
		options.follow_redirects = GIT_REMOTE_REDIRECT_NONE;
		options.download_tags = GIT_REMOTE_DOWNLOAD_TAGS_NONE;
		options.callbacks.credentials = remote_credentials;
		options.callbacks.transfer_progress = remote_fetch_progress;
		options.callbacks.pack_progress = remote_pack_progress;
		options.callbacks.payload = job;
		git_strarray refs = { &job->refspec, 1 };
		result = git_remote_fetch(remote, &refs, &options, NULL);
	} else if (result == 0 && !atomic_load(&job->cancelled)) {
		git_push_options options = GIT_PUSH_OPTIONS_INIT;
		options.follow_redirects = GIT_REMOTE_REDIRECT_NONE;
		options.callbacks.credentials = remote_credentials;
		options.callbacks.push_transfer_progress = remote_progress;
		options.callbacks.pack_progress = remote_pack_progress;
		options.callbacks.push_update_reference = remote_update;
		options.callbacks.payload = job;
		git_strarray refs = { &job->refspec, 1 };
		result = git_remote_push(remote, &refs, &options);
	}
	if (result < 0 && !job->error) {
		const git_error *error = git_error_last();
		job->error = strdup(error && error->message ? error->message : job->fetch ? "Fetch failed" : "Push failed");
	}
	git_remote_free(remote);
	git_repository_free(repo);
	dispatch_async_f(dispatch_get_main_queue(), job, remote_complete);
}
static int safe_remote_url(const char *url) {
	const char *scheme = strstr(url, "://");
	if (!scheme) return 0;
	const char *authority = scheme + 3;
	const char *end = strchr(authority, '/');
	if (!end || memchr(authority, '@', (size_t)(end - authority)) || strchr(url, '?') || strchr(url, '#')) return 0;
	return !strncmp(url, "https://", 8) || !strncmp(url, "file://", 7);
}
static int repo_remotes(lua_State *L) {
	git_repository *repo = check_repo(L);
	git_strarray names = {0};
	if (git_remote_list(&names, repo) < 0) return push_failure(L);
	lua_newtable(L);
	for (size_t i = 0; i < names.count; i++) {
		git_remote *remote = NULL;
		if (git_remote_lookup(&remote, repo, names.strings[i]) < 0) continue;
		lua_newtable(L);
		lua_pushstring(L, names.strings[i]); lua_setfield(L, -2, "name");
		lua_pushstring(L, git_remote_url(remote)); lua_setfield(L, -2, "url");
		git_strarray specs = {0};
		if (git_remote_get_push_refspecs(&specs, remote) == 0 && specs.count == 1 && !strncmp(specs.strings[0], "HEAD:refs/heads/", 16)) {
			lua_pushstring(L, specs.strings[0] + 16); lua_setfield(L, -2, "branch");
		}
		git_strarray_dispose(&specs);
		lua_rawseti(L, -2, (lua_Integer)i + 1);
		git_remote_free(remote);
	}
	git_strarray_dispose(&names);
	return 1;
}
static int repo_set_remote(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2), *url = luaL_checkstring(L, 3);
	luaL_argcheck(L, safe_remote_url(url), 3, "use an HTTPS or file URL without credentials, query or fragment");
	const char *branch = luaL_optstring(L, 4, NULL);
	char destination[256];
	if (branch) {
		luaL_argcheck(L, strlen(branch) < 200, 4, "branch is too long");
		snprintf(destination, sizeof(destination), "refs/heads/%s", branch);
		int valid = 0;
		git_reference_name_is_valid(&valid, destination);
		luaL_argcheck(L, valid, 4, "invalid branch name");
	}
	git_remote *remote = NULL;
	int result = git_remote_lookup(&remote, repo, name);
	if (result == GIT_ENOTFOUND) result = git_remote_create(&remote, repo, name, url);
	else if (result == 0) result = git_remote_set_url(repo, name, url);
	git_remote_free(remote);
	if (result == 0 && branch) {
		git_config *config = NULL;
		result = git_repository_config(&config, repo);
		if (result == 0) {
			char key[256], spec[256];
			snprintf(key, sizeof(key), "remote.%s.push", name);
			snprintf(spec, sizeof(spec), "HEAD:%s", destination);
			result = git_config_set_string(config, key, spec);
		}
		git_config_free(config);
	}
	if (result < 0) return push_failure(L);
	lua_pushboolean(L, 1);
	return 1;
}
static int repo_push(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2);
	luaL_checktype(L, 3, LUA_TTABLE);
	const char *destination_branch = NULL;
	int callback_index = 4;
	if (lua_type(L, 4) == LUA_TSTRING) {
		destination_branch = lua_tostring(L, 4);
		callback_index = 5;
	}
	luaL_checktype(L, callback_index, LUA_TFUNCTION);
	const char *username = opt_string_field(L, 3, "username", "x-access-token");
	const char *token = opt_string_field(L, 3, "token", NULL);
	git_remote *remote = NULL;
	if (git_remote_lookup(&remote, repo, name) < 0) return push_failure(L);
	const char *url = git_remote_url(remote);
	if (!url || !safe_remote_url(url) || (token && strncmp(url, "https://", 8))) {
		git_remote_free(remote); lua_pushnil(L); lua_pushliteral(L, "Use an HTTPS remote without embedded credentials"); return 2;
	}
	git_reference *head = NULL;
	if (git_repository_head(&head, repo) < 0) { git_remote_free(remote); return push_failure(L); }
	if (!git_reference_is_branch(head)) { git_reference_free(head); git_remote_free(remote); lua_pushnil(L); lua_pushliteral(L, "Check out a branch before pushing"); return 2; }
	char oid[GIT_OID_MAX_HEXSIZE + 1];
	git_oid_tostr(oid, sizeof(oid), git_reference_target(head));
	const char *branch = git_reference_name(head);
	char explicit_destination[512];
	git_strarray specs = {0};
	if (destination_branch) {
		luaL_argcheck(L, strlen(destination_branch) < 400, 4, "branch is too long");
		snprintf(explicit_destination, sizeof(explicit_destination), "refs/heads/%s", destination_branch);
		int valid = 0; git_reference_name_is_valid(&valid, explicit_destination);
		luaL_argcheck(L, valid, 4, "invalid push branch");
		branch = explicit_destination;
	} else if (git_remote_get_push_refspecs(&specs, remote) == 0 && specs.count == 1 && !strncmp(specs.strings[0], "HEAD:refs/heads/", 16))
		branch = specs.strings[0] + 5;
	GitTransfer *job = calloc(1, sizeof(*job));
	job->references = 2;
	job->path = strdup(git_repository_path(repo)); job->url = strdup(url);
	job->username = strdup(username); job->token = token ? strdup(token) : NULL;
	job->refspec = malloc(strlen(oid) + strlen(branch) + 2);
	sprintf(job->refspec, "%s:%s", oid, branch);
	git_strarray_dispose(&specs);
	git_reference_free(head); git_remote_free(remote);
	lua_rawgeti(L, LUA_REGISTRYINDEX, LUA_RIDX_MAINTHREAD);
	job->L = lua_tothread(L, -1); lua_pop(L, 1);
	lua_pushvalue(L, callback_index); job->callback = luaL_ref(L, LUA_REGISTRYINDEX);
	TransferRef *ref = lua_newuserdatauv(L, sizeof(*ref), 0); ref->transfer = job;
	luaL_setmetatable(L, TRANSFER);
	dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), job, remote_worker);
	return 1;
}

/* `repo:fetch(remote, branch, credentials, callback)` downloads one named
 * branch to refs/remotes/<remote>/<branch>. It never checks out fetched data. */
static int repo_fetch(lua_State *L) {
	git_repository *repo = check_repo(L);
	const char *name = luaL_checkstring(L, 2), *branch = luaL_checkstring(L, 3);
	luaL_checktype(L, 4, LUA_TTABLE);
	luaL_checktype(L, 5, LUA_TFUNCTION);
	char destination[512], source[512];
	luaL_argcheck(L, strlen(branch) < 200 && strlen(name) < 200, 3, "branch or remote name is too long");
	snprintf(destination, sizeof(destination), "refs/remotes/%s/%s", name, branch);
	snprintf(source, sizeof(source), "refs/heads/%s", branch);
	int valid = 0;
	git_reference_name_is_valid(&valid, destination);
	luaL_argcheck(L, valid, 3, "invalid remote tracking branch");
	const char *username = opt_string_field(L, 4, "username", "x-access-token");
	const char *token = opt_string_field(L, 4, "token", NULL);
	git_remote *remote = NULL;
	if (git_remote_lookup(&remote, repo, name) < 0) return push_failure(L);
	const char *url = git_remote_url(remote);
	if (!url || !safe_remote_url(url) || (token && strncmp(url, "https://", 8))) {
		git_remote_free(remote); lua_pushnil(L); lua_pushliteral(L, "Use an HTTPS remote without embedded credentials"); return 2;
	}
	GitTransfer *job = calloc(1, sizeof(*job));
	job->references = 2;
	job->fetch = 1;
	job->path = strdup(git_repository_path(repo)); job->url = strdup(url);
	job->username = strdup(username); job->token = token ? strdup(token) : NULL;
	static _Atomic unsigned long long fetch_sequence = 1;
	char temporary_ref[128];
	snprintf(temporary_ref, sizeof(temporary_ref), "refs/studio-fetch/%llu",
		atomic_fetch_add(&fetch_sequence, 1));
	job->tracking_ref = strdup(destination);
	job->temporary_ref = strdup(temporary_ref);
	job->refspec = malloc(strlen(source) + strlen(temporary_ref) + 2);
	sprintf(job->refspec, "+%s:%s", source, temporary_ref);
	git_remote_free(remote);
	lua_rawgeti(L, LUA_REGISTRYINDEX, LUA_RIDX_MAINTHREAD);
	job->L = lua_tothread(L, -1); lua_pop(L, 1);
	lua_pushvalue(L, 5); job->callback = luaL_ref(L, LUA_REGISTRYINDEX);
	TransferRef *ref = lua_newuserdatauv(L, sizeof(*ref), 0); ref->transfer = job;
	luaL_setmetatable(L, TRANSFER);
	dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), job, remote_worker);
	return 1;
}

static const luaL_Reg repo_methods[] = {
	{"remotes", repo_remotes},
	{"setRemote", repo_set_remote},
	{"push", repo_push},
	{"fetch", repo_fetch},
	{"close", repo_close},
	{"workdir", repo_workdir},
	{"head", repo_head},
	{"status", repo_status},
	{"files", repo_files},
	{"add", repo_add},
	{"unstage", repo_unstage},
	{"commit", repo_commit},
	{"log", repo_log},
	{"branches", repo_branches},
	{"createBranch", repo_create_branch},
	{"checkout", repo_checkout},
	{"createAndCheckoutBranch", repo_create_and_checkout_branch},
	{"checkoutCommit", repo_checkout_commit},
	{"treeFiles", repo_tree_files},
	{"compare", repo_compare},
	{"fastForward", repo_fast_forward},
	{"diffBetween", repo_diff_between},
	{"diff", repo_diff},
	{"show", repo_show},
	{"mergePreview", repo_merge_preview},
	{"commitMerge", repo_commit_merge},
	{NULL, NULL}
};

static const luaL_Reg module_functions[] = {
	{"version", git_lua_version},
	{"init", git_lua_init},
	{"open", git_lua_open},
	{NULL, NULL}
};

int luaopen_Git(lua_State *L) {
	/* Initialization is reference counted and never undone: repositories may
	 * outlive any one Lua state (the iOS host reboots its state on reload). */
	static int initialized;
	if (!initialized) {
		git_libgit2_init();
		initialized = 1;
	}
	if (luaL_newmetatable(L, REPOSITORY)) {
		luaL_newlib(L, repo_methods);
		lua_setfield(L, -2, "__index");
		lua_pushcfunction(L, repo_close);
		lua_setfield(L, -2, "__gc");
		lua_pushcfunction(L, repo_close);
		lua_setfield(L, -2, "__close");
		lua_pushcfunction(L, repo_tostring);
		lua_setfield(L, -2, "__tostring");
	}
	lua_pop(L, 1);
	if (luaL_newmetatable(L, TRANSFER)) {
		lua_newtable(L);
		lua_pushcfunction(L, transfer_cancel); lua_setfield(L, -2, "cancel");
		lua_setfield(L, -2, "__index");
		lua_pushcfunction(L, transfer_gc); lua_setfield(L, -2, "__gc");
	}
	lua_pop(L, 1);
	luaL_newlib(L, module_functions);
	return 1;
}
