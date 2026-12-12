_G.__headless = true

local t = require("TestKit")
local Adventures = require("apps.adventure-arena.models.Adventures")
local Store = require("apps.adventure-arena.Store")
Store.new()
local catalog = Adventures
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")
local originalOpen, originalPath, originalZilPath = io.open, package.path, package.zilpath
local reads = 0
local function readFile(path)
	reads = reads + 1
	local file, err = originalOpen(path, "r")
	if not file then return nil, err end
	local body = file:read("*a")
	file:close()
	return body
end

local ok, session = pcall(function() return ZILRuntime.new(catalog:find("books.wondertown"), readFile) end)
t.expect(ok, "ZIL runtime loads the bundled Wondertown source")
t.expect(reads > 0, "runtime uses the injected file reader without a UI platform")
if ok then
	local started, engine, opening = pcall(function()
		return session:start()
	end)
	t.expect(started, "ZIL runtime starts a game coroutine")
	if started then
		t.expect(tostring(opening):find("The brass key hook is empty", 1, true) ~= nil,
			"Wondertown opening text reaches the Lua UI")
		local progress = engine:progress()
		t.assertEqual(progress.score, 0, "runtime reports the game's starting score")
		t.assertEqual(progress.moves, 0, "runtime reports the game's starting move count")
		t.expect(type(progress.maxScore) == "number" and progress.maxScore >= progress.score,
			"runtime reports the game's maximum score")
		local roomName = engine:roomName()
		t.assertEqual(engine.roomIcon, nil, "runtime exposes no room artwork API")
		t.expect(type(roomName) == "string" and roomName:lower():find("workshop", 1, true) ~= nil,
			"runtime reports the current room name: " .. tostring(roomName))
		local exits = engine:exits()
		t.expect(type(exits) == "table" and #exits > 0,
			"runtime exposes current room exits for the compass")
		local resumed, response = pcall(function() return engine:resume("look") end)
		t.expect(resumed and type(response) == "string", "typed commands reach the runtime")
		t.expect(engine:progress().moves > 0, "runtime progress advances after a typed command")
		for _, command in ipairs({ "choices", "choice-select:123", "room-name?:xyz",
				"room-exits", "room-items", "inventory-items" }) do
			local reply = engine:resume(command)
			t.expect(type(reply) == "string" and reply:find("%S"),
				"typed " .. command .. " is story input, not a private reader query")
		end
		t.expect(#engine:exits() > 0 and #engine:items() > 0, "private reader queries still return structured data")
	end
end

t.assertEqual(io.open, originalOpen, "runtime restores host file IO")
t.assertEqual(package.path, originalPath, "runtime restores Lua import paths")
t.assertEqual(package.zilpath, originalZilPath, "runtime restores ZIL import paths")
t.assertThrows(function()
	ZILRuntime.new(catalog:find("books.wondertown"), function() error("fixture read failure") end)
end, "stream read failures propagate")
t.assertEqual(io.open, originalOpen, "failed streamed load restores file IO")
t.assertEqual(package.path, originalPath, "failed streamed load restores Lua paths")
t.assertEqual(package.zilpath, originalZilPath, "failed streamed load restores ZIL paths")

os.exit(t.summary() and 0 or 1)
