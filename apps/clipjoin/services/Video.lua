local Video = {}

function Video.new(native)
	return {
		pick = native._pickVideos,
		filters = native._videoFilters(),
		filterThumbnails = native._videoFilterThumbnails,
		prepare = native._prepareVideo,
		present = native._presentVideo,
	}
end

return Video
