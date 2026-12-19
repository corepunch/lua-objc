local t = require("TestKit")
local Model = require("data.model")
local Store = require("apps.studio.Store")
local Workspaces = require("apps.studio.Model")
local Session = require("apps.studio.services.Session")

local seed = {
	["demo/playground/init.lua"] = "return {}",
	["demo/playground/Model.lua"] = "return { count = 0 }",
	["demo/playground/Controller.lua"] = "return {}",
	["demo/playground/views/Window.etlua"] = '<Label text="Hello" />',
}
local files, conversation, recovery = nil, {}, { nextId = 1, items = {} }
local storage = {
	load = function() return files and { files = files, modelId = "openrouter/free" } end,
	save = function(value) files = value.files; return true end,
	conversation = { load = function() return conversation end, save = function(value) conversation = value; return true end },
	recovery = { load = function() return recovery end, save = function(value) recovery = value; return true end },
}
Model.bind(Store())
local session = Session.open(storage, seed, "PersistentChat")
local row = session.workspace
row:message("user", "Please change the counter. sk-or-v1abc123secret")
row:message("agent", "I can make that change.", { toolResponse = "private raw tool data", attachment = "private attachment" })
t.expect(not conversation[1].text:find("sk%-or%-v1abc123secret"), "stored human text redacts provider keys")
t.assertEqual(conversation[2].toolResponse, nil, "arbitrary raw provider details never enter chat storage")
t.assertEqual(conversation[2].attachment, nil, "attachments never enter chat storage")

local proposed = {}
for path, source in pairs(row.files) do proposed[path] = source end
proposed["demo/playground/Model.lua"] = "return { count = 1 }"
local changes = { { path = "Model.lua", added = 1, removed = 1, lines = { "+ secret source text" } } }
local ok, recoveryId = session:saveFiles(proposed, { changes = changes })
t.expect(ok and recoveryId, "an approved agent edit gets a stable recovery id")
row:message("agent", "Saved changes.", { changes = changes, recoveryId = recoveryId, previewError = "raw runtime detail" })
t.assertEqual(conversation[#conversation].changes[1].path, "Model.lua", "the saved card retains its human-readable changed file")
t.assertEqual(conversation[#conversation].changes[1].lines, nil, "source diff lines are not duplicated into chat storage")
t.assertEqual(conversation[#conversation].previewError, nil, "raw diagnostics are excluded from chat storage")
t.assertEqual(row.messages[#row.messages].previewError, "raw runtime detail", "preview diagnostics remain available in memory")

local unrelated = {}
for path, source in pairs(row.files) do unrelated[path] = source end
unrelated["demo/playground/Controller.lua"] = "return { later = true }"
t.expect(session:saveFiles(unrelated), "a later unrelated edit saves")

Model.bind(Store())
local reopened = Session.open(storage, seed, "PersistentChat")
t.assertEqual(#reopened.workspace.messages, 3, "reopening a project restores its conversation")
t.expect(reopened:context()[1].content:find("Please change", 1, true), "bounded model context includes prior user messages")
t.expect(not reopened:context()[1].content:find("sk%-or%-v1", 1), "bounded context uses redacted saved text")
t.expect(reopened.workspace:edit("demo/playground/Model.lua", "return { draft = true }"), "an unrelated editor draft can exist")
t.expect(not reopened:restoreChange(recoveryId), "card restore refuses to discard a draft")
t.assertEqual(reopened.workspace:source("demo/playground/Model.lua"), "return { draft = true }", "a blocked restore preserves the draft")
reopened.workspace:undo()
t.expect(reopened:restoreChange(recoveryId), "the matching change card restores after reopening")
t.assertEqual(reopened.workspace.messages[3].recoveryId, nil, "a restored card no longer offers the same action")
t.assertEqual(reopened.workspace.files["demo/playground/Model.lua"], "return { count = 0 }", "card restore reverses its own changed path")
t.assertEqual(reopened.workspace.files["demo/playground/Controller.lua"], "return { later = true }", "card restore preserves unrelated later files")
t.expect(not reopened:restoreChange(recoveryId), "a restored card cannot be applied twice")
t.expect(reopened:undo(), "the restore becomes the latest ordinary undo")
t.assertEqual(reopened.workspace.files["demo/playground/Model.lua"], "return { count = 1 }", "latest undo reverses the card restoration")

local newer = {}
for path, source in pairs(reopened.workspace.files) do newer[path] = source end
newer["demo/playground/Controller.lua"] = "return { assistant = true }"
local _, newerRecovery = reopened:saveFiles(newer, { changes = { { path = "Controller.lua", added = 1 } } })
local newest = {}
for path, source in pairs(reopened.workspace.files) do newest[path] = source end
newest["demo/playground/Controller.lua"] = "return { human = true }"
assert(reopened:saveFiles(newest))
Model.bind(Store())
local reopenedAgain = Session.open(storage, seed, "PersistentChat")
t.expect(not reopenedAgain:restoreChange(newerRecovery), "restoring an older card cannot overwrite a later edit to its file")
t.assertEqual(reopenedAgain.workspace.files["demo/playground/Controller.lua"], "return { human = true }", "a later same-file edit remains intact")

reopenedAgain:newConversation()
Model.bind(Store())
local cleared = Session.open(storage, seed, "PersistentChat")
t.assertEqual(#cleared.workspace.messages, 0, "new conversation clears persisted human history")
t.expect(not cleared:restoreChange(recoveryId), "clearing chat does not resurrect a consumed change card")

os.exit(t.summary() and 0 or 1)
