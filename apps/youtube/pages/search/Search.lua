local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")

-- What YouTube answers a search with, under the field Home has.
local Search = Routes.extend(Videos, {queries = {submitSearch = true}})
function Search:wanted() return self.args.query end
function Search:fetch(done, early) return self.app.api:search(self.args.query, done, early) end
function Search:title() return self.args.query end
function Search:data(state)
	local data = Videos.data(self, state)
	data.toolbar = {view = "pages/shared/SearchToolbar", replaces = "search"}
	data.fields = {query = self.args.query}
	return data
end
function Search:submitSearch(command, field) return self:search(command, field) end

return {search = Search}
