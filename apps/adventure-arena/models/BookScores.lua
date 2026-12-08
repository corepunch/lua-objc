local Model = require("data.model")

local BookScores = Model:extend("bookScores", {primaryKey = "bookId"})

function BookScores.restore(scores)
	local rows = {}
	if type(scores) == "table" then
		for id, value in pairs(scores) do
			local score = math.tointeger(value)
			if type(id) == "string" and score and score > 0 then
				table.insert(rows, {bookId = id, score = score})
			end
		end
	end
	return rows
end

function BookScores:record(save)
	local score = math.tointeger(save.score)
	if not score or score <= 0 or #save.commands == 0 then return false end
	-- Translated editions share a book score even though they have separate saves.
	local id = save.gameId:gsub("^books%-de%.", "books.")
	local previous = self:find(id)
	if previous and score <= previous.score then return false end
	if previous then
		previous:update({score = score})
	else
		self:create({bookId = id, score = score})
	end
	return true
end

function BookScores:total()
	local score = 0
	for _, row in ipairs(self:all()) do score = score + row.score end
	return score
end

function BookScores:document()
	local scores = {}
	for _, row in ipairs(self:all()) do scores[row.bookId] = row.score end
	return scores
end

return BookScores
