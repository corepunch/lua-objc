local Categories = {
	{id = "25", slug = "news", title = "News"},
	{id = "10", slug = "music", title = "Music"},
	{id = "20", slug = "gaming", title = "Gaming"},
}

function Categories.route(path)
	if type(path) ~= "string" then return nil end
	local slug = path:match("^/filter/([a-z0-9-]+)$")
	for _, category in ipairs(Categories) do
		if category.slug == slug then return category end
	end
end

function Categories.path(category)
	return "/filter/" .. category.slug
end

return Categories
