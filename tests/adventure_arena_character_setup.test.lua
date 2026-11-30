_G.__headless = true

local t = require("TestKit")
local xml = require("ui.xml")
local ns = require("AppKit")
local bridge = require("AppKitNative")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Controller = require("apps.adventure-arena.controllers.SessionController")
local Store = require("apps.adventure-arena.Store")
local Adventures = require("apps.adventure-arena.models.Adventures")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local Words = require("apps.adventure-arena.services.Words")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")
local views = "apps/adventure-arena/views/"
local function contains(source, text) return source:find(text, 1, true) ~= nil end

Store.new()
local words = Words.load()
local model = Session.new { engineFactory = function(game, seed)
	return ZILRuntime.new(game, nil, seed)
end, newSeed = function() return 97 end }
local id = "books.last-door-of-battleworld"
local actions, data, content, sheet, disposed, dismissed
local function describe(template, values)
	values.resources = words
	local description = xml.describeFile(views .. template .. ".etlua", values)
	xml.validateActions(description)
	return description.source
end
local controller = Controller.new {
	model = model, resources = function() return words end, ns = {},
	push = function(_, details) error(details.message) end, back = function() end,
	renderTemplate = function(template, values)
		actions, sheet = values.actions, describe(template, values)
		return {}, { characterSetup = {} }
	end,
	mountTemplate = function()
		return {
			update = function(_, values)
				data = values
				content = describe("sections/CharacterSetup", values)
			end,
			dispose = function() disposed = true end,
		}
	end,
	presentSheet = function(view) return view end,
	dismissSheet = function() dismissed = true end,
}
-- Verify the shared picker against a book that actually offers a roster.
controller.openReader = function() return true end
local function showGenericPicker()
	return controller:show(id, true)
end
t.expect(showGenericPicker(), "the generic chooser remains available for RPG books")
t.assertEqual(#data.profiles, 3)
t.assertEqual(data.hero, data.profiles[1], "preview the default preset immediately")
t.expect(contains(sheet, "title=\"@heroContinue\""), "one Continue action confirms the selection")
local cards = xml.parse(content)[1].children[1].children[1].children
for index, profile in ipairs(data.profiles) do
	t.expect(contains(content, profile.portrait), "each card shows its portrait")
	t.expect(contains(cards[index].attrs.accessibilityLabel, profile.summary), "every card exposes its description to accessibility")
	local file = assert(io.open(profile.portrait, "rb"))
	local header = assert(file:read(26))
	file:close()
	t.assertEqual(header:sub(1, 8), "\137PNG\r\n\26\n")
	t.assertEqual(header:byte(26), 2, "selection art stores RGB")
end
t.expect(not model.engine and not SavedGames:find(id), "opening a preview does not run GO or save")
local first = data.hero
actions.pick_2()
t.assertEqual(data.hero, data.profiles[2])
t.expect(data.hero.summary ~= first.summary, "browsing shows a different hero description")
t.expect(contains(content, words.heroSelected .. ". " .. data.hero.title), "selection follows the tapped card")

local layoutData = {
	profiles = { first, data.hero, { title = string.rep("W", 64), summary = "A hero without artwork." } },
	hero = data.hero, resources = words, actions = actions,
}
local picker, refs = xml.renderFile(views .. "sections/CharacterSetup.etlua", layoutData, ns)
for _, width in ipairs({ 620, 350, 780 }) do
	picker.size = ns.Size(width, 470)
	picker:layout(width)
	local cardSize = refs.heroCard_1.size
	t.expect(cardSize.height > cardSize.width, "the card reserves a tall art area")
	for i = 1, 3 do
		t.assertSize(refs["select_" .. i], cardSize.width, cardSize.height,
			"each hit area keeps the same card size with long names or missing artwork")
		t.assertSize(refs["heroArt_" .. i], refs.heroArt_1.size.width, refs.heroArt_1.size.height,
			"each art viewport shares the same dimensions, including the placeholder")
	end
	t.assertEqual(refs.heroCards.size.width, width, "the native scroll viewport follows the sheet width")
	t.assertEqual(refs.heroSummary.text, data.hero.summary, "the selected description is shown in full")
end

t.expect(refs.heroName == nil, "the picker asks only for a preset")
bridge._invokeAction(refs.select_1)
t.assertEqual(data.hero, first, "the native card button selects its hero")
t.expect(actions.cancel() and disposed and dismissed, "cancel cleans up the preview")
t.expect(not actions.confirm() and not model.engine and not SavedGames:find(id), "stale actions cannot start a cancelled setup")
t.expect(showGenericPicker())
actions.pick_3()
local selected = data.hero
-- Confirmation records the chosen roster entry and starts the story.
t.expect(actions.confirm(), "confirm starts the highlighted preset")
t.assertEqual(SavedGames:find(id).setup.id, selected.id)
t.assertEqual(SavedGames:find(id).setup.name, selected.title)
t.assertEqual(model.moves, 0)
t.expect(controller:show(id, false), "an existing Battleworld autosave still opens directly")
t.assertEqual(model.setup.id, selected.id, "an existing save retains the confirmed hero")
local unnamed = model:snapshot()
unnamed.setup.name = nil
t.expect(model:start(Adventures:find(id), unnamed), "resume without a custom name")
t.assertEqual(model.roomTitle, "The Heroes' Plain", "the preset starts the same world without a custom name")

os.exit(t.summary() and 0 or 1)
