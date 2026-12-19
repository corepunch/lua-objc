local Model = require("data.model")
local PREFIX = "demo/playground/"
local REQUIRED = { "init.lua", "Model.lua", "Controller.lua" }
local LIMITS = { fileBytes = 128 * 1024, totalBytes = 1024 * 1024, history = 20 }
local CHAT = { messages = 200, totalBytes = 256 * 1024, messageBytes = 8 * 1024 }

local function copy(files)
	local result = {}
	for path, source in pairs(files) do result[path] = source end
	return result
end

local function validPath(path)
	if type(path) ~= "string" or path:sub(1, #PREFIX) ~= PREFIX or path == PREFIX .. "project.lua" then return false end
	if path:find("[^%w_./%-]") or path:find("//", 1, true) then return false end
	for part in path:gmatch("[^/]+") do
		if part == "." or part == ".." or part:lower() == ".git" then return false end
	end
	-- A project's agent guide is the one file that is not code.
	return path:match("%.lua$") ~= nil or path:match("%.etlua$") ~= nil or path == PREFIX .. "AGENTS.md"
end

local function validate(files)
	if type(files) ~= "table" then return nil, "Project must contain files" end
	local total = 0
	for path, source in pairs(files) do
		if not validPath(path) then return nil, "Invalid project path: " .. tostring(path) end
		if type(source) ~= "string" or #source > LIMITS.fileBytes then return nil, "File too large: " .. path end
		total = total + #source
		local ok, err
		if path:match("%.md$") then
			ok = true
		elseif path:match("%.lua$") then
			ok, err = load(source, "@" .. path, "t", {})
		else
			local parser = require("etlua").Parser()
			local code
			code, err = parser:compile_to_lua(source)
			if code then ok, err = parser:load(code, "@" .. path) end
		end
		if not ok then return nil, tostring(err) end
	end
	if total > LIMITS.totalBytes then return nil, "Project exceeds 1 MB" end
	for _, path in ipairs(REQUIRED) do
		if not files[PREFIX .. path] then return nil, "Missing " .. path end
	end
	local hasView = false
	for path in pairs(files) do if path:match("%.etlua$") then hasView = true end end
	if not hasView then return nil, "A project needs an etlua view" end
	return true
end

local Workspaces, Workspace = Model:extend("studioWorkspaces", {
	primaryKey = "id",
	constraints = {
		files = function(_, files)
			local ok, err = validate(files)
			if not ok then return err end
		end,
		modelId = function(_, value)
			if type(value) ~= "string" or not value:match("^[%w_.:%-]+/[%w_./:%-]+$") then
				return "Enter a provider/model ID"
			end
		end,
	},
})
Workspaces.validPath = validPath
Workspaces.validate = validate

function Workspaces:open(id, seed, saved)
	local existing = self:find(id)
	if existing then return existing end
	local row, err = self:create({ id = id, files = copy(saved and saved.files or seed),
		modelId = saved and saved.modelId or "openrouter/free", revision = 0,
		history = {}, messages = saved and saved.messages or {}, drafts = {} })
	assert(row, err)
	return row
end

function Workspace:listFiles()
	local result = {}
	for path in pairs(self.files) do table.insert(result, path) end
	table.sort(result)
	return result
end

function Workspace:prepare(changes)
	if type(changes) ~= "table" or #changes == 0 then return nil, "Expected nonempty changes" end
	local files, seen = copy(self.files), {}
	for _, change in ipairs(changes) do
		if type(change) ~= "table" or not validPath(change.path) then return nil, "Invalid file path" end
		if seen[change.path] then return nil, "Duplicate file path" end
		seen[change.path] = true
		if type(change.content) ~= "string" then return nil, "Expected file content" end
		files[change.path] = change.content
	end
	local ok, err = validate(files)
	if not ok then return nil, err end
	return files
end

function Workspace:commit(files)
	local ok, err = validate(files)
	if not ok then return nil, err end
	table.insert(self.history, (copy(self.files)))
	if #self.history > LIMITS.history then table.remove(self.history, 1) end
	self.files, self.drafts, self.revision = copy(files), {}, self.revision + 1
	return true
end

function Workspace:edit(path, source)
	if not validPath(path) or self.files[path] == nil then return nil, "Select a project source file" end
	if type(source) ~= "string" or #source > LIMITS.fileBytes then return nil, "Source exceeds 128 KB" end
	self.drafts[path] = source ~= self.files[path] and source or nil
	return true
end

function Workspace:source(path)
	return self.drafts[path] or self.files[path]
end

function Workspace:pendingChanges()
	local changes = {}
	for path, content in pairs(self.drafts) do table.insert(changes, { path = path, content = content }) end
	table.sort(changes, function(a, b) return a.path < b.path end)
	return changes
end

function Workspace:undo()
	if next(self.drafts) then self.drafts = {}; return true end
	local previous = table.remove(self.history)
	if not previous then return nil, "Nothing to undo" end
	self.files, self.revision = previous, self.revision + 1
	return true
end

function Workspace:message(role, text, details)
	if role ~= "user" and role ~= "agent" and role ~= "error" then return nil end
	local function redact(value)
		value = tostring(value or "")
		value = value:gsub("sk%-or%-v1[%w_%-]+", "[redacted key]")
		value = value:gsub("sk%-%w[%w_%-]+", "[redacted key]")
		value = value:gsub("gh[pousr]_[%w_]+", "[redacted token]")
		value = value:gsub("github_pat_[%w_]+", "[redacted token]")
		value = value:gsub("[Bb]earer%s+[%w%._%-]+", "Bearer [redacted token]")
		value = value:gsub("([Aa][Pp][Ii_%-]?key%s*[:=]%s*)[%w%._%-]+", "%1[redacted]")
		return value:sub(1, CHAT.messageBytes)
	end
	local message = { id = #self.messages + 1, role = role, text = redact(text) }
	local source = details and details.changes
	if type(source) == "table" then
		message.changes = {}
		for index = 1, math.min(#source, 32) do
			local change = source[index]
			if type(change) == "table" and type(change.path) == "string" then
				table.insert(message.changes, { path = change.path, added = math.max(0, tonumber(change.added) or 0),
					removed = math.max(0, tonumber(change.removed) or 0) })
			end
		end
	end
	if details and type(details.recoveryId) == "string" then message.recoveryId = details.recoveryId end
	if details and (details.previewState == "ready" or details.previewState == "error") then message.previewState = details.previewState end
	if details and type(details.previewError) == "string" then message.previewError = redact(details.previewError) end
	if details and type(details.testResult) == "table" then
		local result = details.testResult
		if type(result.action) == "string" then
			message.testResult = { action = redact(result.action):sub(1, 120),
				success = result.success == true,
				summary = redact(result.summary):sub(1, 800) }
		end
	end
	if details and details.restored == true then message.restored = true end
	if details and type(details.conclusion) == "string" then message.conclusion = redact(details.conclusion) end
	table.insert(self.messages, message)
	local bytes, first = 0, 1
	for index = #self.messages, 1, -1 do
		local itemBytes = #self.messages[index].text
		for _, change in ipairs(self.messages[index].changes or {}) do itemBytes = itemBytes + #change.path + 24 end
		if bytes + itemBytes > CHAT.totalBytes or #self.messages - index + 1 > CHAT.messages then first = index + 1; break end
		bytes = bytes + itemBytes
	end
	if first > 1 then
		for _ = 1, first - 1 do table.remove(self.messages, 1) end
		for index, item in ipairs(self.messages) do item.id = index end
	end
	if self.persistConversation then self.persistConversation(self.messages) end
	return message
end

function Workspace:clearConversation()
	self.messages = {}
	if self.persistConversation then self.persistConversation(self.messages) end
end

function Workspace:transcript()
	local lines = {}
	for _, item in ipairs(self.messages) do table.insert(lines, item.role .. "\n" .. item.text) end
	return table.concat(lines, "\n\n")
end

return Workspaces
