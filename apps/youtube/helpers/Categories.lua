-- The Home charts, in shelf order: YouTube's category ID, the name the
-- chart's shelf and page show, and the slug of the page's location.
local Categories = {
	{id = "25", slug = "news", title = "News"},
	{id = "10", slug = "music", title = "Music"},
	{id = "20", slug = "gaming", title = "Gaming"},
}

function Categories.find(slug)
	for _, category in ipairs(Categories) do
		if category.slug == slug then return category end
	end
end

return Categories
