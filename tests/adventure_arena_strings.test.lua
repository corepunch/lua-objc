_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local APP = "apps/adventure-arena/"
local resources = xml.loadResources(APP .. "resources.xml")

local function files(command)
	local list = {}
	local pipe = assert(io.popen(command))
	for line in pipe:lines() do table.insert(list, line) end
	pipe:close()
	return list
end
local function read(path)
	local file = assert(io.open(path, "rb"))
	local text = file:read("a")
	file:close()
	return text
end

-- Every `@name` and `resources.name` a view or controller uses is declared,
-- and every string is used.
local used = {}
local sources = files("find " .. APP .. "views -name '*.etlua'")
for _, name in ipairs({ "Controller.lua", "Store.lua" }) do table.insert(sources, APP .. name) end
for _, folder in ipairs({ "models", "controllers", "pages", "helpers", "services", "flows" }) do
	for _, path in ipairs(files("find " .. APP .. folder .. " -name '*.lua'")) do table.insert(sources, path) end
end
for _, path in ipairs(sources) do
	local text = read(path)
	-- A template may declare numbers of its own in a <Resources> element.
	local own = {}
	for id in text:gmatch('<%u%l+ id="([%a_][%w_]*)" value=') do own[id] = true end
	for name in text:gmatch([=[["']@([%a_][%w_]*)["']]=]) do
		used[name] = true
		t.expect(resources[name] ~= nil or own[name], path .. " uses @" .. name .. " which is not declared")
	end
	for name in text:gmatch("%f[%w_]resources%(?%)?%.([%a_][%w_]*)") do
		if name ~= "xml" and name ~= "lua" then
			used[name] = true
			t.expect(resources[name] ~= nil, path .. " uses resources." .. name .. " which is not declared")
		end
	end
	-- Counted nouns: Plurals.format(strings, "moveCount", n) uses moveCount_<form>.
	for name in text:gmatch('Plurals%.format%([%w_.()]+, "(%a+)"') do
		for id in pairs(resources) do
			if id:find("^" .. name .. "_") then used[id] = true end
		end
	end
	for name in text:gmatch("strings%.([%a_][%w_]*)") do
		used[name] = true
		t.expect(resources[name] ~= nil, path .. " uses strings." .. name .. " which is not declared")
	end
	-- Names built from an id ("theme_" .. id) and ids a model holds (audienceKids).
	for name in text:gmatch("resources%['([%a_]+)_'") do
		for id in pairs(resources) do
			if id:find("^" .. name .. "_") then used[id] = true end
		end
	end
	-- The compact/detail size IDs are selected from a localized band at render time.
	for prefix in text:gmatch('"([%a_]+)_"%s*%.%.') do
		for id in pairs(resources) do
			if id:find("^" .. prefix .. "_") then used[id] = true end
		end
	end
	for name in text:gmatch('title = "([%a]+)"') do used[name] = true end
	for name in text:gmatch('detail = "([%a]+)"') do used[name] = true end
end
for id in pairs(resources) do t.expect(used[id], "the string " .. id .. " is used") end

-- No view says a word of its own: what a person reads is a resource.
local VISIBLE = { "text", "title", "label", "placeholder", "accessibilityLabel", "description" }
local ALLOWED = { Aa = true, ["Adventure Arena"] = true }
for _, path in ipairs(files("find " .. APP .. "views -name '*.etlua'")) do
	local text = read(path):gsub("<%%.-%%>", "\1")
	for _, attribute in ipairs(VISIBLE) do
		for value in text:gmatch("[%s]" .. attribute .. '="([^"]*)"') do
			local literal = value ~= "" and not value:find("^@[%a_][%w_]*$") and not value:find("\1", 1, true)
			t.expect(not literal or ALLOWED[value], path .. " hard-codes " .. attribute .. "=\"" .. value .. "\"")
		end
	end
end

os.exit(t.summary() and 0 or 1)
