local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")

-- Search: suggestions until a query is submitted, then its results. The
-- search field is this page's toolbar (views/pages/search/Toolbar) and no other's.

local Search = Routes.extend(Videos, {view = "pages/search/Search", queries = {submitSearch = true}})
function Search:wanted()
	local query = self.args.query or ""
	return query == "" and "discovery" or "search:" .. query
end
function Search:fetch(done, early)
	if not self.args.query or self.args.query == "" then return self.app.discovery:load(done, early) end
	return self.app.api:search(self.args.query, done)
end
function Search:title()
	local query = self.args.query or ""
	return query ~= "" and query or nil
end
function Search:data(state)
	local data = Videos.data(self, state)
	local query = self.args.query or ""
	data.toolbar, data.fields = {view = "pages/search/Toolbar", replaces = "search"}, {query = query}
	data.discovering = query == ""
	if data.discovering then
		data.sections = {}
		local current
		for _, row in ipairs(data.rows) do
			if not current or current.title ~= row.topic then
				current = {title = row.topic, videos = {}}
				table.insert(data.sections, current)
			end
			table.insert(current.videos, row)
		end
	end
	return data
end
-- Return in the toolbar's field; other key commands stay the field's.
function Search:submitSearch(command, field)
	if command ~= "submit" then return false end
	self.app.show("search", {query = field.stringValue:match("^%s*(.-)%s*$")})
	return true
end

return {search = Search}
