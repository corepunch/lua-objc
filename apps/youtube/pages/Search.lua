local Search = {}
Search.__index = Search

function Search.new(tab, load, render, play, browseTitle)
	return setmetatable({tab = tab, loadVideos = load, render = render, play = play, browseTitle = browseTitle}, Search)
end

function Search:data()
	local actions = {}
	for _, row in ipairs(self.tab.rows) do
		actions["play-" .. row.id] = function() self.play(row) end
	end
	return {
		state = self.tab.state,
		rows = self.tab.rows,
		message = self.tab.message,
		bookmarks = self.library == "bookmarks",
		history = self.library == "history",
		searching = self.searching,
		query = self.tab.query,
		subscriptions = self.subscriptions,
		refreshing = self.subscriptions and self.pending ~= nil and self.tab.state == "results",
		browse = not self.searching and not self.library and not self.subscriptions,
		notice = self.notice,
		heading = self.library == "bookmarks" and "Bookmarks"
			or self.library == "history" and "History"
			or self.subscriptions and "Subscriptions"
			or (self.tab.query == "" and self.browseTitle or "Results for “" .. self.tab.query .. "”"),
		actions = actions,
	}
end

function Search:cancel()
	local pending = self.pending
	self.pending = nil
	if pending and pending.cancel then pending.cancel() end
end

function Search:showLibrary(rows, destination)
	self:cancel()
	self.library = destination
	self.subscriptions, self.notice, self.searching = false, nil, false
	self.tab:begin("")
	self.tab:finish(rows)
	self.render()
end

function Search:openSearch()
	if not self.searching then self:submit("", false, true) end
end

function Search:submit(value, showSubscriptions, searchPage)
	local query = value:match("^%s*(.-)%s*$")
	local searching = searchPage == true or query ~= ""
	local subscriptions = not searching and showSubscriptions == true
	if self.pending and query == self.tab.query and subscriptions == self.subscriptions and searching == self.searching then return end
	self:cancel()
	self.library = nil
	self.subscriptions, self.notice, self.searching = subscriptions, nil, searching
	self.tab:begin(query)
	if searching and query == "" then
		self.tab.state = "idle"
		self.render()
		return
	end
	local request = {}
	self.pending = request
	local function display(rows, message, notice)
		self.notice = notice
		self.tab:finish(rows, message)
		self.render()
	end
	request.cancel = self.loadVideos(query, function(rows, message, notice)
		if self.pending ~= request then return end
		self.pending = nil
		display(rows, message, notice)
	end, subscriptions, function(rows, notice)
		if self.pending == request then display(rows, nil, notice) end
	end)
	if self.pending == request and self.tab.state == "loading" then self.render() end
end

return Search
