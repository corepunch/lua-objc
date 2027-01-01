local Verified = require("apps.youtube.services.Verified")
-- Home's videos: those recommended to the account, and between them the
-- newest of the topics it follows, a turn for each topic.
local HomeFeed = {}

-- All the channels asked for the topics, and the videos they add. Each
-- topic has at least one of both.
local CHANNELS, VIDEOS = 24, 24

local function share(total, count) return math.max(1, total // count) end

-- One of each list in turn, without repeats.
local function alternate(lists)
	local mixed, seen, longest = {}, {}, 0
	for _, list in ipairs(lists) do longest = math.max(longest, #list) end
	for index = 1, longest do
		for _, list in ipairs(lists) do
			local row = list[index]
			if row and not seen[row.id] then
				seen[row.id] = true
				table.insert(mixed, row)
			end
		end
	end
	return mixed
end

-- `app` has the `api`, `feeds` and `recommendations` services; `followed`
-- are categories. `done(rows)`, or `done(nil, message)` when
-- there is nothing to show; returns the cancel function.
function HomeFeed.load(app, followed, done, early)
	local cancels, topics, recommended, failure, stopped = {}, {}, {}, nil, false
	local pending = #followed + 1
	local verified = Verified.new(app.api, done, early, VIDEOS * 2)
	for index = 1, #followed do topics[index] = {} end
	local function answered(added, partial)
		if not partial then pending = pending - 1 end
		if stopped or (pending > 0 and (not early or #added == 0)) then return end
		local newest = alternate(topics)
		local rows = alternate({recommended, table.move(newest, 1, math.min(#newest, VIDEOS), 1, {})})
		verified:offer(rows, pending == 0, failure)
	end
	local function start(load)
		local cancel = load()
		if cancel then table.insert(cancels, cancel) end
	end
	start(function()
		return app.recommendations:load(function(rows, message)
			recommended, failure = rows or {}, message
			answered(recommended)
		end)
	end)
	for index, category in ipairs(followed) do
		start(function()
			local channels = table.move(category.channels, 1, math.min(#category.channels, share(CHANNELS, #followed)), 1, {})
			local function update(rows, partial)
				if stopped then return end
				rows = rows or {}
				topics[index] = table.move(rows, 1, math.min(#rows, share(VIDEOS, #followed)), 1, {})
				answered(topics[index], partial)
			end
			return app.feeds:load(channels, function(rows) update(rows, false) end,
				early and function(rows) update(rows, true) end)
		end)
	end
	return function()
		stopped = true
		verified:cancel()
		for _, cancel in ipairs(cancels) do cancel() end
	end
end

return HomeFeed
