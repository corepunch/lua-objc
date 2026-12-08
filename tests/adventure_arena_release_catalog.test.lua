local t = require("TestKit")
local xml = require("ui.xml")
local catalog = require("apps.adventure-arena.Catalog")
local originals = require("apps.adventure-arena.OriginalCatalog")
local Adventures = require("apps.adventure-arena.models.Adventures")
local Store = require("apps.adventure-arena.Store")
local words = require("apps.adventure-arena.services.Words").load()

Store.new({ games = originals })
local featured = Adventures:featured()
t.assertEqual(#featured, 6, "all six featured stories ship in the Originals-only catalog")
for index, id in ipairs({
	"books.pocket-weather", "books.last-broadcast", "books.silent-vector",
	"books.wondertown", "books.limehouse-killings", "books.house-of-the-ebb",
}) do
	t.assertEqual(featured[index].id, id, "the release catalog preserves the featured order")
end
Store.new({ games = {} })
t.assertEqual(#Adventures:featured(), 0, "an empty catalog has no featured stories")

local function noop() end
for _, game in ipairs(catalog) do
	t.assertEqual(game.developmentStage, nil, game.title .. " carries no preview status")
	local cover = io.open(game.cover, "rb")
	t.expect(cover ~= nil, game.title .. " has a readable cover")
	if cover then cover:close() end

	local detail = xml.describeFile("apps/adventure-arena/views/pages/Detail.etlua", {
		game = game, related = {}, resources = words, actions = { play = noop },
	})
	xml.validateActions(detail)
	t.expect(detail.source:find('text="Released"', 1, true) ~= nil, game.title .. " shows its release year")
	t.expect(not detail.source:find('text="Alpha"', 1, true) and not detail.source:find('text="Beta"', 1, true),
		game.title .. " has no preview badge")
end

os.exit(t.summary() and 0 or 1)
