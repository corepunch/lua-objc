local Search = {}
Search.__index = Search

function Search.new(tab, load, render, play)
	return setmetatable({tab = tab, loadVideos = load, render = render, play = play}, Search)
end

function Search:data()
	local actions = {}
	for _, row in ipairs(self.tab.rows) do
		actions["play-" .. row.id] = function() self.play(row) end
	end
	local sections, byCategory = {}, {}
	if self.feed == "popular" then
		for _, video in ipairs(self.tab.rows) do
			local category = video.category
			if category then
				local section = byCategory[category]
				if not section then
					section = {title = category, videos = {}}
					byCategory[category] = section
					table.insert(sections, section)
				end
				table.insert(section.videos, video)
			end
		end
	end
	local destination = self.destination
	local query = self.tab.query
	local searching = destination == "search"
	local subscriptions = self.feed == "subscriptions"
	local heading = destination == "bookmarks" and "Bookmarks"
		or destination == "history" and "History"
		or subscriptions and "Subscriptions"
		or searching and (query ~= "" and "Results for “" .. query .. "”" or "Search")
		or "Popular on YouTube"
	return {
		state = self.tab.state, rows = self.tab.rows, message = self.tab.message,
		bookmarks = destination == "bookmarks", history = destination == "history",
		searching = searching, query = query, subscriptions = subscriptions,
		refreshing = subscriptions and self.pending ~= nil and self.tab.state == "results",
		browse = self.feed == "popular", notice = self.notice, sections = sections, heading = heading,
		title = searching and query ~= "" and query or self.feed == "popular" and "Video Browser" or heading,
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
	self.destination, self.feed, self.notice = destination, nil, nil
	self.tab:begin("")
	self.tab:finish(rows)
	self.render()
end

function Search:openSearch()
	if self.destination ~= "search" then self:submit("") end
end

function Search:submit(value)
	self:request("search", "search", value:match("^%s*(.-)%s*$"))
end

function Search:browse(destination)
	self:request(destination, destination == "subscriptions" and "subscriptions" or "popular", "")
end

function Search:request(destination, feed, query)
	if self.pending and query == self.tab.query and feed == self.feed and destination == self.destination then return end
	self:cancel()
	self.destination, self.feed, self.notice = destination, feed, nil
	self.tab:begin(query)
	if feed == "search" and query == "" then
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
	end, feed == "subscriptions", function(rows, notice)
		if self.pending == request then display(rows, nil, notice) end
	end)
	if self.pending == request and self.tab.state == "loading" then self.render() end
end

return Search
