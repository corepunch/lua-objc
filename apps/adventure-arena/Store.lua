local Model = require("data.model")
local ReadingSettings = require("apps.adventure-arena.models.ReadingSettings")
local SavedGames = require("apps.adventure-arena.models.SavedGames")

-- Adventure Arena's store: the tables its models read (lua/data/model.lua).
--
--   adventures   the catalog in editorial order
--   saves        one autosave per adventure (models/SavedGames.lua)
--   reading      the reader's settings, one row (models/ReadingSettings.lua)
--   documents    where saves and settings are written: {saves, reading},
--                each {load(), save(value)}; none in headless tests
local Store = {}

function Store.new(options)
	options = options or {}
	local documents = options.documents or {}
	local function load(document) return document and document.load and document.load() end
	return Model.bind({
		adventures = options.games or require("apps.adventure-arena.Catalog"),
		saves = SavedGames.restore(load(documents.saves)),
		reading = {ReadingSettings.restore(load(documents.reading))},
		documents = documents,
	})
end

return Store
