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
local CharacterSheet = require("apps.adventure-arena.services.CharacterSheet")
local Portrait = require("apps.adventure-arena.services.Portrait")
local views = "apps/adventure-arena/views/"
local function contains(source, text) return source:find(text, 1, true) ~= nil end

Store.new()
local words = Words.load()
local model = Session.new { engineFactory = function(game, seed)
	return ZILRuntime.new(game, nil, seed)
end, newSeed = function() return 97 end }
local id = "books.blackout-at-meridian"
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
-- Run the real controller open action, with native mounting replaced by
-- the same XML description/action validation that the native mount uses.
controller.openReader = function() return true end
t.expect(controller:show(id, true), "Meridian opens the reader straight away")
t.expect(not data, "no profile sheet is mounted for a fresh Meridian session")
t.assertEqual(model.setup.id, "arc")
t.assertEqual(model.moves, 0)
t.expect(not model.engine:requiresSetup(), "Arc starts the actual story")
t.assertEqual(SavedGames:find(id).setup.id, "arc", "the correct hero is in the initial autosave")
SavedGames:remove(id)
model:reset()
local game = Adventures:find(id)
local function showGenericPicker()
	return controller:showCharacterSetup(game, assert(model:prepare(game)))
end
t.expect(showGenericPicker(), "the generic chooser remains available for RPG books")
t.assertEqual(#data.profiles, 3)
t.assertEqual(data.hero, data.profiles[1], "preview the default preset immediately")
t.expect(contains(sheet, "title=\"@heroContinue\""), "one Continue action confirms the selection")
for _, profile in ipairs(data.profiles) do
	t.expect(contains(content, profile.portrait), "each card shows its color portrait")
	t.expect(contains(content, profile.summary), "every card exposes its description to accessibility")
	local file = assert(io.open(profile.portrait, "rb"))
	local header = assert(file:read(26))
	file:close()
	t.assertEqual(header:sub(1, 8), "\137PNG\r\n\26\n")
	t.assertEqual(header:byte(26), 2, "selection art stores RGB")
	t.assertEqual(Portrait.dataURI(profile.portrait), nil, "the print service cannot embed selection art")
end
t.expect(not model.engine and not SavedGames:find(id), "opening a preview does not run GO or save")
local first = data.hero
actions.pick_2()
t.assertEqual(data.hero, data.profiles[2])
t.expect(data.hero.rows[1].value ~= first.rows[1].value, "browsing compares different preset values")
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
-- Verify both the preview and live sheet originate in the story rules.
t.expect(actions.confirm(), "confirm starts the highlighted preset")
t.assertEqual(SavedGames:find(id).setup.id, selected.id)
t.assertEqual(SavedGames:find(id).setup.name, selected.title)
t.assertEqual(model.moves, 0)
local sheetData = model.engine:characterSheet()
t.assertEqual(sheetData.name, selected.title)
t.assertEqual(sheetData.portrait, Portrait.reference("books/blackout-at-meridian", selected.id))
local file = assert(io.open(sheetData.portrait, "rb"))
local header = assert(file:read(26))
file:close()
t.assertEqual(header:byte(25), 1, "print art stores only black and white")
t.assertEqual(header:byte(26), 0, "print art stores grayscale samples")
t.expect(contains(CharacterSheet.document(sheetData), "src=\"data:image/png;base64,"),
	"the print document embeds the ink portrait")
for i, row in ipairs(selected.rows) do
	t.assertEqual(row.label, sheetData.rows[i].label)
	t.assertEqual(row.value, sheetData.rows[i].value)
	t.assertEqual(row.maximum, sheetData.rows[i].maximum)
	if row.group then t.assertEqual(row.group, sheetData.rows[i].group) end
	if row.rankLabel then t.assertEqual(row.rankLabel, sheetData.rows[i].rankLabel) end
end

t.expect(controller:show(id, false), "an existing Lens autosave still opens directly")
t.assertEqual(model.setup.id, "lens", "the new-game default never overrides a saved hero")
local unnamed = model:snapshot()
unnamed.setup.name = nil
t.expect(model:start(Adventures:find(id), unnamed), "resume without a custom name")
t.assertEqual(model.engine:characterSheet().name, selected.title, "the sheet uses the stock name")

os.exit(t.summary() and 0 or 1)
