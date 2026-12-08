local Model = require("data.model")
local Library = require("apps.adventure-arena.Library")
local BookScores = require("apps.adventure-arena.models.BookScores")
local ReadingSettings = require("apps.adventure-arena.models.ReadingSettings")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local Words = require("apps.adventure-arena.services.Words")

-- Adventure Arena's store: the tables its models read (lua/data/model.lua).
--
--   adventures   the catalog in editorial order
--   saves        one autosave per adventure (models/SavedGames.lua)
--   bookScores   best score per book, persisted alongside the autosaves
--   reading      the reader's settings, one row (models/ReadingSettings.lua)
--   documents    where saves and settings are written: {saves, reading},
--                each {load(), save(value)}; none in headless tests
local Store = {}

function Store.new(options)
	options = options or {}
	local documents = options.documents or {}
	local function load(document) return document and document.load and document.load() end
	local saved = load(documents.saves)
	local store = Model.bind({
		adventures = options.games or Library.catalog(Words.language(options.language)),
		saves = SavedGames.restore(saved),
		bookScores = BookScores.restore(type(saved) == "table" and saved.bestScores),
		reading = {ReadingSettings.restore(load(documents.reading))},
		documents = documents,
	})
	for _, save in ipairs(SavedGames:all()) do BookScores:record(save) end
	return store
end

return Store
