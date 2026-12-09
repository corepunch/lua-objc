local Model = require("data.model")
local Flow = require("data.flow")
local Batch = require("apps.diskmap.helpers.Batch")
local Verify = require("apps.diskmap.helpers.Verify")
local Format = require("apps.diskmap.helpers.Format")
local Simulators = require("apps.diskmap.helpers.Simulators")
local Worktrees = require("apps.diskmap.helpers.Worktrees")
local Paths = require("apps.diskmap.helpers.Paths")
local Projects = require("apps.diskmap.helpers.Projects")
local Plan = require("apps.diskmap.services.CleanupPlan")
local Verdict = require("apps.diskmap.helpers.Verdict")
local Keeps = require("apps.diskmap.models.Keeps")
local Remove = Flow:extend()

-- Removing: one confirmation that names every item and what happens to
-- it, then each item is checked again just before it goes
-- (helpers/Verify.lua): a folder to the Trash, a simulator through simctl,
-- a worktree through git. Every action is logged (Action History), the
-- model is updated without measuring again, and the result is said on the
-- page. A flow (lua/data/flow.lua) over a page: `self:flow("Remove"):rows({row})`.

Remove.verbs = {trash = "Move to Trash", erase = "Erase", delete = "Delete Device", runtimeDelete = "Delete Runtime",
	worktreeRemove = "Remove Worktree", worktreePrune = "Prune", brewCleanup = "Clean with Homebrew", uvCleanup = "Clean with uv"}

-- Whether Diskmap can act on a row, and why not.
function Remove.allowed(row)
	if not row or not row.path then return false, "Nothing selected." end
	local registeredDevice = row.registered and row.running == false and (row.action == "delete" or row.action == "erase")
	if row.state ~= "measured" and row.action ~= "worktreePrune" and not registeredDevice then return false, "It was not measured." end
	if Keeps:contains(row.id) then return false, "It is marked Keep." end
	if not Verdict.removable(row.verdict) then return false, Verdict.styles[row.verdict].label .. ": " .. (row.reason or "") end
	if (row.action or "none") == "none" then return false, row.admin and "Finder needs an administrator to move it; use Show in Finder." or (row.reason or "Its owner removes it.") end
	if row.action == "brewCleanup" or row.action == "uvCleanup" then
		if not Plan.command(row) then return false, "The package manager could not be verified." end
	end
	if row.action == "trash" or row.smart then
		local ok, why = Paths.validate(row.path, Model.db.home)
		if not ok then return false, why end
	end
	return true
end

-- The confirmation for `rows`: each with its verb and size, then what the
-- verbs mean.
function Remove.confirmation(rows)
	local lines, counts, bytes = {}, {}, 0
	for index, row in ipairs(rows) do
		local action = row.action or "trash"
		counts[action] = (counts[action] or 0) + 1
		bytes = bytes + (row.bytes or 0)
		if index <= 12 then table.insert(lines, "· " .. row.name .. " (" .. Format.size(row.bytes) .. ") · " .. Remove.verbs[action]) end
	end
	if #rows > 12 then table.insert(lines, "· and " .. (#rows - 12) .. " more") end
	local notes = {}
	if counts.trash then table.insert(notes, "Folders move to the Trash; you can put them back in Finder until you empty it.") end
	if counts.erase or counts.delete or counts.runtimeDelete then table.insert(notes, "Simulator changes go through simctl and cannot be undone.") end
	if counts.brewCleanup then table.insert(notes, "Homebrew permanently removes its eligible downloads and old versions.") end
	if counts.uvCleanup then table.insert(notes, "uv permanently clears its cache using its cache lock.") end
	if counts.worktreeRemove or counts.worktreePrune then table.insert(notes, "Worktrees are removed with git worktree remove; the repository and its history stay.") end
	local title = #rows == 1 and Remove.verbs[rows[1].action or "trash"] or ("Remove " .. Format.plural(#rows, "Item"))
	return title, table.concat(lines, "\n") .. "\n\n" .. Format.size(bytes) .. " in all. Each item is checked again just before it goes. " .. table.concat(notes, " ")
end

-- Checks and performs one row; `done(ok, message, skipped, kept)`.
function Remove:perform(row, done)
	local service = self.app.service
	local action = row.action or "trash"
	if action == "trash" then
		local function move()
			local allowed, why = Verify.check(row, Model.db.home, service.cleanupProbes())
			if not allowed then done(false, why.reason, true); return end
			local ok, moved, detail = pcall(service.trash, row.path)
			done(ok and moved == true, ok and detail or tostring(moved))
		end
		local function whenIdle()
			if not row.processNames then move(); return end
			service.command({"/bin/ps", "-axo", "comm="}, function(ok, output)
				if not ok then done(false, "running processes could not be checked", true); return end
				for line in (output or ""):gmatch("[^\n]+") do
					local command = line:match("^%s*(.-)%s*$")
					local name = (command:match("([^/]+)$") or command):lower()
					for _, process in ipairs(row.processNames) do
						if name == process:lower() then done(false, row.owner .. " was running", true); return end
					end
				end
				move()
			end)
		end
		if row.projectRepository then
			service.command(Projects.trackedArguments(row.projectRepository, row.path), function(ok, output)
				if not ok then done(false, "Git could not check this folder", true); return end
				if output and output ~= "" then done(false, "it contains files tracked by Git", true); return end
				whenIdle()
			end)
		else whenIdle() end
		return
	end
	if action == "brewCleanup" or action == "uvCleanup" then
		local allowed, why = Verify.check(row, Model.db.home, service.cleanupProbes())
		if not allowed then done(false, why.reason, true); return end
		local argv = Plan.command(row)
		if not argv then done(false, "the package manager could not be verified", true); return end
		service.command(argv, done)
		return
	end
	if action == "erase" or action == "delete" then
		service.simulatorDevices(function(listed)
			local fresh = listed and Simulators.refresh(row, listed)
			if listed and not fresh and action == "delete" and not row.registered then fresh = row end
			if not fresh then done(false, "simctl no longer lists it", true); return end
			local argv, refusal = Simulators.command(action, fresh)
			if not argv then done(false, refusal.message, true); return end
			service.command(argv, function(ok, output)
				if not ok or action ~= "erase" then done(ok, output); return end
				service.measure({row.path}, {}, function(records)
					done(true, output, false, records[1] or {state = "failed"})
				end)
			end)
		end)
		return
	end
	if action == "runtimeDelete" then
		service.simulatorDevices(function(listed)
			if not listed then done(false, "device state could not be checked", true); return end
			service.simulatorRuntimes(function(runtimes)
				for _, runtime in ipairs(Simulators.runtimeRows(runtimes, listed.devices)) do
					if runtime.runtimeId == row.runtimeId then
						if runtime.devices > (row.devices or 0) then done(false, "another device now uses this runtime", true); return end
						for _, device in ipairs(listed.devices[runtime.runtimeIdentifier] or {}) do
							if device.state ~= "Shutdown" then done(false, "a device using this runtime is running", true); return end
						end
						local argv, refusal = Simulators.command(action, runtime)
						if argv then service.command(argv, done) else done(false, refusal.message, true) end
						return
					end
				end
				done(false, "the runtime could not be checked", true)
			end)
		end)
		return
	end
	if action == "worktreeRemove" or action == "worktreePrune" then
		service.worktreeState(row, function(entry, facts)
			if action == "worktreePrune" then
				if not entry then done(false, "Git no longer lists it", true); return end
				service.command(Worktrees.pruneCommand({prune = true, repository = row.repository}), done)
				return
			end
			local fresh = {state = "candidate", repository = row.repository, path = row.path}
			local ok, refusal = Worktrees.revalidate(fresh, entry, facts, {now = os.time()})
			if not ok then done(false, refusal.message, true); return end
			service.command(Worktrees.removeCommand(fresh), done)
		end)
		return
	end
	done(false, "its owner must remove it", true)
end

-- Removes `rows` after one confirmation. Returns whether anything ran; the
-- result is left in `Model.db.notice` for the page to show.
function Remove:rows(rows, completion)
	local list, refused = {}, {}
	for _, row in ipairs(rows) do
		local ok, why = Remove.allowed(row)
		if ok then table.insert(list, row) else table.insert(refused, (row.name or row.path or "?") .. ": " .. tostring(why)) end
	end
	if #list == 0 then
		if #refused > 0 then self.app.service.showError("Nothing to remove", table.concat(refused, "\n")) end
		return false
	end
	local _, message = Remove.confirmation(list)
	if not self.app.service.confirmAction("Clean Up", message) then return false end
	local service, home = self.app.service, Model.db.home
	local before = service.diskSpace(home)
	local result = {moved = 0, movedBytes = 0, erased = 0, devicesDeleted = 0, runtimesDeleted = 0, worktrees = 0, pruned = 0,
		packageCleanups = 0, completed = {}, skipped = refused}
	local function execute(fresh)
		local eligible = {}
		for _, row in ipairs(list) do
			local match = fresh[row.path]
			if not row.smart or (match and match.kind == row.smartKind and match.tool == row.tool and match.option == row.option) then
				table.insert(eligible, row)
			else
				table.insert(result.skipped, "it no longer matched the current Smart Cleanup plan")
			end
		end
		Batch.run(eligible, {
			label = function(row) return row.name end, bytes = function(row) return row.bytes or 0 end,
			validate = function() return true end,
			execute = function(row, nextItem)
				self:perform(row, function(ok, detail, skipped, measurement)
					local verb = Remove.verbs[row.action or "trash"]
					self.app.log(verb, ok, row.bytes, row.path, detail)
					if ok then
						table.insert(result.completed, row.id)
						local action = row.action or "trash"
						if action == "trash" then
							result.moved, result.movedBytes = result.moved + 1, result.movedBytes + (row.bytes or 0)
						elseif action == "erase" then result.erased = result.erased + 1
						elseif action == "worktreeRemove" then result.worktrees = result.worktrees + 1
						elseif action == "worktreePrune" then result.pruned = result.pruned + 1
						elseif action == "runtimeDelete" then result.runtimesDeleted = result.runtimesDeleted + 1
						elseif action == "brewCleanup" or action == "uvCleanup" then result.packageCleanups = result.packageCleanups + 1
						else result.devicesDeleted = result.devicesDeleted + 1 end
						if measurement then self.app.resized(row.path, measurement) else self.app.removed(row.path, row.bytes) end
					elseif skipped then
						table.insert(result.skipped, detail)
					else
						table.insert(result.skipped, "it could not be removed (" .. tostring(detail or "unknown error"):gsub("\n.*", "") .. ")")
					end
					nextItem(true)
				end)
			end,
		}, function()
			if self.app.closed then return end
			local after = service.diskSpace(home)
			result.freeBefore = before and before.freeKb and before.freeKb * 1024 or nil
			result.freeNow = after and after.freeKb and after.freeKb * 1024 or nil
			Model.db.notice = Verify.summary(result)
			if completion then completion(result) else self.app.refresh() end
		end)
	end
	for _, row in ipairs(list) do
		if row.smart then
			Plan.read(service, home, false, function(records)
				if self.app.closed then return end
				local fresh = {}
				for _, record in ipairs(records or {}) do fresh[record.path] = record end
				execute(fresh)
			end)
			return true
		end
	end
	execute({})
	return true
end

return Remove
