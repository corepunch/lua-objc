local t = require("TestKit")
local DataModel = require("data.model")
local Store = require("apps.studio.Store")
local Session = require("apps.studio.services.Session")
local Root = require("apps.studio.Controller")

local seed = {
	["demo/playground/init.lua"] = "return {}",
	["demo/playground/Model.lua"] = "return { count = 0 }",
	["demo/playground/Controller.lua"] = "return {}",
	["demo/playground/views/Window.etlua"] = '<Label text="Hello" />',
}
local savedFiles, savedChat, savedRecovery = nil, {}, { nextId = 1, items = {} }
local storage = {
	load = function() return savedFiles and { files = savedFiles, modelId = "openrouter/free" } end,
	save = function(value) savedFiles = value.files; return true end,
	conversation = { load = function() return savedChat end, save = function(value) savedChat = value; return true end },
	recovery = { load = function() return savedRecovery end, save = function(value) savedRecovery = value; return true end },
}
local requests = {}
local device = {
	credentials = { read = function() return "fixture-key" end },
	json = { decode = function(value) return value end, encode = function(value) return value end },
	transport = function(payload, key, callback)
		t.assertEqual(key, "fixture-key", "the key is supplied only to the explicit Send transport")
		table.insert(requests, { payload = payload, callback = callback })
		return function() end
	end,
}
local root = Root.new({ catalog = {
	createFromPrompt = function(_, title, prompt)
		t.assertEqual(title, "Garden Notes", "prompt creation uses its separate title")
		t.assertEqual(prompt, "Make a garden watering tracker", "the prompt seeds the new project conversation")
		return { id = "PromptGarden", workspace = { versions = { close = function() end } } }
	end,
} })
root.device, root.render = device, function() end
root.showLatestTurn = function() end
root.previewFactory = function() return { render = function() return {} end, interact = function() return {} end,
	close = function() end } end
root.openProject = function(_, id)
	DataModel.bind(Store())
	root.session = Session.open(storage, seed, id)
	root.chat:attach(root.session, device, function() return true end, function() end, function() return {} end)
	return true
end
root.promptDraft, root.projectNameDraft = "Make a garden watering tracker", "Garden Notes"
assert(root:createFromPrompt())
t.assertEqual(root.chat.draft, "Make a garden watering tracker", "creation leaves the prompt in the composer")
t.assertEqual(#requests, 0, "creation does not make a network request")

assert(root.chat:send())
t.assertEqual(#requests, 1, "Send starts the model request")
t.assertEqual(requests[1].payload.messages[#requests[1].payload.messages].content,
	"Make a garden watering tracker", "the explicit request sends the composer text")
local editCall = { id = "edit", ["function"] = { name = "applyFiles",
	arguments = { files = {{ path = "demo/playground/Model.lua", content = "return { count = 1 }" }} } } }
local response = { choices = {} }
table.insert(response.choices, { message = { role = "assistant", tool_calls = { editCall } } })
requests[1].callback(response)
t.expect(root.chat.agent.pending, "source changes pause for approval")
t.assertEqual(root.session.workspace.files["demo/playground/Model.lua"], seed["demo/playground/Model.lua"],
		"proposed source remains uncommitted before approval")
assert(root.chat.agent:approve())
t.assertEqual(root.session.workspace.files["demo/playground/Model.lua"], "return { count = 1 }", "approval saves source")
t.assertEqual(#requests, 2, "approval resumes the model tool loop")
requests[2].callback({ choices = {{ message = { role = "assistant", content = "The tracker is ready." }}} })

local savedMessage = root.session.workspace.messages[#root.session.workspace.messages - 1]
local recoveryId = savedMessage.recoveryId
t.expect(recoveryId, "the approved edit has a matching recovery card")
DataModel.bind(Store())
local reopened = Session.open(storage, seed, "PromptGarden")
t.expect(reopened.workspace:transcript():find("Make a garden watering tracker", 1, true),
		"reopening restores the prompt in the project conversation")
t.expect(reopened:context()[1].content:find("Make a garden watering tracker", 1, true),
		"reopened user text is usable as bounded context")
t.assertEqual(reopened.workspace.files["demo/playground/Model.lua"], "return { count = 1 }", "approved files survive relaunch")
root.session, root.model, root.projects, root.activeProject = reopened, reopened.workspace, {}, { id = "PromptGarden" }
root.chat.agent.busy = false
root.reloadPreview = function() return true end
root.actions = root:workspaceActions()
local restoreAction = root.actions["restoreChange_" .. recoveryId]
t.expect(type(restoreAction) == "function", "a relaunched card resolves its dynamic restore action")
assert(restoreAction())
t.assertEqual(reopened.workspace.files["demo/playground/Model.lua"], seed["demo/playground/Model.lua"],
		"the routed card action restores its prior source after relaunch")
local restoredStatus = require("apps.studio.helpers.Capsule").status({
	messages = reopened.workspace.messages, project = root.activeProject })
t.assertEqual(restoredStatus.title, "Change restored", "the phone reports a successful source and preview restore")
t.assertEqual(root.actions["restoreChange_" .. recoveryId](), nil, "a stale card action cannot restore the change twice")
local staleStatus = require("apps.studio.helpers.Capsule").status({
	messages = reopened.workspace.messages, project = root.activeProject })
t.assertEqual(staleStatus.title, "Something went wrong", "a stale restore reports a visible failure")

local changedFiles = {}
for path, source in pairs(reopened.workspace.files) do changedFiles[path] = source end
changedFiles["demo/playground/Model.lua"] = "return { count = 2 }"
local _, nextRecoveryId = reopened:saveFiles(changedFiles, { changes = {{ path = "Model.lua", added = 1 }} })
reopened.workspace:message("agent", "Saved another change.", {
	changes = {{ path = "Model.lua", added = 1 }}, recoveryId = nextRecoveryId, previewState = "ready" })
assert(reopened.workspace:edit("demo/playground/Controller.lua", "return { draft = true }"))
root.actions = root:workspaceActions()
t.expect(not root.actions["restoreChange_" .. nextRecoveryId](), "a draft blocks the next restore")
t.assertEqual(reopened.workspace:source("demo/playground/Controller.lua"), "return { draft = true }",
		"a failed restore keeps the editor draft")
local blockedStatus = require("apps.studio.helpers.Capsule").status({
	messages = reopened.workspace.messages, project = root.activeProject })
t.assertEqual(blockedStatus.title, "Something went wrong", "a blocked restore gives visible feedback")
reopened.workspace:undo()
root.reloadPreview = function() return nil, "Unknown view tag" end
root.actions = root:workspaceActions()
local restoreAfterPreviewError = root.actions["restoreChange_" .. nextRecoveryId]
t.expect(not restoreAfterPreviewError(), "preview failure is returned after source restore")
t.assertEqual(reopened.workspace.files["demo/playground/Model.lua"], seed["demo/playground/Model.lua"],
		"preview failure does not roll back or overwrite the restored source")
local previewFailure = require("apps.studio.helpers.Capsule").status({
	messages = reopened.workspace.messages, project = root.activeProject })
t.assertEqual(previewFailure.title, "Source restored", "the phone separates source success from preview failure")
t.expect(previewFailure.detail:find("Preview failed", 1, true), "the phone describes the failed preview outcome")

local Chat = require("apps.studio.controllers.ChatController")
local reopenedChat = Chat.new()
reopenedChat:attach(reopened, device, function() return true end, function() end, function() return {} end)
assert(reopenedChat:setMode("plan"))
reopenedChat.draft = "Plan the next improvement"
assert(reopenedChat:send())
t.expect(requests[3].payload.messages[2].content:find("Make a garden watering tracker", 1, true),
		"a plan after relaunch receives the persisted project context")
local offered = {}
for _, tool in ipairs(requests[3].payload.tools) do offered[tool["function"].name] = true end
t.expect(not offered.applyFiles and not offered.preview, "a reopened Plan mode remains read-only")
requests[3].callback({ choices = {{ message = { role = "assistant", content = "1. Add reminders." } }} })
t.expect(reopenedChat:approvePlan(), "the restored plan can explicitly transition to Build")
t.assertEqual(#requests, 3, "accepting a plan does not send an implementation request automatically")
t.expect(not offered.applyFiles, "the plan response itself did not receive Build tools")

os.exit(t.summary() and 0 or 1)
