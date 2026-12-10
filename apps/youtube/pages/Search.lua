local Categories = require("apps.youtube.models.Categories")

local Search = {}
Search.__index = Search

function Search.new(tab, load, render, play, loadCategory)
	return setmetatable({tab = tab, loadVideos = load, render = render, play = play, loadCategory = loadCategory, route = "/"}, Search)
end

function Search:data()
	local actions = {}
	for _, row in ipairs(self.tab.rows) do
		actions["play-" .. row.id] = function() self.play(row) end
	end
	local sections = {}
	if self.feed == "popular" then
		for _, category in ipairs(Categories) do
			local section = {title = category.title, slug = category.slug, videos = {}}
			for _, video in ipairs(self.tab.rows) do
				if video.category == category.title then table.insert(section.videos, video) end
			end
			if #section.videos > 0 then
				table.insert(sections, section)
				actions["category-" .. category.slug] = function() self:openRoute(Categories.path(category)) end
			end
		end
	end
	local destination = self.destination
	local query = self.tab.query
	local searching = destination == "search"
	local subscriptions = self.feed == "subscriptions"
	local heading = self.category and self.category.title or destination == "bookmarks" and "Bookmarks"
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
		categoryPage = self.category ~= nil, route = self.route, actions = actions,
	}
end

function Search:cancel()
	local pending = self.pending
	self.pending = nil
	if pending and pending.cancel then pending.cancel() end
end

function Search:showLibrary(rows, destination)
	self:cancel()
	self.destination, self.feed, self.notice, self.category, self.route = destination, nil, nil, nil, nil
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

function Search:openRoute(path)
	if path == "/" then self:browse("home"); return true end
	local category = Categories.route(path)
	if not category then return false end
	if self.destination == "home" and self.tab.state == "results" then
		self.homeSnapshot = {rows = self.tab.rows, notice = self.notice}
	end
	self:request("category", "category", "", category)
	return true
end

function Search:backFromCategory()
	if not self.category then return false end
	local home = self.homeSnapshot
	self.homeSnapshot = nil
	if not home then return self:openRoute("/") end
	self:cancel()
	self.destination, self.feed, self.notice, self.category, self.route = "home", "popular", home.notice, nil, "/"
	self.tab:begin("")
	self.tab:finish(home.rows)
	self.render()
	return true
end

function Search:request(destination, feed, query, category)
	if self.pending and query == self.tab.query and feed == self.feed and destination == self.destination and category == self.category then return end
	self:cancel()
	self.destination, self.feed, self.notice, self.category = destination, feed, nil, category
	self.route = category and Categories.path(category) or destination == "home" and "/" or nil
	if not category then self.homeSnapshot = nil end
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
	local function complete(rows, message, notice)
		if self.pending ~= request then return end
		self.pending = nil
		display(rows, message, notice)
	end
	if category then
		request.cancel = self.loadCategory(category, complete)
	else
		request.cancel = self.loadVideos(query, complete, feed == "subscriptions", function(rows, notice)
			if self.pending == request then display(rows, nil, notice) end
		end)
	end
	if self.pending == request and self.tab.state == "loading" then self.render() end
end

return Search
