local Workspaces = require("apps.studio.Model")
local Session = {}
Session.__index = Session

local function conversationSnapshot(messages)
	local saved = {}
	for index, message in ipairs(messages) do
		local item = { id = message.id, role = message.role, text = message.text,
			recoveryId = message.recoveryId, previewState = message.previewState, conclusion = message.conclusion,
			restored = message.restored }
		if type(message.changes) == "table" then
			item.changes = {}
			for _, change in ipairs(message.changes) do
				table.insert(item.changes, { path = change.path, added = change.added, removed = change.removed })
			end
		end
		saved[index] = item
	end
	return saved
end

function Session.open(storage, seed, id)
	local conversation = storage.conversation and storage.conversation.load() or {}
	local saved = storage.load() or {}
	saved.messages = conversation
	local self = setmetatable({ storage = storage, workspace = Workspaces:open(id, seed, saved),
		recovery = storage.recovery and storage.recovery.load() or { nextId = 1, items = {} } }, Session)
	self.recovery.items = self.recovery.items or {}
	self.workspace.persistConversation = function(messages)
		if self.stale then return nil, "This project session is no longer active" end
		if storage.conversation then storage.conversation.save(conversationSnapshot(messages)) end
	end
	local available = {}
	for _, item in ipairs(self.recovery.items) do if item.active ~= false then available[item.id] = true end end
	local changed = false
	for _, message in ipairs(self.workspace.messages) do
		if message.recoveryId and not available[message.recoveryId] then message.recoveryId, changed = nil, true end
	end
	if changed then self.workspace.persistConversation(self.workspace.messages) end
	local latest = self.recovery.undo
	if type(latest) == "table" and not next(self.workspace.history) then
		self.workspace.history = { latest }
	end
	return self
end

function Session:apply(changes)
	local files, err = self.workspace:prepare(changes)
	if not files then return nil, err end
	return self:saveFiles(files)
end

local function copy(files)
	local result = {}
	for path, content in pairs(files) do result[path] = content end
	return result
end

local function copyRecovery(value)
	local result = { nextId = tonumber(value.nextId) or 1, items = {}, undo = value.undo and copy(value.undo) or nil }
	for _, item in ipairs(value.items or {}) do
		local paths = {}
		for path, content in pairs(item.paths or {}) do
			if type(content) == "table" then paths[path] = { before = content.before, after = content.after } end
		end
		table.insert(result.items, { id = item.id, paths = paths, active = item.active ~= false })
	end
	return result
end

local function persistRecovery(session, value)
	if session.storage.recovery then return session.storage.recovery.save(value) end
	return true
end

function Session:saveFiles(files, options)
	if self.stale then return nil, "This project session is no longer active" end
	local valid, validationError = Workspaces.validate(files)
	if not valid then return nil, validationError end
	-- The accepted assistant edit gets a source checkpoint immediately before
	-- its bytes replace the current project files.
	if options and type(options.changes) == "table" and #options.changes > 0 and self.storage.versions then
		local checkpoint, checkpointError = self.storage.versions:record("Before assistant edit")
		if checkpoint == nil then return nil, checkpointError or "Could not checkpoint source before assistant edit" end
	end
	local before = copyRecovery(self.recovery)
	local nextRecovery = copyRecovery(self.recovery)
	nextRecovery.undo = copy(self.workspace.files)
	local recoveryId
	if options and type(options.changes) == "table" and #options.changes > 0 then
		recoveryId = tostring(nextRecovery.nextId)
		nextRecovery.nextId = nextRecovery.nextId + 1
		local paths = {}
		for _, change in ipairs(options.changes) do
			local path = type(change.path) == "string" and (change.path:match("^demo/playground/") and change.path or ("demo/playground/" .. change.path))
			if path and Workspaces.validPath(path) then
				paths[path] = { before = self.workspace.files[path] or false, after = files[path] or false }
			end
		end
		table.insert(nextRecovery.items, { id = recoveryId, paths = paths, active = true })
		while #nextRecovery.items > 20 do table.remove(nextRecovery.items, 1) end
	end
	local ok, err = persistRecovery(self, nextRecovery)
	if not ok then return nil, err or "Could not save undo data" end
	local ok, err = self.storage.save({ files = files, modelId = self.workspace.modelId })
	if not ok then
		persistRecovery(self, before)
		return nil, err or "Could not save project"
	end
	ok, err = self.workspace:commit(files)
	if not ok then
		persistRecovery(self, before)
		return nil, err
	end
	self.recovery = nextRecovery
	return true, recoveryId
end

function Session:saveDrafts()
	if self.stale then return nil, "This project session is no longer active" end
	local changes = self.workspace:pendingChanges()
	if #changes == 0 then return true end
	return self:apply(changes)
end

function Session:undo()
	if self.stale then return nil, "This project session is no longer active" end
	local row = self.workspace
	if next(row.drafts) then return row:undo() end
	local previous = row.history[#row.history]
	if not previous then return nil, "Nothing to undo" end
	local ok, err = self.storage.save({ files = previous, modelId = row.modelId })
	if not ok then return nil, err end
	ok, err = row:undo()
	if not ok then return nil, err end
	local state = copyRecovery(self.recovery)
	state.undo = row.history[#row.history] and copy(row.history[#row.history]) or nil
	ok, err = persistRecovery(self, state)
	if not ok then return nil, err or "Could not save undo state" end
	self.recovery = state
	return true
end

function Session:restoreChange(id)
	if self.stale then return nil, "This project session is no longer active" end
	local row = self.workspace
	if next(row.drafts) then return nil, "Save or discard your draft before restoring a change" end
	local selected
	for _, item in ipairs(self.recovery.items) do
		if item.id == tostring(id) and item.active ~= false then selected = item; break end
	end
	if not selected then return nil, "This change is no longer available to restore" end
	local files = copy(row.files)
	for path, values in pairs(selected.paths) do
		if row.files[path] ~= values.after then
			return nil, "This file changed after the selected assistant edit; restore the newer change first"
		end
		if values.before == false then files[path] = nil else files[path] = values.before end
	end
	local valid, validationError = Workspaces.validate(files)
	if not valid then return nil, validationError end
	local previous = copyRecovery(self.recovery)
	local nextRecovery = copyRecovery(self.recovery)
	nextRecovery.undo = copy(row.files)
	for _, item in ipairs(nextRecovery.items) do if item.id == tostring(id) then item.active = false end end
	local ok, err = persistRecovery(self, nextRecovery)
	if not ok then return nil, err or "Could not save undo data" end
	ok, err = self.storage.save({ files = files, modelId = row.modelId })
	if not ok then
		persistRecovery(self, previous)
		return nil, err or "Could not restore the change"
	end
	ok, err = row:commit(files)
	if not ok then
		persistRecovery(self, previous)
		return nil, err
	end
	self.recovery = nextRecovery
	for _, message in ipairs(row.messages) do
		if message.recoveryId == tostring(id) then message.recoveryId = nil end
	end
	if row.persistConversation then row.persistConversation(row.messages) end
	return true
end

function Session:canSwitch()
	if self.stale then return nil, "This project session is no longer active" end
	if next(self.workspace.drafts) then return nil, "Save or discard your draft before changing branches" end
	return true
end

function Session:deactivate()
	self.stale = true
	return true
end

function Session:restoreVersion(id)
	if self.stale then return nil, "This project session is no longer active" end
	if next(self.workspace.drafts) then return nil, "Save or discard your draft before restoring a version" end
	local versions = self.storage.versions
	if not versions then return nil, "Project history is unavailable" end
	local commit, files = versions:restoreSource(id, self.storage, self.workspace.files, self.workspace.modelId)
	if not commit then return nil, files end
	local ok, err = self.workspace:commit(files)
	if not ok then return nil, err end
	return commit
end

function Session:context()
	local result, bytes = {}, 0
	for index = #self.workspace.messages, 1, -1 do
		local message = self.workspace.messages[index]
		local role = message.role == "user" and "user" or (message.role == "agent" and "assistant" or nil)
		if role and type(message.text) == "string" then
			local size = #message.text
			if #result >= 24 or bytes + size > 24 * 1024 then break end
			table.insert(result, 1, { role = role, content = message.text })
			bytes = bytes + size
		end
	end
	return result
end

function Session:newConversation()
	if self.stale then return nil, "This project session is no longer active" end
	self.workspace:clearConversation()
	return true
end

function Session:setModel(value)
	if self.stale then return nil, "This project session is no longer active" end
	local previous = self.workspace.modelId
	local ok, err = self.workspace:update({ modelId = value })
	if not ok then return nil, err end
	ok, err = self.storage.save({ files = self.workspace.files, modelId = value })
	if not ok then self.workspace:update({ modelId = previous }); return nil, err end
	return true
end

return Session
