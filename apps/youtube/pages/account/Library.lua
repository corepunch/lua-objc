local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
local Subscriptions = require("apps.youtube.models.Subscriptions")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")
local History = require("apps.youtube.models.WatchHistory")

-- What a signed-in person's page shows of their library: how much is in it,
-- and a shelf each of new uploads, channels, Watch Later, playlists and what
-- was watched on this Mac. The counts are the store's; YouTube is asked for
-- names and pictures, a shelf at a time, and each is drawn as it arrives.
local Library = Routes.extend(Route, {})

local SHELF = 12

-- `app` is the window's, as for a page.
function Library.new(app)
	return setmetatable({app = app, slots = {}}, {__index = Library})
end

-- The answer named `name` for `key`, asked for when it is another key than
-- last time: {rows, loading, message}.
function Library:ask(name, key, fetch)
	local slot = self.slots[name]
	if slot and slot.key == key then return slot end
	if slot and slot.cancel then slot.cancel() end
	slot = {key = key, rows = {}, loading = true}
	self.slots[name] = slot
	local asking = true
	local function answered(rows, message, finished)
		if self.slots[name] ~= slot then return end
		slot.rows, slot.message = rows or slot.rows, message
		if finished then slot.loading, slot.cancel = false, nil end
		if not asking then self.app.refresh() end
	end
	local cancel = fetch(function(rows, message) answered(rows, message, true) end, function(rows) answered(rows) end)
	if slot.loading then slot.cancel = cancel end
	asking = false
	return slot
end

-- Drops what was answered, so the next draw asks again. With `pending`, only
-- what is still out: the page was left.
function Library:forget(pending)
	for name, slot in pairs(self.slots) do
		if slot.cancel then slot.cancel() end
		if slot.loading or not pending then self.slots[name] = nil end
	end
end

local function first(rows)
	return table.move(rows, 1, math.min(#rows, SHELF), 1, {})
end

local function counted(count, one, many)
	return count .. " " .. (count == 1 and one or many)
end

-- The newest `SHELF` of `ids`, which are oldest first.
local function newest(ids)
	local found = {}
	for index = #ids, math.max(1, #ids - SHELF + 1), -1 do table.insert(found, ids[index]) end
	return found
end

local function followed()
	local ids, seen = {}, {}
	for _, row in ipairs(Subscriptions:select(nil, {order = "createdAt desc"})) do
		if not seen[row.channelId] and #ids < SHELF then
			seen[row.channelId] = true
			table.insert(ids, row.channelId)
		end
	end
	return ids
end

-- `rows` in the order of `ids`: YouTube answers in its own.
local function ordered(rows, ids)
	local byId, list = {}, {}
	for _, row in ipairs(rows) do byId[row.id] = row end
	for _, id in ipairs(ids) do table.insert(list, byId[id]) end
	return list
end

-- {ready, loading, message, summary, sections, handlers}. A section is
-- {slug, title, kind, rows, loading, message}; one with nothing to show is
-- left out.
function Library:data()
	local api, app, handlers, sections = self.app.api, self.app, {}, {}
	local generation, state, message = self:library()
	local function section(slug, title, kind, slot, open)
		if #slot.rows == 0 and not slot.loading and not slot.message then return end
		table.insert(sections, {slug = slug, title = title, kind = kind, rows = slot.rows, loading = slot.loading and #slot.rows == 0,
			message = #slot.rows == 0 and slot.message or nil, accessibilityLabel = "See all: " .. title})
		handlers["category-" .. slug] = open
		if kind == "videos" then
			for _, row in ipairs(slot.rows) do
				handlers["play-" .. row.id] = handlers["play-" .. row.id]
					or function(_, _, commandClick) app.play(row, slot.rows, commandClick) end
			end
		end
	end
	local summary
	local channelKey = self:library(Subscriptions)
	local savedKey = self:library(Items)
	local listKey = self:library(Playlists)
	local channels = channelKey and Subscriptions:channelIds() or {}
	local saved = savedKey and Items:videoIds(Items.watchLater) or {}
	local playlists = listKey and Playlists:named() or {}
	if channelKey and savedKey and listKey then
		summary = table.concat({counted(#channels, "channel", "channels"), counted(#playlists, "playlist", "playlists"),
			counted(#saved, "video in Watch Later", "videos in Watch Later")}, " · ")
	end
	if #channels > 0 then
		local uploads = self:ask("uploads", channelKey .. ":" .. table.concat(channels, ","), function(done, early)
			return app.subscriptions:load(function(rows, failure) done(rows and first(VideoFormat.regular(rows)), failure) end,
				function(rows) early(first(VideoFormat.regular(rows))) end)
		end)
		section("subscriptions", "New from Your Channels", "videos", uploads, function() app.show("subscriptions") end)
		local ids = followed()
		local pictures = self:ask("channels", channelKey .. ":" .. table.concat(ids, ","), function(done)
			return api:channels(ids, function(rows, failure) done(rows and ordered(rows, ids), failure) end)
		end)
		section("channels", "Channels", "channels", pictures, function() app.show("channels") end)
		for _, row in ipairs(pictures.rows) do
			handlers["channel-" .. row.id] = function() app.show("channel", {channel = row.id, title = row.title}) end
		end
	end
	if #saved > 0 then
		local ids = newest(saved)
		local later = self:ask("later", savedKey .. ":" .. table.concat(ids, ","), function(done)
			return api:videos(ids, function(rows, failure) done(rows and ordered(rows, ids), failure) end)
		end)
		section("watchLater", "Watch Later", "videos", later, function() app.show("watchLater") end)
	end
	local lists = {}
	for _, playlist in ipairs(playlists) do
		table.insert(lists, {id = playlist.id, title = playlist.name,
			detail = savedKey and counted(#Items:videoIds(playlist.id), "video", "videos") or ""})
		handlers["playlist-" .. playlist.id] = function() app.show("playlist", {playlist = playlist.id}) end
	end
	section("playlists", "Playlists", "playlists", {rows = lists}, function() app.show("playlists") end)
	section("history", "Recently Watched on This Mac", "videos", {rows = VideoFormat.localCards(first(History:recent()))}, function() app.show("history") end)
	return {ready = generation ~= nil, loading = state == "loading", message = message, summary = summary,
		sections = sections, handlers = handlers}
end

return Library
