local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")

-- A page of videos a service answers later. The page says what it wants now
-- (`wanted`); when that differs from what it last asked for it asks again
-- (`fetch`) and is drawn loading, then with the rows, empty, or with the
-- message of the failure. Nothing observes the page: `before` compares on
-- every request, and the answer asks the window to draw the page again.
--
-- A route that extends this one defines:
--   wanted()             a string naming the rows; or nil, a state and a
--                        message when there is nothing to ask (no query yet,
--                        the account's rows still loading)
--   fetch(done, early)   starts the request and returns its cancel function;
--                        `done(rows, message, notice)`, `early(rows, notice)`
--                        for rows worth showing before the rest
--   title()              the window's title, when it is not the page's own
--   regular = true       leaves Shorts out of the rows
local Videos = Routes.extend(Route, {view = "pages/shared/Videos", queries = {canEditLibrary = true}})

function Videos:init()
	self.rows, self.state, self.args, self.answers = {}, "loading", {}, {}
end

-- `params` are the page's location. Shown anew, the page asks again; reached
-- by Back or Forward it shows the answer it had there, as a browser shows a
-- page again without sending the search twice. A request already out for
-- the same rows is left to finish.
function Videos:focus(params, restoring)
	local pending = self.pending and self:wanted()
	self.args, self.restoring = params, restoring
	if restoring or (pending ~= nil and pending == self:wanted()) then return end
	self.asked = nil
end

function Videos:location()
	return self.args
end

function Videos:cancel()
	local pending = self.pending
	self.pending = nil
	if pending and pending.cancel then pending.cancel() end
end

-- A request cut short by leaving the page is made again on return.
function Videos:deactivate()
	if not self.pending then return end
	self:cancel()
	self.asked = nil
end

function Videos:loaded(rows, message, notice)
	if self.regular then rows = VideoFormat.regular(rows) end
	self.rows, self.message, self.notice = rows or {}, message, notice
	self.state = message and "error" or (#self.rows > 0 and "results" or "empty")
end

-- The answers Back and Forward return to, by what was asked. A window
-- rarely holds more than a few; past that the oldest go with the rest.
local ANSWERS = 12
function Videos:keep()
	local count = 0
	for _ in pairs(self.answers) do count = count + 1 end
	if count >= ANSWERS then self.answers = {} end
	self.answers[self.asked] = {rows = self.rows, message = self.message, notice = self.notice, state = self.state}
end

function Videos:before()
	local wanted, state, message = self:wanted()
	if wanted == nil then
		self:cancel()
		self.asked, self.rows, self.state, self.message, self.notice = nil, {}, state, message, nil
		return
	end
	if wanted == self.asked then return end
	local answer = self.restoring and self.answers[wanted]
	self.asked, self.restoring = wanted, nil
	self:cancel()
	if answer then
		self.rows, self.message, self.notice, self.state = answer.rows, answer.message, answer.notice, answer.state
		return
	end
	local pending = {}
	self.pending, self.rows, self.state, self.message, self.notice = pending, {}, "loading", nil, nil
	-- An answer given at once is drawn by the request being made now.
	local asking = true
	pending.cancel = self:fetch(function(rows, failure, notice)
		if self.pending ~= pending then return end
		self.pending = nil
		if failure and self.state == "results" and #self:list() > 0 then
			-- A later batch or metadata lookup failed. Keep the usable cards.
			self.notice = failure
		else
			self:loaded(rows, failure, notice)
			if not failure then self:keep() end
		end
		if not asking then self.app.refresh() end
	end, function(rows, notice)
		if self.pending ~= pending then return end
		self:loaded(rows, nil, notice)
		if not asking then self.app.refresh() end
	end)
	asking = false
end

-- The rows to show: a page whose models hide some of them (a dismissed
-- video) answers the rest.
function Videos:list()
	return self.rows
end

function Videos:data(state)
	local rows = self:list()
	local handlers = {}
	for _, row in ipairs(rows) do
		handlers["play-" .. row.id] = function(_, _, commandClick) self.app.play(row, rows, commandClick) end
	end
	local shown = self.state
	if self.pending and #rows == 0 then shown = "loading"
	elseif shown == "results" and #rows == 0 then shown = "empty" end
	return {
		state = shown, rows = rows, message = self.message, notice = self.notice,
		title = self.title and self:title() or nil, failure = state.error, handlers = handlers,
	}
end

return Videos
