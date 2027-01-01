local Verified = require("apps.youtube.services.Verified")
local ChannelUploads = {}

function ChannelUploads.load(api, id, done, early)
	local active
	local function request(start, receive)
		local stage = {}
		active = stage
		stage.cancel = start(function(...)
			if active ~= stage then return end
			active = nil
			receive(...)
		end)
	end

	request(function(reply) return api:channels({id}, reply) end, function(channels, message)
		local channel = channels and channels[1]
		if not channel or not channel.uploads then
			return done(nil, message or "This channel is unavailable on YouTube.")
		end
		request(function(reply) return api:uploads(channel.uploads, reply) end, function(rows, uploadError)
			if not rows then return done(nil, uploadError, channel) end
			local verified = Verified.new(api, function(videos, detailsError)
				active = nil
				done(videos, detailsError, channel)
			end, early and function(videos) early(videos, nil, channel) end)
			active = {cancel = function() verified:cancel() end}
			verified:offer(rows, true)
		end)
	end)

	return function()
		local stage = active
		active = nil
		if stage and stage.cancel then stage.cancel() end
	end
end

return ChannelUploads
