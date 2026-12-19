local Model = require("apps.studio.helpers.Chat")
local Agent = require("apps.studio.services.Agent")
local Controller = {}
Controller.__index = Controller
local REPAIR = { errorBytes = 1600, resultBytes = 600, resultCount = 4 }

local function safeText(value, limit)
	if type(value) ~= "string" then return "" end
	value = value:gsub("sk%-or%-v1[%w_%-]+", "[redacted key]")
	value = value:gsub("sk%-%w[%w_%-]+", "[redacted key]")
	value = value:gsub("gh[pousr]_[%w_]+", "[redacted token]")
	value = value:gsub("github_pat_[%w_]+", "[redacted token]")
	value = value:gsub("[Bb]earer%s+[%w%._%-]+", "Bearer [redacted token]")
	value = value:gsub("([Aa][Pp][Ii_%-]?key%s*[:=]%s*)[%w%._%-]+", "%1[redacted]")
	value = value:gsub("%z", "")
	return value:sub(1, limit)
end

function Controller.new()
	return setmetatable({ model = Model, draft = "" }, Controller)
end

function Controller:attach(session, device, preview, changed, interact)
	self:stop()
	self.session, self.device, self.changed = session, device, changed
	self.draft, self.attachments = "", {}
	self.agent = Agent.new(session, device.transport, device.json, preview, changed, interact, device.readFramework)
end

function Controller:presentation(conversation, code)
	if not conversation and self.session then
		conversation = { messages = self.session.workspace.messages, modelId = self.session.workspace.modelId,
			pending = self.agent.pending and self.agent.pending.changes,
		draft = self.draft, busy = self.agent.busy, listening = self.listening, attachments = self.attachments,
			agentMode = self.agent.mode, progress = self.agent.progress, planReady = self.agent.planReady == true }
	end
	conversation = conversation or {}
	conversation.agentMode = conversation.agentMode or (self.agent and self.agent.mode) or "build"
	conversation.progress = conversation.progress or (self.agent and self.agent.progress)
	conversation.planReady = conversation.planReady == true or (self.agent and self.agent.planReady == true) or false
	return self.model.presentation(conversation, code)
end

function Controller:setMode(mode)
	if not self.agent then return nil, "Open a project first" end
	return self.agent:setMode(mode)
end

function Controller:approvePlan()
	if not self.agent or self.agent.mode ~= "plan" or not self.agent.planReady then return nil, "Finish and review a plan before switching to Build" end
	if not self.draft:match("%S") then self.draft = "Implement the plan above now." end
	return self:setMode("build")
end

-- Invite a revision without sending it. Existing composer text belongs to the
-- user and stays untouched; the explicit send remains the only execution step.
function Controller:revisePlan()
	if not self.agent or self.agent.mode ~= "plan" or not self.agent.planReady then
		return nil, "Finish and review a plan before asking for a revision"
	end
	if not self.draft:match("%S") then self.draft = "Revise the plan above before implementation. " end
	if self.changed then self.changed() end
	return true
end

function Controller:discardProposal()
	if not self.agent then return false end
	return self.agent:discardProposal()
end

-- Prepare an editable repair request from the latest visible preview error
-- and interaction checks. This only changes the local composer; send() remains
-- the user's explicit action and is the first point that reads credentials.
function Controller:prepareFix(previewError, results)
	if not self.session then return nil, "Open a project first" end
	if self.agent.busy then return nil, "Wait for the assistant to finish" end
	local messages = self.session.workspace.messages or {}
	if type(previewError) ~= "string" or not previewError:match("%S") then
		for index = #messages, 1, -1 do
			local message = messages[index]
			if type(message.previewError) == "string" and message.previewError:match("%S") then
				previewError = message.previewError
				break
			end
		end
	end
	if type(results) ~= "table" then
		results = {}
		for index = #messages, 1, -1 do
			if messages[index].testResult then
				table.insert(results, messages[index].testResult)
				if #results >= REPAIR.resultCount then break end
			end
		end
	end
	local sections = { "Fix the latest preview or interaction-test failure. Inspect the affected source, reproduce the issue, and make the smallest correct change. Keep the fix as a proposal for my review." }
	local errorText = safeText(previewError, REPAIR.errorBytes)
	if errorText ~= "" then table.insert(sections, "Latest preview error:\n" .. errorText) end
	local checks = {}
	for index = 1, math.min(#results, REPAIR.resultCount) do
		local item = results[index]
		if type(item) == "table" then
			local action = safeText(item.action, 96)
			local result = item.success and "passed" or "failed"
			local summary = safeText(item.summary, REPAIR.resultBytes)
			table.insert(checks, "- " .. action .. " " .. result .. (summary ~= "" and (": " .. summary) or ""))
		elseif type(item) == "string" then
			table.insert(checks, "- " .. safeText(item, REPAIR.resultBytes))
		end
	end
	if #checks > 0 then table.insert(sections, "Recent interaction-test results:\n" .. table.concat(checks, "\n")) end
	if self.agent.mode ~= "build" then
		local changed, err = self.agent:setMode("build")
		if not changed then return nil, err end
	end
	local repair = table.concat(sections, "\n\n")
	self.draft = self.draft ~= "" and (self.draft .. "\n\n---\n\n" .. repair) or repair
	if self.changed then self.changed() end
	return true
end

function Controller:send()
	if not self.session then return nil, "Open a project first" end
	if not self.draft:match("%S") then return nil, "Enter a message" end
	if self.agent.mode == "build" and next(self.session.workspace.drafts or {}) then
		return nil, "Save or discard your source draft before asking Build to edit the project"
	end
	local key = self.device.credentials.read()
	if not key or key == "" then return nil, "Add your OpenRouter API key in Settings", "credentials" end
	local draft, attachments = self.draft, self.attachments
	self.draft, self.attachments = "", {}
	if self.speech then self.speech:cancel(); self.listening = false end
	ok, err = self.agent:send(draft, key, attachments)
	if not ok then self.draft, self.attachments = draft, attachments end
	return ok, err
end

function Controller:stopDictation()
	self.listening = false
	if self.speech then self.speech:cancel() end
end

function Controller:stop()
	if self.agent then self.agent:stop() end
	self:stopDictation()
end

function Controller:newConversation()
	self:stop()
	if self.session then self.session.workspace:clearConversation() end
	self.draft = ""
	if self.changed then self.changed() end
end

function Controller:attachFiles(files)
	if self.agent.busy then return nil, "Wait for the agent to finish" end
	if #self.attachments + #files > 4 then return nil, "Attach up to four text files" end
	for _, file in ipairs(files) do
		if type(file.name) ~= "string" or type(file.text) ~= "string" or #file.text > 128 * 1024 then
			return nil, "Attachments must be UTF-8 text under 128 KB"
		end
	end
	for _, file in ipairs(files) do table.insert(self.attachments, file) end
	self.changed()
	return true
end

function Controller:toggleDictation()
	if self.agent.busy then return end
	if self.listening then self.speech:stop(); return end
	if not self.device.speech then return nil, "Dictation is unavailable" end
	self.dictationPrefix, self.listening = self.draft, true
	if not self.speech then
		self.speech = self.device.speech.recognizer(function(state, text, message)
			if state == "partial" or state == "finished" then
				local prefix = self.dictationPrefix or ""
				self.draft = prefix .. (prefix ~= "" and " " or "") .. (text or "")
			end
			if state == "finished" or state == "idle" or state == "error" then self.listening = false end
			if state == "error" then self.session.workspace:message("error", message or "Dictation failed") end
			self.changed()
		end)
	end
	self.speech:start()
	self.changed()
	return true
end
return Controller
