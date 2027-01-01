local Categories = require("apps.youtube.helpers.Categories")
local Preferences = require("apps.youtube.models.Preferences")

-- The topics a page offers to follow, each with pictures of its newest
-- videos: the Interests page and the account page show them. YouTube is
-- asked for the topics shown so far, `STEP` at a time.
local Cards = {}
Cards.__index = Cards

local STEP, PICTURES = 9, 3

-- `app` is the window's, as for a page.
function Cards.new(app)
	return setmetatable({app = app, rows = {}, pending = {}, shown = STEP}, Cards)
end

-- Starts over: the topics already followed lead. The order then stays, so a
-- card does not move away under the pointer when its topic is followed.
function Cards:start()
	self.shown, self.order = STEP, nil
end

function Cards:more()
	self.shown = math.min(self.shown + STEP, #Categories)
end

function Cards:cancel()
	local pending = self.pending
	self.pending = {}
	for slug, request in pairs(pending) do
		self.rows[slug] = nil
		if request.cancel then request.cancel() end
	end
end

local function ordered()
	local order, rest = {}, {}
	for _, category in ipairs(Categories) do
		table.insert(Preferences:follows(category.title) and order or rest, category)
	end
	return table.move(rest, 1, #rest, #order + 1, order)
end

-- The feed's picture is 4:3 with black bars; a card's tiles are too tall to
-- crop them away, so they use the same picture without.
local function wide(url) return (url:gsub("/hqdefault%.jpg$", "/mqdefault.jpg")) end

-- A video from each channel first, so a card shows what the topic spans.
local function pictures(rows)
	local found, channels, rest = {}, {}, {}
	for _, row in ipairs(rows) do
		if row.thumbnail ~= "" and not channels[row.channel] then
			channels[row.channel] = true
			table.insert(found, wide(row.thumbnail))
		elseif row.thumbnail ~= "" then
			table.insert(rest, wide(row.thumbnail))
		end
	end
	table.move(rest, 1, #rest, #found + 1, found)
	return table.move(found, 1, PICTURES, 1, {})
end

local function channels(rows)
	local names, seen = {}, {}
	for _, row in ipairs(rows) do
		if row.channel ~= "" and not seen[row.channel] then
			seen[row.channel] = true
			table.insert(names, row.channel)
		end
	end
	return table.concat(names, ", ")
end

function Cards:ask(category)
	local slug = category.slug
	if self.rows[slug] or self.pending[slug] then return end
	local request, asking = {}, true
	self.pending[slug] = request
	request.cancel = self.app.feeds:load(table.move(category.channels, 1, PICTURES, 1, {}), function(rows)
		if self.pending[slug] ~= request then return end
		-- A topic YouTube does not answer for keeps its card, without pictures.
		self.pending[slug], self.rows[slug] = nil, rows or {}
		if not asking then self.app.refresh() end
	end, function(rows)
		if self.pending[slug] ~= request then return end
		self.rows[slug] = rows
		if not asking then self.app.refresh() end
	end)
	asking = false
end

-- The first `limit` cards, or those scrolled to so far:
-- {slug, title, channels, pictures, followed}. `handlers` gets what they do.
function Cards:data(handlers, limit)
	self.order = self.order or ordered()
	local cards = {}
	for index = 1, limit or self.shown do
		local category = self.order[index]
		self:ask(category)
		local rows = self.rows[category.slug] or {}
		table.insert(cards, {slug = category.slug, title = category.title, channels = channels(rows),
			pictures = pictures(rows), followed = Preferences:follows(category.title)})
		handlers["topic-" .. category.slug] = function() self.app.show("category", {slug = category.slug}) end
		handlers["follow-" .. category.slug] = function() self.app.perform("followTopic", category.slug) end
	end
	return cards
end

return Cards
