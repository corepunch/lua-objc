_G.__headless = true
local Controller = require("apps.adventure-arena.controllers.SessionController")
local Store = require("apps.adventure-arena.Store")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")

Store.new()
local open = io.open
local function streamed(path)
	local file, err = open(path, "rb")
	if not file then return nil, err end
	local text = file:read("a")
	file:close()
	return text
end
local model = Session.new {
	engineFactory = function(game, seed) return ZILRuntime.new(game, streamed, seed) end,
	newSeed = function() return 97 end,
}
local function unexpected() error("unexpected native setup call") end
local controller = Controller.new {
	model = model, resources = function() return {} end, ns = {},
	push = function(_, props) error(props.message) end, back = unexpected,
	renderTemplate = unexpected, mountTemplate = unexpected,
	presentSheet = unexpected, dismissSheet = unexpected,
}
local opened, chooser
controller.openReader = function(_, game) opened = game.id; return true end
controller.showCharacterSetup = function(_, game, prepared)
	chooser = { id = game.id, profiles = #prepared.profiles }
	return true
end
local id = "books.blackout-at-meridian"
assert(controller:show(id, true) and opened == id and not chooser)
assert(not model.setup and model.moves == 0 and model.roomTitle == "Dispatch")
assert(not model.engine:requiresSetup() and not SavedGames:find(id))
local ok, status = model:submit("diagnose")
assert(ok and status:find("Health 90 of 90, Karma 50", 1, true), status)
assert(model.moves == 0, "examining status doesn't advance the world")
for _, cmd in ipairs({"north", "take rescue strap", "tie strap to rails", "rescue passengers"}) do
	local ok, text = model:submit(cmd)
	assert(ok, text)
	if cmd == "rescue passengers" then
		assert(text:find("yellow raincoat", 1, true) and text:find("way east", 1, true), text)
		assert(not text:find("Karma", 1, true) and not text:find("Health", 1, true)
			and not text:find("d100", 1, true), text)
	end
end
local saved = model:snapshot()
assert(not saved.setup)
SavedGames:record(saved)
assert(controller:show(id, false) and model.roomTitle == "Meridian Bridge" and not model.setup)
assert(not chooser and not model.engine:requiresSetup())
local resumed, updatedStatus = model:submit("diagnose")
assert(resumed and updatedStatus:find("Health 90 of 90, Karma 60", 1, true), updatedStatus)
assert(model:submit("east") and model.roomTitle == "Relay Station", model.roomTitle)
local other = "books.last-door-of-battleworld"
assert(controller:show(other, true) and chooser.id == other and chooser.profiles == 3)
print("Meridian starts as an anonymous hero, resumes a rescue without setup, and preserves the other RPG chooser.")
