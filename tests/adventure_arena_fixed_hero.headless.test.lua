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
assert(model.setup.id == "arc" and model.moves == 0 and model.engine:characterSheet().profile == "Arc")
assert(SavedGames:find(id).setup.id == "arc")
for _, cmd in ipairs({"north", "take rescue strap", "tie strap to rails", "rescue passengers"}) do
	local ok, text = model:submit(cmd)
	assert(ok, text)
	if cmd == "rescue passengers" then
		assert(text:find("Karma +10", 1, true) and not text:find("d100", 1, true), text)
	end
end
SavedGames:record({gameId=id, seed=97, setup={id="bulwark",name="Starlight"},commands={"north"}})
assert(controller:show(id, false) and model.setup.id == "bulwark")
assert(model.engine:characterSheet().name == "Starlight")
local other = "books.last-door-of-battleworld"
assert(controller:show(other, true) and chooser.id == other and chooser.profiles == 3)
print("Meridian starts as Arc, rescues without a die when prepared, restores Bulwark, and preserves the other RPG chooser.")
