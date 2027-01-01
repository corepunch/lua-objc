local CommentAge = require("apps.youtube.helpers.CommentAge")

local WatchDetails = {}
WatchDetails.__index = WatchDetails

local function countLabel(value)
	if not value then return nil end
	local formatted = tostring(value):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return formatted
end

local orders = {
	{id = "relevance", title = "Top Comments"},
	{id = "time", title = "Newest First"},
}

-- A moving comment thread can repeat a row between two API pages.
local function appendPage(list, page, rows, nextPage)
	if not rows then return end
	local ids, today = {}, os.date("!*t")
	for _, row in ipairs(list.rows) do ids[row.id] = true end
	for _, row in ipairs(rows) do
		if not ids[row.id] then
			row.ageLabel = CommentAge.label(row.publishedAt, today)
			table.insert(list.rows, row)
			ids[row.id] = true
		end
	end
	if page then list.pages[page] = true end
	list.nextPage = not list.pages[nextPage] and nextPage or nil
end

local function cancel(request)
	if request and request.cancel then request.cancel() end
end

function WatchDetails.new(api, view, scope, withScope, openAuthor)
	return setmetatable({api = api, view = view, scope = scope, withScope = withScope, openAuthor = openAuthor}, WatchDetails)
end

function WatchDetails:render()
	local video, comments = self.video, self.comments
	local actions = {
		moreComments = function() self:loadComments(comments.nextPage) end,
	}
	for _, order in ipairs(orders) do
		actions["sort-" .. order.id] = function() self:sort(order.id) end
	end
	local function bindAuthor(row)
		if row.channelId then
			actions["author-" .. row.id] = function() self.openAuthor(row.channelId, row.author) end
		end
	end
	for _, row in ipairs(comments.rows) do
		bindAuthor(row)
		local replies = comments.replies[row.id]
		actions["replies-" .. row.id] = function() self:toggleReplies(row) end
		if replies then
			if replies.expanded then
				for _, reply in ipairs(replies.rows) do bindAuthor(reply) end
			end
			actions["more-replies-" .. row.id] = function() self:loadReplies(row, replies.nextPage) end
		end
	end
	self.view:update({video = video, comments = comments, orders = orders, actions = actions})
end

function WatchDetails:close()
	if not self.video then return end
	local video, comments = self.video, self.comments
	self.video, self.comments = nil, nil
	cancel(video.request)
	cancel(comments.request)
	for _, replies in pairs(comments.replies) do cancel(replies.request) end
end

function WatchDetails:open(id, onLikes)
	self:close()
	local video = {id = id, loading = true}
	self.video = video
	self:sort("relevance")
	local request = {}
	video.request = request
	request.cancel = self.withScope(self.scope, function()
		return self.api:videoDetails(id, function(details, message)
			if self.video ~= video then return end
			video.loading, video.error, video.request = false, message, nil
			if details then
				video.details = details
				video.views = countLabel(details.views)
				video.commentCount = countLabel(details.commentCount)
				if onLikes then onLikes(details.likes) end
			end
			self:render()
		end)
	end)
end

function WatchDetails:sort(order)
	local previous = self.comments
	if previous and previous.order == order then return end
	self.comments = {rows = {}, replies = {}, pages = {}, order = order}
	if previous then
		cancel(previous.request)
		for _, replies in pairs(previous.replies) do cancel(replies.request) end
	end
	self:loadComments()
end

function WatchDetails:loadComments(page)
	local comments = self.comments
	if comments.request then return end
	local request = {}
	comments.request, comments.message = request, nil
	self:render()
	request.cancel = self.withScope(self.scope, function()
		return self.api:comments(self.video.id, comments.order, page, function(rows, message, nextPage, reason)
			if self.comments ~= comments or comments.request ~= request then return end
			comments.request, comments.message = nil, message
			comments.disabled = reason == "commentsDisabled"
			appendPage(comments, page, rows, nextPage)
			self:render()
		end)
	end)
end

function WatchDetails:toggleReplies(row)
	local dialogs = self.comments.replies
	local replies = dialogs[row.id]
	if replies then
		replies.expanded = not replies.expanded
		self:render()
	else
		dialogs[row.id] = {expanded = true, rows = {}, pages = {}}
		self:loadReplies(row)
	end
end

function WatchDetails:loadReplies(row, page)
	local comments = self.comments
	local replies = comments.replies[row.id]
	if replies.request then return end
	local request = {}
	replies.request, replies.message = request, nil
	self:render()
	request.cancel = self.withScope(self.scope, function()
		return self.api:replies(row.id, page, function(rows, message, nextPage)
			if self.comments ~= comments or replies.request ~= request then return end
			replies.request, replies.message = nil, message
			appendPage(replies, page, rows, nextPage)
			self:render()
		end)
	end)
end

return WatchDetails
