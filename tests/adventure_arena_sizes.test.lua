local t = require("TestKit")
local app = "apps/adventure-arena"
local root = app .. "/zilscript"
package.path = root .. "/?.lua;" .. package.path
local StorySizes = dofile(app .. "/tools/story_sizes.lua")
local Library = require("apps.adventure-arena.Library")
local OriginalCatalog = require("apps.adventure-arena.OriginalCatalog")
local AdventureSize = require("apps.adventure-arena.helpers.AdventureSize")

t.assertEqual(#OriginalCatalog, 13, "the shipped original catalog has 13 adventures")
local catalogs = {
	{ language = "en", games = Library.catalog("en") },
	{ language = "de", games = Library.catalog("de") },
}
local englishCounts = {}
for _, game in ipairs(catalogs[1].games) do
	local scope, slug = game.id:match("^(%w+)%.(.+)$")
	assert((scope == "books" or scope == "infocom") and slug, "unexpected catalog id " .. game.id)
	local directory = scope .. "/" .. slug
	local size = StorySizes.measure(root, directory, game.startFile, game.id)
	t.assertEqual(game.roomCount, size.rooms, game.id .. " has checked room metadata")
	t.assertEqual(game.roomSizeBand, AdventureSize.band(size.rooms), game.id .. " has its correct size band")
	if scope == "books" then englishCounts[slug] = game.roomCount end
end
t.assertEqual(#catalogs[2].games, 14, "the German catalog localizes all shipped books")
for _, game in ipairs(catalogs[2].games) do
	local slug = assert(game.id:match("^books%-de%.(.+)$"), game.id)
	local size = StorySizes.measure(root, "books-de/" .. slug, game.startFile, "books." .. slug)
	t.assertEqual(game.roomCount, size.rooms, game.id .. " matches checked German room inventory")
	t.assertEqual(game.roomCount, englishCounts[slug], game.id .. " matches its English room count")
	t.assertEqual(game.roomSizeBand, AdventureSize.band(size.rooms), game.id .. " has its correct size band")
end

local catalogKey = "apps.adventure-arena.Catalog"
local previousCatalog = package.loaded[catalogKey]
package.loaded[catalogKey] = OriginalCatalog
local releaseCatalogs = {
	{ language = "en", games = Library.catalog("en") },
	{ language = "de", games = Library.catalog("de") },
}
package.loaded[catalogKey] = previousCatalog
t.assertEqual(#releaseCatalogs[1].games, 13, "release English catalog uses the original titles")
t.assertEqual(#releaseCatalogs[2].games, 13, "release German catalog uses the localized originals")
local releaseEnglishCounts = {}
for _, game in ipairs(releaseCatalogs[1].games) do
	local slug = assert(game.id:match("^books%.(.+)$"), game.id)
	assert(game.roomCount == englishCounts[slug], game.id .. ": release size metadata matches the checked source")
	releaseEnglishCounts[slug] = game.roomCount
end
for _, game in ipairs(releaseCatalogs[2].games) do
	local slug = assert(game.id:match("^books%-de%.(.+)$"), game.id)
	t.assertEqual(game.roomCount, releaseEnglishCounts[slug], game.id .. " retains its release room metadata")
end

local englishSizeWords = {
	adventureSize_quick_detail = "Quick adventure · %d rooms",
	adventureSize_medium_detail = "Medium adventure · %d rooms",
	adventureSize_large_detail = "Large adventure · %d rooms",
}
local germanSizeWords = {
	adventureSize_quick_detail = "Kurzes Abenteuer · %d Räume",
	adventureSize_medium_detail = "Mittleres Abenteuer · %d Räume",
	adventureSize_large_detail = "Großes Abenteuer · %d Räume",
}
t.assertEqual(AdventureSize.band(12), "quick")
t.assertEqual(AdventureSize.band(13), "medium")
t.assertEqual(AdventureSize.band(20), "medium")
t.assertEqual(AdventureSize.band(21), "large")
t.assertEqual(AdventureSize.detailLabel(7, englishSizeWords), "Quick adventure · 7 rooms")
t.assertEqual(AdventureSize.detailLabel(7, germanSizeWords), "Kurzes Abenteuer · 7 Räume")

local meridian = StorySizes.measure(root, "books/blackout-at-meridian",
	"blackout-at-meridian.zil", "books.blackout-at-meridian")
t.assertEqual(meridian.rooms, 27, "the compact city retains its playable room inventory")
t.assertEqual(meridian.setup, 0)
t.assertEqual(meridian.objects, 77, "one canonical tram serves all the city viewpoints")
t.assertEqual(meridian.takeable, 10, "portable rescue and district tools remain counted")

local battleworld = StorySizes.measure(root, "books/last-door-of-battleworld",
	"last-door-of-battleworld.zil", "books.last-door-of-battleworld")
t.assertEqual(battleworld.rooms, 25, "the compact map retains its playable route")
t.assertEqual(battleworld.setup, 1, "the Signal Desk is setup only")
t.assertEqual(battleworld.objects, 45, "the compact encounter and district objects are counted")
t.assertEqual(battleworld.takeable, 3, "portable tools are counted without TRYTAKEBIT scenery")

local zork = StorySizes.measure(root, "infocom/zork1", "zork1.zil", "infocom.zork1")
t.assertEqual(zork.rooms, 110, "Zork I matches the reference size")
t.assertEqual(zork.takeable, 60, "Zork I source includes alternate item states")

local zork3 = StorySizes.measure(root, "infocom/zork3", "zork3.zil", "infocom.zork3")
t.assertEqual(zork3.rooms, 89, "uppercase historical imports resolve without counting unused files")

os.exit(t.summary() and 0 or 1)
