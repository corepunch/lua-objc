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
		bookmarks = self.bookmarks,
		subscriptions = self.subscriptions,
		refreshing = self.subscriptions and self.pending ~= nil and self.tab.state == "results",
		browse = self.tab.query == "" and not self.bookmarks and not self.subscriptions,
		notice = self.notice,
		heading = self.bookmarks and "Bookmarks"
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

function Search:showBookmarks(rows)
	self:cancel()
	self.bookmarks = true
	self.subscriptions, self.notice = false, nil
	self.tab:begin("")
	self.tab:finish(rows)
	self.render()
end

function Search:submit(value, showSubscriptions)
	local query = value:match("^%s*(.-)%s*$")
	local subscriptions = query == "" and showSubscriptions == true
	if self.pending and query == self.tab.query and subscriptions == self.subscriptions then return end
	self:cancel()
	self.bookmarks = false
	self.subscriptions, self.notice = subscriptions, nil
	self.tab:begin(query)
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
