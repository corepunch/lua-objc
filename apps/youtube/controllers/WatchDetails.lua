local WatchDetails = {}
WatchDetails.__index = WatchDetails

local PREVIEW_CHARACTERS = 220

local function countLabel(value)
	if not value then return nil end
	local formatted = tostring(value):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return formatted
end

local function descriptionPreview(text)
	local first = text:match("^([^\r\n]*)")
	if first == "" then first = text:match("^%s*([^\r\n]+)") or text end
	local boundary = utf8.offset(first, PREVIEW_CHARACTERS + 1)
	return boundary and first:sub(1, boundary - 1) or first
end

local function cancel(request)
	if request and request.cancel then request.cancel() end
end

function WatchDetails.new(api, view, scope, withScope)
	return setmetatable({api = api, view = view, scope = scope, withScope = withScope}, WatchDetails)
end

function WatchDetails:render()
	local video, comments = self.video, self.comments
	local actions = {
		toggleDescription = function() video.expanded = not video.expanded; self:render() end,
		topComments = function() self:sort("relevance") end,
		newestComments = function() self:sort("time") end,
		moreComments = function() self:loadComments(comments.nextPage) end,
	}
	for index, row in ipairs(comments.rows) do
		local replies = comments.replies[row.id]
		actions["replies-" .. index] = function() self:toggleReplies(row) end
		actions["more-replies-" .. index] = function() self:loadReplies(row, replies.nextPage) end
	end
	self.view:update({video = video, comments = comments, actions = actions})
end

function WatchDetails:close()
	if not self.video then return end
	local video, comments = self.video, self.comments
	self.video, self.comments = nil, nil
	cancel(video.request)
	cancel(comments.request)
	for _, replies in pairs(comments.replies) do cancel(replies.request) end
end

function WatchDetails:open(id)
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
				video.preview = descriptionPreview(details.description)
				video.views = countLabel(details.views)
				video.commentCount = countLabel(details.commentCount)
			end
			self:render()
		end)
	end)
end

function WatchDetails:sort(order)
	local previous = self.comments
	if previous and previous.order == order then return end
	self.comments = {rows = {}, replies = {}, order = order}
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
			if rows then
				for _, row in ipairs(rows) do table.insert(comments.rows, row) end
				comments.nextPage = nextPage
			end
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
		dialogs[row.id] = {expanded = true, rows = {}}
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
			if rows then
				for _, reply in ipairs(rows) do table.insert(replies.rows, reply) end
				replies.nextPage = nextPage
			end
			self:render()
		end)
	end)
end

return WatchDetails
