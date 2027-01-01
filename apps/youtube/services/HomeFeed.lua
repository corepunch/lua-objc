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
	for index = 1, #followed do topics[index] = {} end
	local function answered(added)
		pending = pending - 1
		if stopped or (pending > 0 and (not early or #added == 0)) then return end
		local newest = alternate(topics)
		local rows = alternate({recommended, table.move(newest, 1, math.min(#newest, VIDEOS), 1, {})})
		-- Show the mix while other topics and playback details are in flight.
		if early and #added > 0 then early(rows) end
		if pending > 0 or stopped then return end
		if #rows == 0 and failure then return done(nil, failure) end
		cancels = {app.api:withPlaybackDetails(rows, done)}
	end
	local function start(load)
		local cancel = load()
		if cancel then table.insert(cancels, cancel) end
	end
	for index, category in ipairs(followed) do
		start(function()
			local channels = table.move(category.channels, 1, math.min(#category.channels, share(CHANNELS, #followed)), 1, {})
			return app.feeds:load(channels, function(rows)
				rows = rows or {}
				topics[index] = table.move(rows, 1, math.min(#rows, share(VIDEOS, #followed)), 1, {})
				answered(topics[index])
			end)
		end)
	end
	start(function()
		return app.recommendations:load(function(rows, message)
			recommended, failure = rows or {}, message
			answered(recommended)
		end)
	end)
	return function()
		stopped = true
		for _, cancel in ipairs(cancels) do cancel() end
	end
end

return HomeFeed
