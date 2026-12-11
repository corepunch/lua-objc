-- For You. YouTube's API has no recommendations, so the app's
-- `video-browser-data` Appwrite function ranks a shared catalog with the
-- signed-in person's own rows (apps/youtube/backend/main.js). It is the one
-- request the app sends to its own server code; everything a person saves
-- goes through the models.
local Recommendations = {}
Recommendations.__index = Recommendations

local UNREADABLE = "The recommendations returned an unreadable response."

function Recommendations.new(backend, decode)
	return setmetatable({backend = backend, decode = decode}, Recommendations)
end

-- `done(videos)` or `done(nil, message)`; returns its cancel function. The
-- request waits for the writes already sent, so a video dismissed or an
-- interest chosen a moment ago is what the function reads.
function Recommendations:load(done)
	if not self.backend.account.user then return done(nil, "Connect to your account first.") end
	local cancelled, cancel = false, nil
	self.backend:afterWrites(function()
		if cancelled then return end
		cancel = self.backend.client:call({method = "POST", path = "/functions/video-browser-data/executions",
			body = {body = "{}", async = false}}, function(execution, err)
			if cancelled then return end
			if err then return done(nil, err.message) end
			local ok, result = pcall(self.decode, execution.responseBody or "")
			if execution.status ~= "completed" or not ok or type(result) ~= "table" or not result.ok then
				return done(nil, ok and type(result) == "table" and result.error or "Could not load recommendations.")
			end
			if type(result.videos) ~= "table" then return done(nil, UNREADABLE) end
			for _, video in ipairs(result.videos) do
				if type(video) ~= "table" or type(video.id) ~= "string" or type(video.channelId) ~= "string" then
					return done(nil, UNREADABLE)
				end
			end
			done(result.videos)
		end)
	end)
	return function()
		cancelled = true
		if cancel then cancel() end
	end
end

return Recommendations
