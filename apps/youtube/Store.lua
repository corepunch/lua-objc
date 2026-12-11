return function(marks, history)
	return {youtubeVideoMarks = marks or {}, youtubeWatchHistory = history or {},
		playlists = {}, ["playlist-items"] = {}, ["subscription-groups"] = {}, preferences = {},
		["video-dismissals"] = {}, ["watch-events"] = {}, subscriptions = {}, ["video-ratings"] = {}}
end
