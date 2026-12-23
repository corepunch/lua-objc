_G.__headless = true
local t = require("TestKit")
local Words = require("apps.adventure-arena.services.Words")
local Plurals = require("apps.adventure-arena.helpers.Plurals")

t.assertEqual(Words.language({ "fr-FR", "de-DE", "en-US" }), "de", "first supported language wins")
t.assertEqual(Words.language({ "en-GB", "de-DE" }), "en", "English remains preferred when first")
t.assertEqual(Words.language({ "fr-FR" }), "en", "unsupported languages use English")
for _, locale in ipairs({ "de-DE", "de-AT", "de-CH" }) do
	t.assertEqual(Words.language(locale), "de", locale .. " selects German")
end
t.assertEqual(Words.language({ "de-CH", "en-US" }), "de", "Swiss German wins over secondary English")
local english, german = Words.load("en"), Words.load("de")
t.assertEqual(english.discover, "Discover", "English resources remain available")
t.assertEqual(german.discover, "Entdecken", "German resources load")
t.assertEqual(german.privacyPolicyURL, english.privacyPolicyURL, "untranslated values inherit the base")
t.assertEqual(Plurals.format(german, "moveCount", 1), "1 Zug", "German singular")
t.assertEqual(Plurals.format(german, "moveCount", 2), "2 Züge", "German plural")
for id in pairs(english) do t.expect(german[id] ~= nil, "German resources include " .. id) end
local Onboarding = require("apps.adventure-arena.models.Onboarding")
local emptyCatalog = { genres = function() return {} end, all = function() return {} end }
local guide = Onboarding.new()
local guidePage = guide:presentation(emptyCatalog, german, "de").page
t.expect(guidePage.image == nil and guidePage.symbol ~= nil, "German guide does not show English screenshots")
guide.step = "worlds"
t.assertEqual(guide:presentation(emptyCatalog, german, "de").page.detail, german.emptyCatalog, "empty worlds explain the empty catalog")
guide.step = "ready"
local emptyPage = guide:presentation(emptyCatalog, german, "de").page
t.assertEqual(emptyPage.title, german.noAdventures, "empty library is not presented as ready to browse")
t.assertEqual(emptyPage.primary, "browse", "empty library remains navigable")
local ns = require("AppKit")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local SessionController = require("apps.adventure-arena.controllers.SessionController")
local Store = require("apps.adventure-arena.Store")
local Library = require("apps.adventure-arena.Library")
local Adventures = require("apps.adventure-arena.models.Adventures")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local Template = require("ui.template")
local xml = require("ui.xml")
t.assertEqual(Library.storyId("en", "sample"), "books.sample", "English stories use the English library")
t.assertEqual(Library.storyId("de", "sample"), "books-de.sample", "German stories use a separate path and save ID")
Store.new { language = "de-DE" }
local house = Adventures:find(Library.storyId("de", "house-of-the-ebb"))
local vector = Adventures:find(Library.storyId("de", "silent-vector"))
local limehouse = Adventures:find(Library.storyId("de", "limehouse-killings"))
local weather = Adventures:find(Library.storyId("de", "pocket-weather"))
local tomorrow = Adventures:find(Library.storyId("de", "borrowed-tomorrows"))
local sanitarium = Adventures:find(Library.storyId("de", "blackwood-horror"))
t.assertEqual(house and house.title, "Das Haus der Ebbe", "the reviewed German edition is in the German library")
t.assertEqual(vector and vector.title, "Der stille Vektor", "the German science-fiction edition is in the library")
t.assertEqual(limehouse and limehouse.title, "Die Morde von Limehouse", "the German detective edition is in the library")
t.assertEqual(weather and weather.title, "Das kleine Wetterbüro", "the German children's edition is in the library")
t.assertEqual(tomorrow and tomorrow.title, "Die Bibliothek der geliehenen Morgen", "the German fantasy edition is in the library")
t.assertEqual(sanitarium and sanitarium.title, "Sanatorium", "the German horror edition is in the library")
t.assertEqual(tomorrow and tomorrow.featuredOrder, nil, "the additional original is not one of the featured six")
t.assertEqual(Adventures:genreShelves()[1].title, "Mit Kindern lesen", "the German family shelf leads the genre shelves")
local previousRank = 0
for _, book in ipairs(Adventures:featured()) do
	t.expect(book.featuredOrder > previousRank, "featured books follow their editorial order")
	previousRank = book.featuredOrder
end
for _, book in ipairs(Adventures:all()) do
	t.expect(book.id:find("^books%-de%."), "German edition only includes German book entries")
	local cover = book.cover and io.open(book.cover, "rb")
	t.expect(cover ~= nil, "German cover is bundled for " .. book.title)
	if cover then cover:close() end
	local root = "apps/adventure-arena/zilscript/" .. book.id:gsub("%.", "/")
	local story = io.open(root .. "/" .. book.startFile, "rb")
	t.expect(story ~= nil, "German entry point exists for " .. book.title)
	if story then story:close() end
end
t.expect(Adventures:find(Library.storyId("de", "last-door-of-battleworld")) ~= nil,
	"the development catalog includes the localized fan adventure")
local catalogModule = "apps.adventure-arena.Catalog"
local developmentCatalog = package.loaded[catalogModule]
local releaseCatalog = require("apps.adventure-arena.OriginalCatalog")
package.loaded[catalogModule] = releaseCatalog
local localizedCatalog = Library.catalog("de")
local germanRelease = {}
for _, book in ipairs(localizedCatalog) do germanRelease[book.id] = book end
package.loaded[catalogModule] = developmentCatalog
local englishRelease = {}
for _, book in ipairs(releaseCatalog) do
	local slug = book.id:match("^books%.(.+)$")
	englishRelease[slug] = book
	local localized = germanRelease[Library.storyId("de", slug)]
	t.expect(localized ~= nil, "the release includes a German edition of " .. book.title)
	if localized then
		t.assertEqual(localized.featuredOrder, book.featuredOrder, localized.title .. " preserves its featured order")
	end
end
t.assertEqual(#localizedCatalog, #releaseCatalog, "the German and English releases have the same number of books")
t.expect(germanRelease[Library.storyId("de", "wondertown")].cover ~= englishRelease.wondertown.cover,
	"the Toymaker uses its German cover")
t.expect(germanRelease[Library.storyId("de", "bell-grew-leaves")].cover ~= englishRelease["bell-grew-leaves"].cover,
	"the Bell uses its German cover")
t.expect(germanRelease[Library.storyId("de", "blackwood-horror")] ~= nil, "the release includes German Sanatorium")
t.expect(germanRelease[Library.storyId("de", "blackout-at-meridian")] ~= nil, "the release includes German Meridian")
t.assertEqual(germanRelease[Library.storyId("de", "last-door-of-battleworld")], nil,
	"the release excludes fan adventures from the German catalog")
t.assertEqual(Adventures:find(Library.storyId("en", "pocket-weather")), nil, "German does not fall back to English books")
Store.new { language = "en-GB" }
t.expect(Adventures:find(Library.storyId("en", "pocket-weather")) ~= nil, "English loads the English catalog")
Store.new { games = { { id = "books-de.test", title = "Ärger auf der großen Straße", genre = "Krimi" } } }
t.assertEqual(#Adventures:search("ÄRGER GROẞEN"), 1, "search supports decomposed umlauts and uppercase sharp s")
t.assertEqual(#Adventures:search("STRAẞE ärger"), 1, "search folds German case in query and catalog")
local languageUsed
local speech = { recognizer = function(_, locale) languageUsed = locale; return {} end }
local game = { id = "books-de.test", title = "Buchtitel", description = "Eine Geschichte" }
Store.new { games = { game } }
SavedGames:record { gameId = game.id, commands = { "schau" }, moves = 1, score = 2, maxScore = 5 }
t.assertEqual(SavedGames:inProgress(german)[1].status, "Punktzahl 2 von 5 · 1 Zug", "German saves display localized progress")
SavedGames:remove(game.id)
local controller = SessionController.new {
	language = "de", resources = function() return german end, speech = speech,
	model = Session.new { engineFactory = function() return { start = function()
		return { resume = function() return "" end, exits = function() return {} end,
			roomName = function() return "Raum" end }, "Buchtitel\nEin Abenteuer\nAusgabe 1\n\nRaum\nDu trittst ein."
	end } end },
	push = function(_, data) return xml.renderFile("apps/adventure-arena/views/pages/Session.etlua", data, ns) end,
	back = function() end, ns = ns, renderTemplate = function() end,
	mountTemplate = function(host, name)
		return Template.new(host, "apps/adventure-arena/views/" .. name .. ".etlua", ns, function() return german end)
	end,
	presentSheet = function() end, dismissSheet = function() end,
	haptics = { impact = function() end, notification = function() end },
	after = function() end, reduceMotion = function() return true end,
}
t.expect(controller:show(game.id), "German reader opens")
t.assertEqual(controller.model:presentation().entries[1].kind, "banner", "the German edition line keeps its title page")
t.assertEqual(languageUsed, "de-DE", "dictation recognizes German commands")

local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")
local root = "apps/adventure-arena/zilscript/"
local fixture = { id = Library.storyId("de", "fixture"), title = "Parser-Test", startFile = "parser-german.zil" }
local entry = root .. "books-de/fixture/" .. fixture.startFile
local opened = {}
local openFile = io.open
local function readBundled(path)
	opened[path] = true
	local source = path == entry and root .. "tests/fixtures/parser-german/" .. fixture.startFile or path
	local file, err = openFile(source, "rb")
	if not file then return nil, err end
	local data = file:read("a")
	file:close()
	return data
end
local session = Session.new { engineFactory = function(book, seed)
	return ZILRuntime.new(book, readBundled, seed)
end }
t.expect(session:start(fixture), "the app runtime opens a German book from books-de")
t.expect(opened[entry] and opened[root .. "zork-de/main.zil"], "the app reads the German story and parser sources")
t.expect(not opened[root .. "zork/main.zil"], "the German book never loads the English parser")
local success, response = session:submit("NIMM DIE KISTE")
t.expect(success and response:find("Genommen", 1, true), "the app runtime accepts German commands")
local snapshot = session:snapshot()
t.expect(session:start(fixture, snapshot), "the German command history replays within its own edition")
t.assertEqual(session:snapshot().commands[1], "NIMM DIE KISTE", "replay preserves the recorded German command")
t.expect(session:start(house), "the registered German story opens in the app runtime")
t.assertEqual(session:presentation().entries[1].title, house.title, "the title page displays the German book title")
t.expect(session:submit("Norden"), "the registered German story accepts movement")
t.assertEqual(session:presentation().roomTitle, "Die Wartehalle", "the reader enters the localized room")
t.expect(session:start(sanitarium), "the German Sanatorium opens in the app runtime")
t.expect(session:presentation().roomTitle:find("Sanatorium", 1, true) ~= nil, "Sanatorium starts in a German room")
for _, edition in ipairs({
	{ slug = "bell-grew-leaves", room = "Glockenhof" },
	{ slug = "wondertown", room = "Werkstattboden" },
}) do
	local book = germanRelease[Library.storyId("de", edition.slug)]
	t.expect(session:start(book), book.title .. " opens through the app runtime")
	t.assertEqual(session:presentation().roomTitle, edition.room, book.title .. " starts in its German opening room")
end
t.expect(session:start(vector), "the German science-fiction edition opens in the app runtime")
t.assertEqual(session:presentation().roomTitle, "Schlafkoje", "the reader opens in the German room")
local reset, resetText = session:submit("Drücke Schalter")
t.expect(reset and resetText:find("Der Schutzschalter rastet ein", 1, true), "the German command resets the station breaker")
t.expect(session:start(limehouse), "the German detective edition opens in the app runtime")
local read, telegram = session:submit("Lies das Telegramm")
t.expect(read and telegram:find("Lady Ashworths Nachricht lautet", 1, true), "the German command reveals the opening clue")
t.expect(session:start(weather), "the German children's edition opens in the app runtime")
t.assertEqual(session:presentation().roomTitle, "Wetterpost", "the German children's edition opens at the weather post")
local hasCard, weatherCard = session:submit("Heb die Wetterkarte auf")
t.expect(hasCard and weatherCard:find("Du nimmst die Wetterkarte", 1, true)
	and weatherCard:find("Micas Siegel", 1, true), "the German pickup reveals the space for Mica's seal")
t.expect(session:start(tomorrow), "the German fantasy edition opens in the app runtime")
local openCabinet, opening = session:submit("Öffne den Ausleihschrank")
t.expect(openCabinet and opening:find("liegt ein einzelnes Morgenblatt", 1, true), "the German command uncovers tomorrow's page")
os.exit(t.summary() and 0 or 1)
