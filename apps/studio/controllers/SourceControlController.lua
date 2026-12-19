local SourceControl = {}
SourceControl.__index = SourceControl
local DataModel = require("data.model")
local STATUS = { A = "Added", D = "Removed", M = "Modified", R = "Renamed", added = "Added", deleted = "Removed", modified = "Modified", renamed = "Renamed" }

local function statusText(review)
	if not review then return "" end
	if review.error then return tostring(review.error) end
	if review.relation == "remote" then return "GitHub has " .. tostring(review.behind or 0) .. " incoming commit(s). Review the files before applying." end
	if review.relation == "local" then return "This device has " .. tostring(review.ahead or 0) .. " commit(s) to publish." end
	if review.relation == "diverged" then return "Both sides have commits. Keep both histories by creating a branch from GitHub." end
	if review.relation == "equal" then return "This project and GitHub are up to date." end
	if review.relation == "unrelated" then return "These histories are unrelated. Keep GitHub in a separate branch to inspect it." end
	return review.valid == false and "GitHub changes cannot be applied automatically." or "Review the incoming source before applying it."
end

function SourceControl.new(root)
	return setmetatable({ root = root, message = "", branchDraft = "", selectedCommit = nil, detail = nil }, SourceControl)
end

function SourceControl:report(message)
	self.root.status, self.root.commitStatus = message, message
	self.root:render()
end

function SourceControl:bind(versions, session)
	self.versions, self.session = versions, session
	self.selectedCommit, self.detail, self.remoteReview = nil, nil, nil
	self.mergeReview, self.mergeResolutions, self.mergeDraft, self.mergeSelectedPath = nil, {}, "", nil
	self:refreshBranches()
end

function SourceControl:refreshBranches()
	self.branches, self.branchName = {}, nil
	if not self.versions then return end
	local ok, branches = pcall(self.versions.branches, self.versions)
	if not ok then return end
	if type(branches) ~= "table" then return end
	for _, item in ipairs(branches) do
		if type(item) == "string" then
			table.insert(self.branches, { name = item, current = false })
		elseif type(item) == "table" then
			local name = item.name or item.branch
			table.insert(self.branches, { name = name, current = item.current == true or item.head == true })
		end
	end
	for _, branch in ipairs(self.branches) do if branch.current then self.branchName = branch.name; break end end
end

function SourceControl:presentation(history)
	self:refreshBranches()
	local selected = self.detail
	local review = self.remoteReview
	local merge = self.mergeReview
	local conflicts = merge and merge.conflicts or {}
	local mergeFiles = {}
	local conflictByPath = {}
	local seenPaths = {}
	for _, conflict in ipairs(conflicts) do conflictByPath[conflict.path] = conflict end
	for _, file in ipairs(merge and merge.files or {}) do
		file.id = file.path
		file.conflict = conflictByPath[file.path] ~= nil
		seenPaths[file.path] = true
		local conflict = conflictByPath[file.path]
		if conflict then
			file.base, file.ours, file.theirs = conflict.base, conflict.ours, conflict.theirs
			file.baseDeleted, file.oursDeleted, file.theirsDeleted = conflict.baseDeleted, conflict.oursDeleted, conflict.theirsDeleted
			file.baseBinary, file.oursBinary, file.theirsBinary = conflict.baseBinary, conflict.oursBinary, conflict.theirsBinary
			file.binary = conflict.binary or conflict.baseBinary or conflict.oursBinary or conflict.theirsBinary
		end
		file.detail = file.conflict and "Needs a choice" or (file.status or "Merged automatically")
		table.insert(mergeFiles, file)
	end
	for _, conflict in ipairs(conflicts) do
		if not seenPaths[conflict.path] then
			conflict.id, conflict.conflict, conflict.detail = conflict.path, true, "Needs a choice"
			conflict.binary = conflict.binary or conflict.baseBinary or conflict.oursBinary or conflict.theirsBinary
			table.insert(mergeFiles, conflict)
		end
	end
	local mergeFile
	for _, file in ipairs(mergeFiles) do if file.path == self.mergeSelectedPath then mergeFile = file; break end end
	local unresolved = 0
	for _, conflict in ipairs(conflicts) do if self.mergeResolutions[conflict.path] == nil then unresolved = unresolved + 1 end end
	return {
		message = self.message,
		branchDraft = self.branchDraft,
		branchName = self.branchName or "Branch",
		branches = self.branches,
		history = history or {},
		selected = selected,
		remote = review,
		checkpointFiles = selected and selected.files or {},
		incomingFiles = review and review.files or {},
		remoteStatus = statusText(review),
		busy = self.busy == true or self.root.github and self.root.github.busy == true,
		canApplyRemote = review ~= nil and review.valid ~= false and review.relation == "remote"
			and self:isClean() and self.busy ~= true,
		canPreserveRemote = review ~= nil and review.remoteRef ~= nil
			and (review.relation == "diverged" or review.relation == "unrelated") and self.busy ~= true
			and not (self.root.github and self.root.github.busy),
		canReviewMerge = review ~= nil and review.relation == "diverged" and self.busy ~= true
			and not (self.root.github and self.root.github.busy) and self:isClean(),
		merge = merge,
		mergeFiles = mergeFiles,
		mergeConflicts = conflicts,
		mergeFile = mergeFile,
		mergeDraft = self.mergeDraft or "",
		mergeRemaining = unresolved,
		mergeReady = merge ~= nil and unresolved == 0 and self.busy ~= true,
	}
end

function SourceControl:reviewMerge()
	local remote = self.remoteReview
	if not remote or remote.relation ~= "diverged" then return self:report("Fetch a divergent GitHub branch before reviewing a merge") end
	if not self:isClean() then return self:report("Save or undo your edits before reviewing a merge") end
	if not self.versions or not self.versions.mergeReview then return self:report("Three-way merge review is unavailable") end
	self.busy = true
	self.root.commitStatus = "Preparing three-way merge review…"
	local ok, merge, err = pcall(self.versions.mergeReview, self.versions, remote.branch)
	self.busy = false
	if not ok or not merge then
		self.mergeReview, self.mergeResolutions = nil, {}
		self:report("Could not prepare merge review: " .. tostring(ok and err or merge))
		return nil, ok and err or merge
	end
	self.mergeReview, self.mergeResolutions = merge, {}
	self.mergeSelectedPath = merge.conflicts and merge.conflicts[1] and merge.conflicts[1].path
		or merge.files and merge.files[1] and merge.files[1].path
	local selected
	for _, file in ipairs(merge.files or {}) do if file.path == self.mergeSelectedPath then selected = file; break end end
	for _, file in ipairs(merge.conflicts or {}) do if file.path == self.mergeSelectedPath then selected = file; break end end
	self.mergeDraft = selected and (selected.ours or selected.localContent or "") or ""
	self:report("Review both histories and resolve each conflict. Nothing has been committed or run.")
	return true
end

function SourceControl:selectMergeFile(_, _, row)
	if not row or not row.id then return end
	self.mergeSelectedPath = row.id
	local selected
	for _, file in ipairs(self.mergeReview and self.mergeReview.files or {}) do if file.path == row.id then selected = file; break end end
	local conflict = selected
	for _, item in ipairs(self.mergeReview and self.mergeReview.conflicts or {}) do if item.path == row.id then conflict = item; break end end
	self.mergeDraft = conflict and (conflict.ours or conflict.localContent or "") or ""
	self.root:render()
end

function SourceControl:editMergeText(text)
	self.mergeDraft = text
end

function SourceControl:resolveMerge(choice)
	local path = self.mergeSelectedPath
	if not path then return nil end
	local valid = false
	for _, conflict in ipairs(self.mergeReview and self.mergeReview.conflicts or {}) do if conflict.path == path then valid = true; break end end
	if not valid then return nil, "Select a conflicting file first" end
	if choice == "manual" then
		self.mergeResolutions[path] = {content = self.mergeDraft}
	else
		self.mergeResolutions[path] = choice
	end
	self.root:render()
	return true
end

function SourceControl:commitMerge()
	local review = self.mergeReview
	if not review then return nil, "Review both versions first" end
	local remaining = 0
	for _, conflict in ipairs(review.conflicts or {}) do if self.mergeResolutions[conflict.path] == nil then remaining = remaining + 1 end end
	if remaining > 0 then return self:report("Resolve all " .. tostring(remaining) .. " remaining conflict(s) first") end
	if not self:isClean() then return self:report("Save or undo your edits before committing the merge") end
	return self.root.ns.confirm({title = "Commit merge and run this project?",
		message = "Create a two-parent merge commit from the reviewed local and GitHub versions, then load it into the local preview. The merge does not publish or push anything to GitHub.",
		destructive = "Commit Merge and Run", cancel = "Cancel",
		action = DataModel.bound(self.root.store, function()
			if self.mergeReview ~= review or not self:isClean() then self:report("The merge review changed or the worktree is no longer clean. Review it again."); return nil end
			local committed, err = self.versions:applyMerge(review, self.mergeResolutions)
			if not committed then
				self.root.status = "Merge was not committed: " .. tostring(err)
				self.root.commitStatus = self.root.status
				self.root:render()
				return nil, err
			end
			self.mergeReview, self.mergeResolutions, self.mergeDraft = nil, {}, ""
			local loaded, loadError = self.root:reloadProjectSession()
			if loaded then
				self.root.status = "Merge committed and loaded in the local preview. Nothing was pushed."
			else
				local shortId = type(committed) == "string" and (" " .. committed:sub(1, 7)) or ""
				self.root.status = "Merge committed locally" .. shortId .. ", but the preview could not reload: " .. tostring(loadError) .. ". The merge was not pushed."
			end
			self.root.commitStatus = self.root.status
			self:bind(self.root.versions, self.root.session)
			self.root:render()
			return loaded, loadError
		end)})
end

function SourceControl:isClean()
	if self.root.chat.agent.busy or self.root.chat.agent.pending or self.root.github and self.root.github.busy then return false end
	if self.session and next(self.session.workspace.drafts or {}) then return false end
	if self.versions and self.versions.repo then
		local status = self.versions.repo:status()
		return type(status) == "table" and #status == 0
	end
	return true
end

function SourceControl:selectCommit(id)
	if not self.versions or type(id) ~= "string" then return end
	local detail, err = self.versions:inspect(id)
	if not detail then
		self.detail = { error = tostring(err or "Could not inspect this checkpoint") }
	else
		for _, file in ipairs(detail.files or {}) do
			file.id = file.path
			file.detail = (STATUS[file.status] or file.status or "Changed") .. (file.oldPath and (" · from " .. file.oldPath) or "")
		end
		detail.date = detail.time and os.date("%b %d, %Y", detail.time) or ""
		self.detail = detail
		self.selectedCommit = id
	end
	self.root:render()
end

function SourceControl:checkpoint(message)
	if not self.versions then return nil, "No project repository" end
	if self.root.chat.agent.busy or self.root.chat.agent.pending then return nil, "Finish the assistant change first" end
	local saved, err = self.session:saveDrafts()
	if not saved then return nil, "Save or undo your edits first: " .. tostring(err) end
	local id
	if self.versions.checkpoint then id, err = self.versions:checkpoint(message)
	else id, err = self.versions:record(message) end
	self.message = ""
	self.root.commitDraft = ""
	self.root.commitStatus = id == false and "No changes to checkpoint"
		or id and ("Checkpoint " .. id:sub(1, 7)) or ("Checkpoint failed: " .. tostring(err))
	self.root.status = self.root.commitStatus
	self.root:render()
	return id, err
end

function SourceControl:createBranch(name)
	name = (name or self.branchDraft):match("^%s*(.-)%s*$")
	if not self.versions then return nil, "No project repository" end
	if not name or name == "" then self.root.status = "Enter a branch name"; self.root:render(); return nil end
	if not self:isClean() then self.root.status = "Save or undo your edits before creating a branch"; self.root:render(); return nil end
	local ok, err = self.versions:createBranch(name)
	if ok then self.branchDraft = "" end
	self:report(ok and ("Created branch " .. name) or ("Could not create branch: " .. tostring(err)))
	return ok, err
end

function SourceControl:confirmSwitch(name)
	if not self:isClean() then self.root.status = "Save or undo your edits before switching branches"; self.root:render(); return nil end
	return self.root.ns.confirm({ title = "Switch to “" .. name .. "” and run it?",
		message = "Studio will load and run this branch's saved source in the local preview. Your current checkpoint history stays on its branch.",
		destructive = "Switch and Run", cancel = "Cancel",
		action = DataModel.bound(self.root.store, function() return self:switchBranch(name) end) })
end

function SourceControl:switchBranch(name)
	if not self:isClean() then return nil, "Save or undo your edits before switching branches" end
	local ok, err = self.versions:switchBranch(name)
	if ok then ok, err = self.root:reloadProjectSession() end
	self.root.status = ok and ("Switched to " .. name) or ("Could not switch branch: " .. tostring(err))
	self.root.commitStatus = self.root.status
	self:bind(self.root.versions, self.root.session)
	self.root:render()
	return ok, err
end

function SourceControl:restore(id)
	if not self:isClean() then self.root.status = "Save or undo your edits before restoring a checkpoint"; self.root:render(); return nil end
	local entry
	for _, row in ipairs(self.root.versions:log(50) or {}) do if row.id == id then entry = row; break end end
	local summary = entry and entry.summary or "this checkpoint"
	return self.root.ns.confirm({ title = "Restore and run “" .. summary .. "”?",
		message = "Studio will add a new checkpoint that restores this source, then run it in the local preview. Later checkpoints remain in history.",
		destructive = "Restore and Run", cancel = "Cancel",
		action = DataModel.bound(self.root.store, function()
			if not self:isClean() then self:report("Save or undo your edits before restoring a checkpoint"); return nil end
			local ok, err = self.versions:restoreSource(id, self.session.storage, self.session.workspace.files, self.session.workspace.modelId)
			if ok then ok, err = self.root:reloadProjectSession() end
			self.root.status = ok and "Restored checkpoint as a new version" or ("Could not restore checkpoint: " .. tostring(err))
			self.root.commitStatus = self.root.status
			self:bind(self.root.versions, self.root.session)
			self.root:render()
			return ok, err
		end) })
end

function SourceControl:fetch()
	local github = self.root.github
	if not github or not github.service then self.root.status = "Connect a GitHub repository first"; self.root:render(); return nil end
	if not self:isClean() then self.root.status = "Save or undo your edits before checking GitHub"; self.root:render(); return nil end
	local row = require("apps.studio.models.GitHub").current()
	if not row.linked then self.root.status = "Link a GitHub repository first"; self.root:render(); return nil end
	local branch = row.branch
	self.busy = true
	self.root.commitStatus = "Checking GitHub…"
	local started, startError = self.root.github:start("Checking GitHub…", function(done, current)
		return github.service:fetch(self.versions, branch, function(ok, err)
			if current() then
				self.busy = false
				if ok then
					local review, reviewError = self.versions:remoteReview(branch)
					if review then
						for _, file in ipairs(review.files or {}) do
							file.id = file.path
							file.detail = (STATUS[file.status] or file.status or "Changed") .. (file.oldPath and (" · from " .. file.oldPath) or "")
						end
					end
					self.remoteReview = review or { valid = false, error = tostring(reviewError) }
					self.root.commitStatus = "Fetched GitHub source for review"
					done(true)
				else
					self.root.commitStatus = "GitHub fetch failed: " .. tostring(err)
					done(nil, err)
				end
				self.root:render()
			end
		end)
	end)
	if not started then
		self.busy = false
		self.root.commitStatus = "GitHub fetch failed: " .. tostring(startError)
		self.root:render()
		return nil, startError
	end
	return true
end

function SourceControl:applyRemote()
	local review = self.remoteReview
	if not review or review.relation ~= "remote" or review.valid == false then return nil, "Review a valid fast-forward before applying it" end
	if not self:isClean() then return nil, "Save or undo your edits before applying GitHub source" end
	local reviewed = (review.shortId or review.remoteId:sub(1, 7)) .. " · " .. (review.summary or "incoming source")
	return self.root.ns.confirm({ title = "Apply and run GitHub source?",
		message = "Apply reviewed checkpoint " .. reviewed .. " from " .. review.branch .. " and run it in this project's local preview. Studio verifies the same checkpoint is still current before applying it.",
		destructive = "Apply and Run", cancel = "Cancel",
		action = DataModel.bound(self.root.store, function()
			if not self:isClean() then self:report("Save or undo your edits before applying GitHub source"); return nil end
			local ok, err = self.root.github.service:applyRemote(self.versions, review)
			if ok then ok, err = self.root:reloadProjectSession() end
			self.remoteReview = nil
			self.root.status = ok and "GitHub source applied" or ("Could not apply GitHub source: " .. tostring(err))
			self.root.commitStatus = self.root.status
			self:bind(self.root.versions, self.root.session)
			self.root:render()
			return ok, err
		end) })
end

function SourceControl:preserveRemote()
	local review = self.remoteReview
	if not review or not review.remoteRef then return nil, "Fetch GitHub before creating a review branch" end
	if not self:isClean() then self:report("Save or undo your edits before switching to a GitHub branch"); return nil end
	local defaultName = "github-" .. (review.branch or "main")
	local name = self.branchDraft ~= "" and self.branchDraft or defaultName
	local reviewed = (review.shortId or review.remoteId:sub(1, 7)) .. " · " .. (review.summary or "incoming source")
	return self.root.ns.confirm({ title = "Open “" .. name .. "” and run it?",
		message = "Create a local branch from reviewed GitHub checkpoint " .. reviewed .. " on " .. review.branch .. ", then run it in this project's local preview. The current branch remains intact.",
		destructive = "Open Branch and Run", cancel = "Cancel",
		action = DataModel.bound(self.root.store, function()
			if not self:isClean() then self:report("Save or undo your edits before switching to a GitHub branch"); return nil end
			local ok, err = self.versions:preserveRemoteBranch(review, name)
			if ok then
				self.branchDraft = ""
				ok, err = self.root:reloadProjectSession()
			end
			self.root.status = ok and ("Created local branch " .. name .. " from GitHub") or ("Could not preserve GitHub source: " .. tostring(err))
			self.root.commitStatus = self.root.status
			self:bind(self.root.versions, self.root.session)
			self.root:render()
			return ok, err
		end) })
end

return SourceControl
