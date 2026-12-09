local Paths = require("apps.diskmap.helpers.Paths")
local Format = require("apps.diskmap.helpers.Format")
local Verify = {}

-- Checks a marked item again just before it moves to the Trash, as
-- Headroom's Cleaner does (#52): a mark can be hours old. An item is
-- skipped, with a reason, when
-- - the app that writes it is running (a cache Xcode or Chrome still uses),
-- - the file that proved what it is has gone (package.json deleted),
-- - a different item now sits at its path (its inode changed),
-- - the app a leftover belonged to is installed again, or
-- - it lies in a protected system location, whatever marked it.
-- `probes` are injected by the service: `running` (a set of bundle
-- identifiers), `appPath(bundleId)`, `exists(path)` and `identity(path)`.

-- Hard guard, independent of the catalog: nothing below these moves.
Verify.protected = {"/System/", "/bin/", "/sbin/", "/usr/bin/", "/usr/lib/", "/usr/libexec/", "/usr/sbin/",
	"/usr/share/", "/private/etc/", "/private/var/db/", "/Library/Apple/", "/Library/Frameworks/"}

-- The bundle identifier a Library location belongs to, from its folder
-- name: ~/Library/Caches/com.google.Chrome, Containers/<id>, and so on.
function Verify.bundleId(path)
	for _, folder in ipairs({"Caches", "Containers", "Group Containers", "Application Support", "HTTPStorages", "WebKit", "Logs"}) do
		local id = path:match("/Library/" .. folder:gsub("%s", "%%s") .. "/([%w%-]+%.[%w%.%-]+)")
		if id then return id end
	end
	return nil
end

-- The running app that blocks `bundleId`: the app itself, or the app a
-- helper belongs to (com.google.Chrome.helper is blocked by Chrome).
function Verify.blockingApp(bundleId, running)
	if not bundleId or not running then return nil end
	for id in pairs(running) do
		if id == bundleId or bundleId:sub(1, #id + 1) == id .. "." then return id end
	end
	return nil
end

-- An app's name for a skip reason: its bundle's name, or its identifier.
local function appName(bundleId, probes)
	local path = probes.appPath and probes.appPath(bundleId)
	return path and path:match("([^/]+)%.app/?$") or bundleId
end

-- Returns true, or false with {code, reason}. `item` is a flagged item
-- {path, bundleId, leftover, identity, marker}.
function Verify.check(item, home, probes)
	if item.reviewOnly then return false, {code = "review", reason = "it was flagged for inspection and must be managed by its owner"} end
	probes = probes or {}
	local path = item.path
	-- Compared as the basket compares: /etc is /private/etc, in any case.
	local key = type(path) == "string" and Paths.normalize(path) .. "/" or ""
	for _, prefix in ipairs(Verify.protected) do
		if key:sub(1, #prefix) == prefix:lower() then return false, {code = "protected", reason = "it is in a protected system location"} end
	end
	local valid, why = Paths.validate(path, home)
	if not valid then return false, {code = "location", reason = why:gsub("%.$", ""):lower()} end
	if probes.exists and not probes.exists(path) then return false, {code = "missing", reason = "it is no longer there"} end
	if item.identity and probes.identity then
		local now = probes.identity(path)
		if not now or now.inode ~= item.identity.inode or now.device ~= item.identity.device then
			return false, {code = "replaced", reason = "a different item is at its place now"}
		end
		if now.symlink then return false, {code = "symlink", reason = "it is a symbolic link now"} end
	end
	local marker = item.marker
	if marker and probes.exists and not probes.exists(marker) then
		return false, {code = "marker", reason = "the project file that identified it is gone"}
	end
	local leftoverId = item.leftover and (item.bundleId or Verify.bundleId(path))
	if leftoverId and probes.appPath and probes.appPath(leftoverId) then
		return false, {code = "reinstalled", reason = "its app is installed again"}
	end
	local owner = item.bundleId or Verify.bundleId(path)
	local blocking = Verify.blockingApp(owner, probes.running)
	if blocking then return false, {code = "running", reason = appName(blocking, probes) .. " was open"} end
	return true
end

-- The result of a cleanup, as the review page reports it: what moved, grouped
-- skip reasons ("2 skipped because Xcode was open"), and free space before,
-- now and after emptying the Trash.
function Verify.summary(result)
	local lines, actions = {}, {}
	if (result.moved or 0) > 0 then
		table.insert(actions, Format.size(result.movedBytes or 0) .. " moved to the Trash · " .. Format.plural(result.moved, "item"))
	end
	if (result.erased or 0) > 0 then table.insert(actions, "Erased " .. Format.plural(result.erased, "simulator")) end
	if (result.devicesDeleted or 0) > 0 then table.insert(actions, "Deleted " .. Format.plural(result.devicesDeleted, "simulator device")) end
	if (result.runtimesDeleted or 0) > 0 then table.insert(actions, "Deleted " .. Format.plural(result.runtimesDeleted, "runtime")) end
	if (result.worktrees or 0) > 0 then table.insert(actions, "Removed " .. Format.plural(result.worktrees, "worktree")) end
	if (result.packageCleanups or 0) > 0 then table.insert(actions, "Ran " .. Format.plural(result.packageCleanups, "package manager cleanup")) end
	if (result.pruned or 0) > 0 then table.insert(actions, "Pruned " .. Format.plural(result.pruned, "worktree registration")) end
	table.insert(lines, #actions > 0 and table.concat(actions, " · ") or "Nothing was cleaned up")
	local order, counts = {}, {}
	for _, reason in ipairs(result.skipped or {}) do
		if not counts[reason] then counts[reason] = 0; table.insert(order, reason) end
		counts[reason] = counts[reason] + 1
	end
	for _, reason in ipairs(order) do
		table.insert(lines, counts[reason] .. " skipped because " .. reason)
	end
	if result.freeBefore and result.freeNow then
		local space = "Free before: " .. Format.size(result.freeBefore) .. " · Free now: " .. Format.size(result.freeNow)
		if (result.movedBytes or 0) > 0 then
			space = space .. " · After emptying the Trash, up to " .. Format.size(result.freeNow + result.movedBytes)
		end
		table.insert(lines, space)
	end
	return table.concat(lines, "\n")
end

return Verify
