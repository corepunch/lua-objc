local Model = require("data.model")
local Videos = require("apps.youtube.models.CatalogVideos")
local Subscriptions = require("apps.youtube.models.Subscriptions")
local Ratings = require("apps.youtube.models.VideoRatings")
local Dismissals = require("apps.youtube.models.Dismissals")
local Preferences = require("apps.youtube.models.Preferences")
local History = require("apps.youtube.models.RemoteHistory")
local Discovery = Model:extend("youtubeDiscovery", {source = function() return {} end})
local LIMIT = {videos = 24, perChannel = 3}

function Discovery:recommendations(currentId)
	local subscribed, likedChannels, watchedChannels, excluded = {}, {}, {}, {}
	local preference = Preferences:all()[1]
	local videos = Videos:all()
	local byId = {}
	for _, video in ipairs(videos) do byId[video.videoId] = video end
	for _, row in ipairs(Subscriptions:all()) do subscribed[row.channelId] = true end
	for _, row in ipairs(Dismissals:all()) do excluded[row.videoId] = true end
	for _, row in ipairs(Ratings:all()) do
		if row.rating == "dislike" then excluded[row.videoId] = true end
		local video = byId[row.videoId]
		if row.rating == "like" and video then likedChannels[video.channelId] = true end
	end
	if preference and preference.historyEnabled then
		for _, row in ipairs(History:all()) do watchedChannels[row.channelId] = true end
	end
	local interests = {}
	for _, interest in ipairs(preference and preference.interests or {}) do interests[interest] = true end
	local ranked = {}
	for _, video in ipairs(videos) do
		if video.videoId ~= currentId and not excluded[video.videoId] then
			local score = 0
			if subscribed[video.channelId] then score = 4
			elseif likedChannels[video.channelId] then score = 3
			elseif interests[video.category] then score = 2
			elseif watchedChannels[video.channelId] then score = 1 end
			table.insert(ranked, {video = video, score = score})
		end
	end
	table.sort(ranked, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		if a.video.publishedAt ~= b.video.publishedAt then return a.video.publishedAt > b.video.publishedAt end
		return a.video.videoId < b.video.videoId
	end)
	local rows, counts = {}, {}
	for _, candidate in ipairs(ranked) do
		local video = candidate.video
		local count = counts[video.channelId] or 0
		if count < LIMIT.perChannel then
			counts[video.channelId] = count + 1
			local item = {}
			for key, value in pairs(video) do item[key] = value end
			item.id = video.videoId
			table.insert(rows, item)
			if #rows == LIMIT.videos then break end
		end
	end
	return rows
end

return Discovery
