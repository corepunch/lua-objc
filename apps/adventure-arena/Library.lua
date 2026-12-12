local ENGLISH_BOOKS <const> = "books"
local GERMAN_BOOKS <const> = "books-de"
local AdventureSize = require("apps.adventure-arena.helpers.AdventureSize")

local Library = {}

function Library.storyId(language, slug)
	local directory = language == "de" and GERMAN_BOOKS or ENGLISH_BOOKS
	return directory .. "." .. slug
end

function Library.catalog(language)
	local source = require("apps.adventure-arena.Catalog")
	local function decorated(game, roomCount)
		local copy = {}
		for key, value in pairs(game) do copy[key] = value end
		copy.roomCount = roomCount
		copy.roomSizeBand = AdventureSize.band(roomCount)
		return copy
	end
	local roomCountByLocalizedId = {}
	for _, game in ipairs(source) do
		assert(type(game.roomCount) == "number", game.id .. ": missing checked roomCount metadata")
		local slug = game.id:match("^books%.(.+)$")
		if slug then roomCountByLocalizedId[Library.storyId("de", slug)] = game.roomCount end
	end
	if language ~= "de" then
		local catalog = {}
		for _, game in ipairs(source) do table.insert(catalog, decorated(game, game.roomCount)) end
		return catalog
	end

	-- The German catalog may contain drafts, so only ids present in English ship.
	local localized = {}
	for _, game in ipairs(require("apps.adventure-arena.zilscript." .. GERMAN_BOOKS .. ".Catalog")) do
		local roomCount = roomCountByLocalizedId[game.id]
		if roomCount then
			table.insert(localized, decorated(game, roomCount))
		end
	end
	return localized
end

return Library
