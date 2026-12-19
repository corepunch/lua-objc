local Changes = require("apps.studio.helpers.Changes")
local Api = require("apps.studio.helpers.Api")
local Agent = {}
Agent.__index = Agent
local LIMITS = {steps=24, outputTokens=8192}
local BASE_PROMPT = [[You help develop the user's Lua app, which runs live in UIKit on the iPhone or iPad in front of the user.
Use listFiles and readFile before editing. Read each needed file once; multiple readFile calls may share a reply.
If the project has demo/playground/AGENTS.md, read it first and follow it: it is the project's own rulebook. A game project also needs readDocumentation("games").
Choose bundled CC0 models yourself with searchAssets unless the user wants to choose. Use returned paths literally and check bounds, pivot and clips. Explain your choices. Do not invent paths or download external assets.
Call readDocumentation before using controls, model methods, or templates not demonstrated in the starter.
Use demo/playground/init.lua returning Controller; Model.lua owns domain logic; Controller.lua binds actions;
Lapis models (data.model) own queries and mutations; bind the project store at entry points.
views/layouts, views/pages, and views/components contain etlua templates and own ALL view trees. Use require("ns") and require("ui.xml"). Only createWindow calls ns.Window.
Templates support Window, VStack, HStack, Spacer, Label, Button, TextField, TextEditor, Toggle, ScrollView,
Divider, SystemImage. Use native controls and semantic colors. Flexible content uses flexGrow="1".
Button action="name" resolves data.actions.name. id="name" gives refs.name for a rendered view.
Column and ToolbarItem keep their own id fields.
Use <%= value %> for escaped attributes and partial() for reusable etlua views. Read existing code to follow its API.
Changes must fit the existing UIKit APIs. Be concise and clear.]]
local BUILD_GUIDANCE = [[Never guess event bindings, model methods, or pass custom action arguments through Resources. Apply complete files with applyFiles; every proposal waits for user review before it is saved and run.
applyFiles takes {"files":[{"path":"demo/playground/Model.lua","content":"complete source"}]}. The files value is a JSON array, never a JSON-encoded string. Send source with normal JSON escaping only.
No shell, package installation, or native compilation. After rendering, use testAction to exercise interactions; a ready preview alone does not prove them. If preview or testAction reports an error, fix it.]]
local MODE_PROMPTS = {
	["chat"] = [[You are in Chat mode. Answer questions and discuss the project. You may inspect project files and documentation with read-only tools. Never edit files, reload a preview, or invoke app actions.]],
	["plan"] = [[You are in Plan mode. Inspect the project only with read-only tools, then produce a concise, ordered implementation plan with files to change and how to verify it. Never edit files, reload a preview, or invoke app actions. The user must explicitly switch to Build mode before any implementation can begin.]],
	["build"] = [[You are in Build mode. Implement the user's request with the available tools. Every source edit must be proposed with applyFiles and held for the user's review before saving or running.]],
}
local function tool(name, description, properties, required)
	return { type = "function", ["function"] = { name = name, description = description,
		parameters = { type = "object", properties = properties, required = required } } }
end
local READ_TOOLS = {
	tool("listFiles", "List project source paths", { project = { type = "string", description = "Use playground" } }, { "project" }),
	tool("readFile", "Read a project source file", { path = { type = "string" } }, { "path" }),
	tool("readDocumentation", "Read the actual supported app API with working examples before adding controls or model operations", {
		topic = {type = "string", enum = {"controls", "models", "templates", "games"}},
	}, {"topic"}),
	tool("searchAssets", "Find bundled Kenney GLB models by one singular substring (character, dungeon, furniture, chair, racing, car, space). Returns up to 12 with placement metadata. Narrow or retry if needed.", {
		query = {type = "string"},
	}, {"query"}),
	tool("readKit", "Read a shared 3-D asset kit's manifest: every model's size, pivot, tags and animation clips.", {
		kit = {type = "string", description = "Kit folder name, such as platformer-kit"},
	}, {"kit"}),
}
local BUILD_TOOLS = {
	tool("applyFiles", "Propose complete source files for user review. Approved edits save and run together.", {
		files = { type = "array", description = "An array of file objects, NOT a JSON-encoded string. Each content is the complete source text.", items = { type = "object", properties = { path = { type = "string" }, content = { type = "string" } }, required = { "path", "content" } } },
	}, { "files" }),
	tool("testAction", "Run a named controller action in the current preview and return its data (not a reload). Use it to test interactions and repair errors", {
		action = {type = "string", description = "An existing key in the preview controller actions table"},
		text = {type = "string", description = "Optional string argument, for a text input action"},
		index = {type = "number", description = "Optional numeric argument, such as a zero-based picker index"},
		state = {type = "boolean", description = "Optional boolean argument, for a toggle"},
	}, {"action"}),
	tool("preview", "Reload the app and get its runtime error, if any", { project = { type = "string" } }, { "project" }),
}
function Agent.new(session, transport, json, preview, changed, interact, readFramework)
	return setmetatable({ session = session, transport = transport, json = json, preview = preview, readFramework = readFramework,
		changed = changed, interact = interact, generation = 0, mode = "build", conversation = {}, fresh = false }, Agent)
end
local TOOL_LABELS = {listFiles="Reading project files", readFile="Reading source", readDocumentation="Reading framework docs",
	searchAssets="Searching bundled assets", readKit="Reading asset kit", applyFiles="Preparing source review",
	testAction="Testing app interaction", preview="Reloading preview"}
local function systemPrompt(mode)
	mode = MODE_PROMPTS[mode] and mode or "build"
	local prompt = BASE_PROMPT .. "\n\n" .. assert(MODE_PROMPTS[mode], "Missing mode prompt: " .. tostring(mode))
	return mode == "build" and (prompt .. "\n\n" .. BUILD_GUIDANCE) or prompt
end
local function allowedTools(mode)
	mode = MODE_PROMPTS[mode] and mode or "build"
	local tools = {}
	for _, definition in ipairs(READ_TOOLS) do table.insert(tools, definition) end
	if mode == "build" then for _, definition in ipairs(BUILD_TOOLS) do table.insert(tools, definition) end end
	return tools
end
local function isReadTool(name)
	for _, definition in ipairs(READ_TOOLS) do if definition["function"].name == name then return true end end
	return false
end
local function cancelRequest(agent)
	agent.generation = agent.generation + 1
	local cancel = agent.cancel
	agent.cancel, agent.busy, agent.pending, agent.progress = nil, false, nil, nil
	if cancel then cancel() end
end
function Agent:stop()
	cancelRequest(self)
	self.conversation = { { role = "system", content = systemPrompt(self.mode) } }
	self.conversationMode, self.fresh = self.mode, true
	self.planReady = false
	self.changed()
end
function Agent:discardProposal()
	if not self.pending then return false end
	cancelRequest(self)
	self.conversation = { { role = "system", content = systemPrompt(self.mode) } }
	self.conversationMode, self.fresh = self.mode, true
	self.planReady = false
	self.session.workspace:message("agent", "Proposed changes discarded.")
	self.changed()
	return true
end
function Agent:setMode(mode)
	if not MODE_PROMPTS[mode] then return nil, "Choose Chat, Plan, or Build" end
	if self.busy then return nil, "Wait for the agent to finish" end
	self.mode = mode
	self.conversation, self.conversationMode, self.fresh = {}, nil, false
	self.planReady = false
	self.changed()
	return true
end
function Agent:setProgress(label, step, toolName)
	self.progress = { label = label, step = step, total = LIMITS.steps, tool = toolName }
	self.changed()
end
function Agent:execute(call)
	local fn = assert(call["function"], "Missing tool function")
	if self.mode ~= "build" and not isReadTool(fn.name) then
		return {error = "This tool is unavailable in " .. self.mode:upper() .. " mode. Switch to Build mode to make changes or run the app."}
	end
	local args = self.json.decode(fn.arguments)
	assert(type(args) == "table", "Invalid tool arguments")
	if fn.name == "listFiles" then return self.session.workspace:listFiles() end
	if fn.name == "readFile" then return (assert(self.session.workspace.files[args.path], "File not found")) end
	if fn.name == "readDocumentation" then
		local guide, err = Api.read(args.topic)
		return guide or {error=err}
	end
	if fn.name == "searchAssets" then return Api.searchAssets(args.query, self.readFramework) end
	if fn.name == "readKit" then
		if not self.readFramework then return {error = "Asset kits are not available here"} end
		local manifest, err = Api.kit(args.kit, self.readFramework)
		return manifest or {error = err}
	end
	if fn.name == "applyFiles" then
		if type(args.files) ~= "table" or #args.files == 0 then
			return { error = 'applyFiles.files must be a nonempty JSON array of {path, content} objects, not a JSON-encoded string. Example: {"files":[{"path":"demo/playground/Model.lua","content":"return {}"}]}' }
		end
		local workspace = self.session.workspace
		local files, err = workspace:prepare(args.files)
		if not files then return { error = err } end
		local changes = Changes.between(workspace.files, files)
		if #changes == 0 then return { saved = false, unchanged = true } end
		return nil, { files = files, revision = workspace.revision, changes = changes }
	end
	if fn.name == "testAction" then
		if not self.interact then return {error="Preview interaction testing is unavailable"} end
		local value, count
		count = 0
		for _, key in ipairs({"text", "index", "state"}) do
			if args[key] ~= nil then value, count = args[key], count + 1 end
		end
		if count > 1 then return {error="Supply only one of text, index, or state"} end
		local data, err = self.interact(args.action, value)
		local success = data ~= nil
		local encoded
		local safe, summary = pcall(function()
			local value = success and data or { error = tostring(err or "Interaction failed") }
			return self.json.encode(value)
		end)
		if safe and type(summary) == "string" then
			encoded = summary
		elseif safe and type(summary) == "table" then
			local keys, parts = {}, {}
			for key in pairs(summary) do if type(key) == "string" or type(key) == "number" then table.insert(keys, key) end end
			table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
			for index = 1, math.min(#keys, 8) do
				local key = keys[index]
				local value = summary[key]
				if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
					table.insert(parts, tostring(key) .. "=" .. tostring(value))
				else
					table.insert(parts, tostring(key) .. "=<" .. type(value) .. ">")
				end
			end
			encoded = table.concat(parts, ", ")
		else
			encoded = tostring(summary or err or data)
		end
		self.session.workspace:message("agent", "Test action " .. tostring(args.action) .. (success and " completed." or " failed."), {
			testResult = { action = tostring(args.action or ""), success = success, summary = encoded },
		})
		return data and {data=data} or {error=err}
	end
	if fn.name == "preview" then
		local ok, err = self.preview()
		self.session.workspace:message("agent", ok and "Preview loaded." or "Preview failed.", {
			previewState = ok and "ready" or "error", previewError = err,
		})
		return { preview = ok and "ready" or "error", error = err }
	end
	error("Unknown tool: " .. tostring(fn.name))
end
-- Only the reviewed snapshot can be committed. A second edit in the same
-- provider response gets its own review after the first one completes.
function Agent:approve()
	local pending = self.pending
	if not pending then return false end
	self.pending = nil
	local workspace = self.session.workspace
	if pending.revision ~= workspace.revision or next(workspace.drafts) then
		self:stop()
		return false
	end
	local ok, recoveryId = self.session:saveFiles(pending.files, {changes = pending.changes})
	if not ok then
		workspace:message("error", tostring(recoveryId))
		self.progress = nil
		pending.resume({ error = recoveryId })
		return false
	end
	local rendered, previewError = self.preview()
	local state = rendered and "ready" or "error"
	workspace:message("agent", "Saved changes. Undo is available.",
		{ changes = pending.changes, previewState = state, previewError = previewError, recoveryId = recoveryId })
	pending.resume({ saved = true, preview = state, error = previewError })
	return true
end

function Agent:send(text, key, attachments)
	if self.busy then return nil, "The agent is already working" end
	if type(text) ~= "string" or not text:match("%S") then return nil, "Enter a message" end
	if not key or key == "" then return nil, "Add an OpenRouter API key in Settings to use the free router or a stronger model" end
	self.busy = true
	self.generation = self.generation + 1
	local generation, rounds = self.generation, 0
	self.planReady = false
	local rebuild = self.conversationMode ~= self.mode or #self.conversation == 0
	local context = rebuild and not self.fresh and self.session.context and self.session:context() or {}
	self.session.workspace:message("user", text)
	local content = text
	for _, file in ipairs(attachments or {}) do
		content = content .. "\n\nAttached context (" .. file.name .. "):\n" .. file.text
	end
	if rebuild then
		self.conversation = { { role = "system", content = systemPrompt(self.mode) } }
		for _, item in ipairs(context) do table.insert(self.conversation, item) end
		self.conversationMode = self.mode
	end
	table.insert(self.conversation, { role = "user", content = content })
	self.fresh = false
	local checkpoint = #self.conversation
	local function fail(message)
		self.session.workspace:message("error", message)
		cancelRequest(self)
		-- Keep completed exchanges for a manual retry; discard a partial tool
		-- exchange if executing or encoding its results failed.
		for index = #self.conversation, checkpoint + 1, -1 do table.remove(self.conversation, index) end
		self.changed()
	end
	local function step()
		if generation ~= self.generation then return end
		rounds = rounds + 1
		if rounds > LIMITS.steps then
			self.session.workspace:message("error", "Stopped after " .. LIMITS.steps .. " agent steps. You can continue with another message.")
			self.busy, self.progress = false, nil
			self.changed()
			return
		end
		self:setProgress("Thinking", rounds)
		checkpoint = #self.conversation
		local payload = { model = self.session.workspace.modelId, provider = { require_parameters = true }, messages = self.conversation, tools = allowedTools(self.mode),
			stream = false, max_tokens = LIMITS.outputTokens }
		local request = {}
		self.request = request
		local ok, cancel = pcall(self.transport, payload, key, function(response, err)
			if request.finished then return end
			request.finished = true
			if generation ~= self.generation then return end
			self.cancel = nil
			if err then fail(err); return end
			local choice = type(response) == "table" and type(response.choices) == "table" and response.choices[1]
			local message = type(choice) == "table" and choice.message
			if type(message) ~= "table" then fail("OpenRouter returned no assistant message"); return end
			if choice.finish_reason == "length" then
				fail("OpenRouter reached the response token limit. Incomplete edits were not applied. Ask for a smaller change or choose another model."); return
			end
			if choice.finish_reason == "content_filter" or (type(message.refusal) == "string" and message.refusal:match("%S")) then
				fail("The model declined this request. Rephrase it or choose another model."); return
			end
			if choice.finish_reason == "error" or choice.error then
				local detail = type(choice.error) == "table" and choice.error.message or "The provider could not complete the response"
				fail("OpenRouter: " .. tostring(detail)); return
			end
			local calls = message.tool_calls
			if calls ~= nil and type(calls) ~= "table" then fail("OpenRouter returned invalid tool calls"); return end
			if type(calls) == "table" and next(calls) ~= nil and #calls == 0 then fail("OpenRouter returned invalid tool calls"); return end
			if not (type(message.content) == "string" and message.content:match("%S")) and not (calls and #calls > 0) then
				fail("OpenRouter returned an empty response. Try again or choose another model."); return
			end
			local ids = {}
			for _, call in ipairs(calls or {}) do
				if type(call) ~= "table" or type(call.id) ~= "string" or call.id == "" or ids[call.id] then
					fail("Invalid tool call ID"); return
				end
				ids[call.id] = true
			end
			table.insert(self.conversation, message)
			if type(message.content) == "string" and message.content ~= "" then self.session.workspace:message("agent", message.content) end
			if type(calls) == "table" and #calls > 0 then
				local function record(call, ok, result)
					local encoded, content = pcall(self.json.encode, ok and { result = result } or { error = tostring(result) })
					if not encoded then fail("Could not encode tool result: " .. tostring(content)); return false end
					table.insert(self.conversation, { role = "tool", tool_call_id = call.id, content = content })
					return true
				end
				local function run(first)
					if generation ~= self.generation then return end
					for i = first, #calls do
						local call = calls[i]
						local name = call["function"] and call["function"].name or "tool"
						self:setProgress(TOOL_LABELS[name] or "Using " .. tostring(name), rounds, name)
						local ok, result, proposal = pcall(self.execute, self, call)
						if ok and result == nil and proposal then
							proposal.resume = function(answer)
								if generation == self.generation and record(call, true, answer) then run(i + 1) end
							end
							self.pending = proposal
							self:setProgress("Waiting for source review", rounds, name)
							self.changed()
							return
						end
						if not record(call, ok, result) then return end
					end
					step()
				end
				run(1)
			else
				if self.mode == "plan" and type(message.content) == "string" and message.content:match("%S") then
					self.planReady = true
				end
				self.busy, self.progress = false, nil
				self.changed()
			end
		end)
		if not ok then fail("Request failed: " .. tostring(cancel)); return end
		-- A synchronous response can already have completed or started the next
		-- request. Never install its old cancellation function over the new one.
		if self.request == request and not request.finished and generation == self.generation then
			self.cancel = cancel
		end
	end
	step()
	return true
end
return Agent
