return function(marks, history)
	return {youtubeSearchTabs = {}, youtubeVideoMarks = marks or {}, youtubeWatchHistory = history or {},
		playlists = {}, ["playlist-items"] = {}, ["subscription-groups"] = {}, preferences = {},
		["video-dismissals"] = {}, ["watch-events"] = {}, subscriptions = {}, ["video-ratings"] = {},
		["catalog-channels"] = {}, ["catalog-videos"] = {}}
end
