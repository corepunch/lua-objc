local ENGLISH_BOOKS <const> = "books"
local GERMAN_BOOKS <const> = "books-de"

local Library = {}

function Library.storyId(language, slug)
	local directory = language == "de" and GERMAN_BOOKS or ENGLISH_BOOKS
	return directory .. "." .. slug
end

function Library.catalog(language)
	if language == "de" then
		return require("apps.adventure-arena.zilscript." .. GERMAN_BOOKS .. ".Catalog")
	end
	return require("apps.adventure-arena.Catalog")
end

return Library
