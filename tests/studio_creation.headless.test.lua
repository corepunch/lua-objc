_G.__headless = true
local t = require("TestKit")
local Root = require("apps.studio.Controller")

local createCalls, sendCalls = {}, 0
local root = Root.new({catalog = {
	createFromPrompt = function(_, title, prompt)
		table.insert(createCalls, {title = title, prompt = prompt})
		return {id = "PromptGarden", workspace = {versions = {close = function() end}}}
	end,
	list = function() return {} end,
}})
root.chat = {draft = "", model = require("apps.studio.helpers.Chat"), send = function() sendCalls = sendCalls + 1 end}
root.openProject = function() return true end
root.showLatestTurn = function() end
root.promptDraft, root.projectNameDraft = "Make a garden watering tracker", "Garden Notes"
assert(root:createFromPrompt())
t.assertEqual(createCalls[1].title, "Garden Notes", "the entered project name is used")
t.assertEqual(createCalls[1].prompt, "Make a garden watering tracker", "creation receives the complete prompt")
t.assertEqual(root.chat.draft, "Make a garden watering tracker", "the prompt remains in the editor composer for review")
t.assertEqual(sendCalls, 0, "creating a prompt project does not send anything")
t.assertEqual(root.promptDraft, "", "the launch screen clears after successful project creation")

root.promptDraft = "  "
local created, err = root:createFromPrompt()
t.expect(not created and err:find("Describe", 1, true), "empty prompts are rejected")
t.assertEqual(#createCalls, 1, "invalid prompts do not create a workspace")

root.model = nil
root.actions = root:workspaceActions()
local data = root:workspaceData()
t.expect(data.empty and data.actions.createFromPrompt, "the empty workspace wires the prompt creation action")
t.assertEqual(data.promptDraft, "  ", "the empty workspace retains text while it is being edited")

root.activeProject = {id = "PromptGarden"}
root.chat.draft = "Keep this unsent prompt"
root.versions = {close = function() end}
root.preview = {close = function() end}
root:returnToProjects()
t.assertEqual(root.drafts.PromptGarden, "Keep this unsent prompt", "returning to All Projects retains the project's unsent draft")
t.assertEqual(root.chat.draft, "", "each newly opened conversation has its own draft state")
os.exit(t.summary() and 0 or 1)
