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
			local score, reason = 0, "From the discovery catalog"
			if subscribed[video.channelId] then score, reason = 4, "From a subscribed channel"
			elseif likedChannels[video.channelId] then score, reason = 3, "More from a channel you liked"
			elseif interests[video.category] then score, reason = 2, "Matches your interest: " .. video.category
			elseif watchedChannels[video.channelId] then score, reason = 1, "From a channel you watched" end
			local item = {}
			for key, value in pairs(video) do item[key] = value end
			item.id = video.videoId
			item.score, item.reason = score, reason
			table.insert(ranked, item)
		end
	end
	table.sort(ranked, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		if a.publishedAt ~= b.publishedAt then return a.publishedAt > b.publishedAt end
		return a.id < b.id
	end)
	local rows, counts = {}, {}
	for _, video in ipairs(ranked) do
		local count = counts[video.channelId] or 0
		if count < LIMIT.perChannel then
			counts[video.channelId] = count + 1
			table.insert(rows, video)
			if #rows == LIMIT.videos then break end
		end
	end
	return rows
end

return Discovery
