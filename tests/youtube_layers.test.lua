-- Video Browser's folders mean what AGENTS.md says they mean. Each rule is checked
-- on the source: a file that breaks one is named.
--
--   helpers/   pure: computes over the rows and values it is given. It never
--              reaches for the store, a model, a service or a file.
--   models/    one table of the store each (`Model:extend`), stored or
--              computed. No AppKit, no service, no page.
--   flows/, pages/   no AppKit: a route answers data and runs actions.
--              What they need of the world is `self.app`: no service, no
--              controller is required.
--   AppKit     only the root controller, controllers/ and services/.
local t = require("TestKit")

local ROOT = "apps/youtube/"

local function files(folder)
	local list = {}
	for path in io.popen("find " .. ROOT .. folder .. " -name '*.lua' 2>/dev/null"):lines() do table.insert(list, path) end
	table.sort(list)
	return list
end

-- The code of a file: its lines without comments.
local function code(path)
	local file = assert(io.open(path)); local text = file:read("*a"); file:close()
	local lines = {}
	for line in (text .. "\n"):gmatch("(.-)\n") do
		if not line:match("^%s*%-%-") then table.insert(lines, line) end
	end
	return table.concat(lines, "\n")
end

local function refuses(folder, patterns)
	local list = files(folder)
	t.expect(#list > 0, folder .. " has files")
	for _, path in ipairs(list) do
		local text = code(path)
		for what, pattern in pairs(patterns) do
			t.expect(not text:find(pattern), path .. " does not " .. what)
		end
	end
end

local APPKIT = {["require AppKit"] = 'require%("AppKit"%)', ["call ns"] = "%f[%w_]ns%.[%a_]"}

refuses("helpers", {
	["read the bound store"] = "Model%.db",
	["require the model layer"] = 'require%("data%.model"%)',
	["require a model"] = 'require%("apps%.youtube%.models%.',
	["require a service"] = 'require%("apps%.youtube%.services%.',
	["require a flow"] = 'require%("apps%.youtube%.flows%.',
	["require a page"] = 'require%("apps%.youtube%.pages%.',
	["require the store's seed"] = 'require%("apps%.youtube%.Store"%)',
	["open files"] = "%f[%w_]io%.[%a_]",
	["run commands"] = "os%.execute",
	["require AppKit"] = APPKIT["require AppKit"],
})

for _, path in ipairs(files("models")) do
	t.expect(code(path):find("Model:extend%(") ~= nil, path .. " is a table of the store (Model:extend)")
end
refuses("models", {
	["require a service"] = 'require%("apps%.youtube%.services%.',
	["require a flow"] = 'require%("apps%.youtube%.flows%.',
	["require a page"] = 'require%("apps%.youtube%.pages%.',
	["require a controller"] = 'require%("apps%.youtube%.controllers%.',
	["require AppKit"] = APPKIT["require AppKit"],
	["call ns"] = APPKIT["call ns"],
})

-- A route answers data and runs actions; what it needs of the world is
-- handed to it as `self.app`, so it runs over a mock.
local INJECTED = {
	["require a service"] = 'require%("apps%.youtube%.services%.',
	["require a controller"] = 'require%("apps%.youtube%.controllers%.',
	["read the bound store"] = "Model%.db",
}
for what, pattern in pairs(APPKIT) do INJECTED[what] = pattern end
refuses("pages", INJECTED)
refuses("flows", INJECTED)

-- The pages are the manifest's: every route it names exists, and nothing
-- under views/ lies outside its folders.
local Manifest = require("data.manifest")
local Routes = require("data.routes")
local manifest, routes = Manifest.load(ROOT .. "app.xml"), require("apps.youtube.routes")
for _, entry in ipairs(manifest.order) do
	t.expect(pcall(Routes.find, routes, entry), "page " .. entry.id .. " has a route with a view")
	local view = Routes.find(routes, entry).view
	local file = io.open(ROOT .. "views/" .. view .. ".etlua")
	t.expect(file ~= nil, "route " .. entry.route .. " draws an existing view, " .. view)
	if file then file:close() end
end
t.expect(manifest.backend and manifest.backend.project ~= nil, "the manifest names the app's own Appwrite project")
for path in io.popen("find " .. ROOT .. "views -maxdepth 1 -type f"):lines() do
	t.expect(false, path .. " is a loose file in views/")
end

-- Pages are independent: each has a folder in pages/ and views/pages/, and
-- takes nothing from another page's. What several share is a base route
-- (pages/*.lua), views/pages/shared/ or views/components/.
for _, path in ipairs(files("pages")) do
	local folder = path:match("/pages/([^/]+)/[^/]+$")
	for other in code(path):gmatch('"apps%.youtube%.pages%.([%w_]+)%.') do
		t.expect(folder == other, path .. " does not require the page " .. other)
	end
	for other in code(path):gmatch('"pages/([%w_]+)/') do
		t.expect(other == folder or other == "shared", path .. " does not draw a view of the page " .. other)
	end
end
for path in io.popen("find " .. ROOT .. "views -name '*.etlua'"):lines() do
	local file = assert(io.open(path)); local text = file:read("*a"); file:close()
	local folder = path:match("/views/pages/([^/]+)/")
	t.expect(not path:match("/views/pages/[^/]+$"), path .. " is in its page's folder")
	for other in text:gmatch('partial%("%.%./([%w_]+)/') do
		t.expect(not folder or other == "shared", path .. " does not include the page " .. other)
	end
	t.expect(path:match("/shared/SearchToolbar%.etlua$") or path:match("/components/ToolbarSearch%.etlua$") or not text:find("<SearchField"),
		path .. " leaves the search field to the toolbar")
end

-- An interest is saved by the name the catalog files a video under: the
-- server's categories (backend/categories.json) and the app's interests
-- (resources.xml) are the same words.
local ns = require("AppKit")
local xml = require("ui.xml")
local file = assert(io.open(ROOT .. "backend/categories.json"))
local categories = ns.json_parse(file:read("*a"))
file:close()
local names = {}
for _, name in pairs(categories) do names[name] = true end
local resources = xml.loadResources(ROOT .. "resources.xml")
for _, id in ipairs({"interestNews", "interestMusic", "interestGaming", "interestEducation", "interestScience", "interestFilm"}) do
	t.expect(names[resources[id]], "interest " .. tostring(resources[id]) .. " is a category of the catalog")
end

-- Every category has a page to fill: its own slug
-- and a few channels, each asked once.
local Categories = require("apps.youtube.helpers.Categories")
t.expect(#Categories > 20, "there are more than twenty categories")
local seen = {}
for _, category in ipairs(Categories) do
	t.expect(Categories.find(category.slug) == category, category.slug .. " has a slug of its own")
	t.expect(#category.channels > 0 and #category.channels <= 4, category.slug .. " asks a few channels")
	for _, channel in ipairs(category.channels) do
		t.expect(#channel == 24 and channel:find("^UC[%w_%-]+$") and not seen[channel], "channel " .. channel .. " is in one category")
		seen[channel] = true
	end
end

os.exit(t.summary() and 0 or 1)
