_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local Root = require("apps.studio.Controller")
local root = Root.new({ns = require("AppKit")})
root.openProject = function(_, id) return id end
for _, layout in ipairs({"layouts/PhoneProjects", "sections/Workspace"}) do
	root.projects, root.status = {}, "Offline"
	local path = "apps/studio/views/" .. layout .. ".etlua"
	local empty = xml.describeFile(path, root:workspaceData()).source
	t.expect(empty:find('text="Luapp"', 1, true), "Luapp name appears on the welcome screen")
	t.expect(empty:find("first project", 1, true) and empty:find("Offline"), "empty state and status")
	for i = 1, 5 do table.insert(root.projects, {id=i, title=string.rep("A & B ", 20) .. i}) end
	root.actions = root:workspaceActions()
	local data = root:workspaceData()
	local source = xml.describeFile(path, data).source
	t.expect(source:find('stackedWidth="500"',1,true) and source:find('lines="2"',1,true), "compact layout and multiline titles")
	for _, action in ipairs({"newProject","showSettings","openProject_1","openProject_2","openProject_3","openProject_4","openProject_5"}) do
		local _, count = source:gsub('action="' .. action .. '"', "")
		t.assertEqual(count, 1)
	end
	for i = 1, 5 do t.assertEqual(data.actions["openProject_" .. i](), i) end
end
root.sky = {skyWash={}, skyGlow={}}
root.workspace = {update=function() return nil, {} end}
root:render()
t.expect(root.sky.skyWash.hidden and root.sky.skyGlow.hidden, "neutral welcome")
root.workspaceData = function() return {} end
root:render()
t.expect(not root.sky.skyWash.hidden and not root.sky.skyGlow.hidden, "editor sky restored")
os.exit(t.summary() and 0 or 1)
