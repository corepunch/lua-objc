local Categories = require("apps.youtube.helpers.Categories")

-- The shelves a page of videos is laid out in. A shelf is `{slug, title,
-- videos}`; one with no videos is left out.
local Shelves = {}

local SHORTS = {
	featured = 10,
	{slug = "popular", title = "Popular Shorts"},
	{slug = "more", title = "More Shorts"},
}

-- Home, signed out: a shelf per chart, in the charts' order.
function Shelves.charts(rows)
	local sections = {}
	for _, category in ipairs(Categories.charts()) do
		local section = {slug = category.slug, title = category.title, videos = {}}
		for _, video in ipairs(rows) do
			if video.category == category.title then table.insert(section.videos, video) end
		end
		if #section.videos > 0 then table.insert(sections, section) end
	end
	return sections
end

-- Shorts: the first ten, then the rest.
function Shelves.shorts(rows)
	local sections = {}
	for index, shelf in ipairs(SHORTS) do
		local first = index == 1 and 1 or SHORTS.featured + 1
		local last = index == 1 and math.min(#rows, SHORTS.featured) or #rows
		if first <= last then
			table.insert(sections, {slug = shelf.slug, title = shelf.title, videos = table.move(rows, first, last, 1, {}),
				accessibilityLabel = "See all " .. shelf.title})
		end
	end
	return sections
end

return Shelves
