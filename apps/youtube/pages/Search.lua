local Categories = require("apps.youtube.models.Categories")

local VideoFormat = require("apps.youtube.models.VideoFormat")

local SHORTS_FEATURED_COUNT = 10
local SHORTS_SHELVES = {
	{slug = "popular", title = "Popular Shorts"},
	{slug = "more", title = "More Shorts"},
}

local Search = {}
Search.__index = Search

function Search.new(tab, load, render, play, loadCategory, navigate)
	return setmetatable({tab = tab, loadVideos = load, render = render, play = play, loadCategory = loadCategory, navigate = navigate, route = "/"}, Search)
end

local function shortsSections(rows)
	local sections = {}
	for index, shelf in ipairs(SHORTS_SHELVES) do
		local first = index == 1 and 1 or SHORTS_FEATURED_COUNT + 1
		local last = index == 1 and math.min(#rows, SHORTS_FEATURED_COUNT) or #rows
		if first <= last then
			table.insert(sections, {slug = shelf.slug, title = shelf.title, videos = table.move(rows, first, last, 1, {}),
				accessibilityLabel = "See all " .. shelf.title})
		end
	end
	return sections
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
	elseif self.feed == "shorts" then
		sections = shortsSections(self.tab.rows)
		for _, section in ipairs(sections) do
			actions["category-" .. section.slug] = function() self:openShortsShelf(section) end
		end
	end
	local destination = self.destination
	local query = self.tab.query
	if destination == "shorts" then actions.retryFeature = function() self:openShorts() end end
	local searching = destination == "search"
	local subscriptions = self.feed == "subscriptions"
	local heading = self.collectionTitle or self.category and self.category.title or destination == "bookmarks" and "Bookmarks"
		or destination == "history" and "History"
		or destination == "account" and "Account"
		or destination == "suggested" and "Suggested"
		or destination == "shorts" and "Shorts"
		or subscriptions and "Subscriptions"
		or searching and (query ~= "" and "Results for “" .. query .. "”" or "Search")
		or "Popular on YouTube"
	return {
		state = self.tab.state, rows = self.tab.rows, message = self.tab.message,
		bookmarks = destination == "bookmarks", history = destination == "history", account = destination == "account",
		searching = searching, query = query, subscriptions = subscriptions,
		refreshing = subscriptions and self.pending ~= nil and self.tab.state == "results",
		browse = self.feed == "popular", notice = self.notice, sections = sections, heading = heading,
		title = searching and query ~= "" and query or self.feed == "popular" and "Home" or heading,
		categoryPage = self.category ~= nil, shorts = destination == "shorts" or destination == "shortsGrid",
		shortsGrid = destination == "shortsGrid", route = self.route, actions = actions,
	}
end

function Search:cancel()
	local pending = self.pending
	self.pending = nil
	if pending and pending.cancel then pending.cancel() end
end

function Search:showCollection(rows, destination, route, title)
	self:cancel()
	self.destination, self.feed, self.notice, self.category, self.route = destination, nil, nil, nil, route
	self.collectionTitle = title
	self.tab:begin("")
	self.tab:finish(rows)
	self.render()
end

function Search:openSearch()
	if self.destination ~= "search" then self:submit("") end
end

function Search:submit(value)
	local query = value:match("^%s*(.-)%s*$")
	if self.navigate then self.navigate("browse:search:" .. query) end
	self:request("search", "search", query)
end

function Search:browse(destination)
	self:request(destination, destination == "subscriptions" and "subscriptions" or "popular", "")
end

function Search:openShorts()
	if self.navigate then self.navigate("browse:shorts") end
	self:request("shorts", "shorts", "")
end

function Search:openShortsShelf(section)
	local route = "/shorts/" .. section.slug
	if self.navigate then self.navigate("browse:shortsGrid:" .. route) end
	self:showCollection(section.videos, "shortsGrid", route, section.title)
end

function Search:openRoute(path)
	if path == "/" then
		if self.navigate then self.navigate("browse:home") end
		self:browse("home")
		return true
	end
	local category = Categories.route(path)
	if not category then return false end
	if self.navigate then self.navigate("browse:category:" .. path) end
	self:request("category", "category", "", category)
	return true
end

function Search:snapshot()
	return {destination = self.destination, feed = self.feed, category = self.category, route = self.route, collectionTitle = self.collectionTitle,
		state = self.tab.state, query = self.tab.query, rows = self.tab.rows,
		message = self.tab.message, notice = self.notice}
end

function Search:restore(snapshot)
	if snapshot.state == "loading" then
		return self:request(snapshot.destination, snapshot.feed, snapshot.query, snapshot.category)
	end
	self:cancel()
	self.destination, self.feed, self.category, self.route = snapshot.destination, snapshot.feed, snapshot.category, snapshot.route
	self.notice, self.collectionTitle = snapshot.notice, snapshot.collectionTitle
	self.tab.query, self.tab.state, self.tab.rows, self.tab.message = snapshot.query, snapshot.state, snapshot.rows, snapshot.message
	self.render()
end

function Search:request(destination, feed, query, category)
	if self.pending and query == self.tab.query and feed == self.feed and destination == self.destination and category == self.category then return end
	self:cancel()
	self.destination, self.feed, self.notice, self.category = destination, feed, nil, category
	self.collectionTitle = nil
	self.route = category and Categories.path(category) or destination == "home" and "/" or destination == "shorts" and "/shorts" or nil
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
		if feed == "popular" or feed == "category" or feed == "subscriptions" then rows = VideoFormat.regular(rows) end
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
		end, feed)
	end
	if self.pending == request and self.tab.state == "loading" then self.render() end
end

return Search
