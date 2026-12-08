local ENGLISH_BOOKS <const> = "books"
local GERMAN_BOOKS <const> = "books-de"

local Library = {}

function Library.storyId(language, slug)
	local directory = language == "de" and GERMAN_BOOKS or ENGLISH_BOOKS
	return directory .. "." .. slug
end

function Library.catalog(language)
	local catalog = require("apps.adventure-arena.Catalog")
	if language ~= "de" then return catalog end

	-- The release build replaces Catalog with the shipped originals.
	local included = {}
	for _, game in ipairs(catalog) do
		local slug = game.id:match("^books%.(.+)$")
		if slug then included[Library.storyId("de", slug)] = true end
	end
	local localized = {}
	for _, game in ipairs(require("apps.adventure-arena.zilscript." .. GERMAN_BOOKS .. ".Catalog")) do
		if included[game.id] then table.insert(localized, game) end
	end
	return localized
end

return Library
