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
assert(not model.setup and model.moves == 0 and model.roomTitle == "Meridian Bridge")
assert(not model.engine:requiresSetup() and not SavedGames:find(id))
local ok, score = model:submit("score")
assert(ok and score:find("Score: 0 of 100 points", 1, true), score)
assert(model.moves == 0, "checking the score doesn't advance the world")
local function reply(command)
	local ok, text = model:submit(command)
	assert(ok, text)
	return text
end
local passages = table.concat(model.scene.paragraphs, "\n")
local bridge = reply("look")
for _, overview in ipairs({passages, bridge}) do
	assert(overview:find("tram full of passengers", 1, true), overview)
	assert(overview:find("orange rescue strap", 1, true), overview)
	assert(overview:find("the relay station to the east", 1, true), overview)
	assert(not overview:find("\nExits", 1, true) and not overview:find("Faces crowd", 1, true), overview)
	assert(not overview:find("a hook at each end", 1, true), overview)
end
assert(reply("west"):find("river stair opens when the relay is safe", 1, true))
assert(reply("down"):find("lower stair is unsafe while the tram swings overhead", 1, true))
local tram = reply("examine tram")
assert(tram:find("Faces press against the upper end", 1, true), tram)
local strap = reply("examine orange rescue strap")
assert(strap:find("a hook at each end", 1, true), strap)
reply("take rescue strap")
local bareBridge = reply("look")
assert(not bareBridge:find("rescue strap", 1, true), bareBridge)
reply("drop rescue strap")
local withStrap = reply("look")
assert(withStrap:find("rescue strap", 1, true), withStrap)
reply("take rescue strap")
reply("tie strap to rails")
local steadyBridge = reply("look")
assert(steadyBridge:find("strap holds the stranded tram steady", 1, true), steadyBridge)
assert(not steadyBridge:find("strap lies by the rail", 1, true), steadyBridge)
local rescue = reply("rescue passengers")
assert(rescue:find("yellow raincoat", 1, true) and rescue:find("way east", 1, true), rescue)
assert(not rescue:find("Karma", 1, true) and not rescue:find("Health", 1, true)
	and not rescue:find("d100", 1, true), rescue)
local rescuedBridge = reply("look")
assert(rescuedBridge:find("empty tram", 1, true) and not rescuedBridge:find("full of passengers", 1, true), rescuedBridge)
local saved = model:snapshot()
assert(not saved.setup)
SavedGames:record(saved)
assert(controller:show(id, false) and model.roomTitle == "Meridian Bridge" and not model.setup)
assert(not chooser and not model.engine:requiresSetup())
local resumed, updatedScore = model:submit("score")
assert(resumed and updatedScore:find("Score: 5 of 100 points", 1, true), updatedScore)
assert(model:submit("east") and model.roomTitle == "Relay Station", model.roomTitle)
local other = "books.last-door-of-battleworld"
assert(controller:show(other, true) and chooser.id == other and chooser.profiles == 3)
print("Meridian starts without setup and restores the rescue score. Battleworld still offers a hero picker.")
