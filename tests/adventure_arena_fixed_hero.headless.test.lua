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
	assert(overview:find("clear of their net", 1, true) and overview:find("We need it steady", 1, true), overview)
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
local function hints(...)
	for index, clue in ipairs({...}) do
		local text = reply(index == 1 and "help" or "hint")
		assert(text:find(clue, 1, true), text)
		assert(not text:lower():find("tie strap", 1, true) and not text:lower():find("rescue passengers", 1, true), text)
	end
end
hints("tram swings away", "stayed still", "railing", "orange rescue strap")
assert(reply("help passengers"):find("lurches too wildly", 1, true))
assert(reply("take rope"):find("hook swings from each end", 1, true))
hints("two hooks", "cable swings", "bolted", "fixed railing")
assert(reply("use strap"):find("something fixed", 1, true))
local bareBridge = reply("look")
assert(not bareBridge:find("rescue strap", 1, true), bareBridge)
reply("drop rescue strap")
local withStrap = reply("look")
assert(withStrap:find("rescue strap", 1, true), withStrap)
assert(reply("hint"):find("tram swings away", 1, true))
reply("take rescue strap")
for _, command in ipairs({
	"clip strap to rail", "hook strap to tram", "attach strap to train", "fasten belt to railing",
	"connect line to rails", "secure tram with strap", "use strap on rail", "steady tram",
}) do
	local result = reply(command)
	assert(result:find("carriage stops swinging", 1, true) and result:find("One at a time", 1, true), result)
	assert(reply("untie strap"):find("tram swings again", 1, true))
end
reply("tie strap to rails")
hints("net is right beneath", "can catch", "reaches for your hand", "getting down")
assert(reply("down"):find("passengers are still aboard", 1, true))
local steadyBridge = reply("look")
assert(steadyBridge:find("strap holds the stranded tram steady", 1, true), steadyBridge)
assert(not steadyBridge:find("strap lies by the rail", 1, true), steadyBridge)
local rescue = reply("help the boy")
assert(rescue:find("yellow raincoat", 1, true) and rescue:find("way east", 1, true), rescue)
assert(not rescue:find("Karma", 1, true) and not rescue:find("Health", 1, true)
	and not rescue:find("d100", 1, true), rescue)
local rescuedBridge = reply("look")
assert(rescuedBridge:find("empty tram", 1, true) and not rescuedBridge:find("full of passengers", 1, true), rescuedBridge)
for _, command in ipairs({"rescue passengers", "save passengers", "pass passengers down", "evacuate people", "free passengers"}) do
	local result = reply(command)
	assert(result:find("already safe", 1, true), result)
end
local saved = model:snapshot()
assert(not saved.setup)
SavedGames:record(saved)
assert(controller:show(id, false) and model.roomTitle == "Meridian Bridge" and not model.setup)
assert(not chooser and not model.engine:requiresSetup())
local resumed, updatedScore = model:submit("score")
assert(resumed and updatedScore:find("Score: 5 of 100 points", 1, true), updatedScore)
assert(model:submit("east") and model.roomTitle == "Relay Station", model.roomTitle)
assert(reply("read console"):find("manual bypass lever", 1, true))
assert(reply("use console"):find("onto the bridge", 1, true))
assert(model.roomTitle == "Meridian Bridge")
reply("east")
assert(reply("examine wall"):find("sweep of the lamp", 1, true))
assert(reply("point lamp at wall"):find("lever is free", 1, true))
assert(reply("help"):find("Nothing stands", 1, true))
reply("pull lever")
reply("west")
assert(reply("west"):find("tide arcade", 1, true))
-- Both scenery nouns are forward references. Each must still invoke its own
-- native action after a session is reconstructed from command history.
SavedGames:record(model:snapshot())
assert(controller:show(id, false) and model.roomTitle == "Ferry Landing")
assert(reply("examine boat"):find("deck is a full step below", 1, true))
assert(reply("examine platform"):find("Water covers", 1, true))
local german
for _, book in ipairs(require("apps.adventure-arena.zilscript.books-de.Catalog")) do
	if book.id == "books-de.blackout-at-meridian" then german = book end
end
assert(model:start(assert(german)))
local function germanReply(command, fragment)
	local result = reply(command)
	assert(result:find(fragment, 1, true), command .. " → " .. result)
end
germanReply("rette die Fahrgäste", "schwingt zu wild")
germanReply("nimm den Rettungsgurt", "Haltestange")
germanReply("benutze den Gurt", "festen Halt")
germanReply("befestige den Gurt am Geländer", "Der Wagen steht still")
germanReply("hilf dem Jungen", "nach Osten")
germanReply("o", "Drohne")
germanReply("schau dir die Wand an", "schwenken")
germanReply("lenk die Drohne ab", "Lichtfleck")
germanReply("richte die Lampe auf die Wand", "Hebel ist frei")
germanReply("zieh am Hebel", "Fähranleger")
local other = "books.last-door-of-battleworld"
assert(controller:show(other, true) and chooser.id == other and chooser.profiles == 3)
print("Meridian starts without setup and restores the rescue score. Battleworld still offers a hero picker.")
