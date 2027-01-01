local ns = require("AppKit")
local xml = require("ui.xml")
local Model = require("data.model")
local Routes = require("data.routes")
local Location = require("data.location")
local PageController = require("data.pagecontroller")
local Navigation = require("apps.youtube.controllers.Navigation")
local Player = require("apps.youtube.controllers.watch.Player")
local Sheets = require("apps.youtube.controllers.Sheets")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")

-- One window (a native tab) of Video Browser. It shows the pages of app.xml
-- from their routes (lua/data/routes.lua), one at a time, in the page
-- controller the framework gives every page; keeps where the window has been,
-- as a browser keeps its URLs (lua/data/location.lua); and derives the
-- title, the toolbar and the sidebar's selection from the page just drawn.
-- The watch page is the window's player, shown over the page it was opened
-- from.
--
-- Each window builds its own pages: what a person searched for or scrolled
-- to in one tab is that tab's.
local Tab = {}
Tab.__index = Tab

local MODULE = "apps.youtube"
local VIEWS = "apps/youtube/views/"
local LAYOUT = VIEWS .. "layouts/Window.etlua"
-- The location of the watch page, which is not a route.
local WATCH = "/watch/"

-- A toolbar description as text: two requests that describe the same
-- toolbar leave the window's items alone.
local function describe(value)
	if type(value) ~= "table" then return tostring(value) end
	local names, parts = {}, {}
	for name in pairs(value) do table.insert(names, name) end
	table.sort(names)
	for _, name in ipairs(names) do table.insert(parts, name .. "=" .. describe(value[name])) end
	return "{" .. table.concat(parts, ",") .. "}"
end

function Tab.new(root)
	local self = setmetatable({
		root = root, scope = ns.Scope.new(), requests = {}, played = {}, history = {}, position = 0, rows = {},
	}, Tab)
	local function confirm(options, buttons)
		return ns.Alert({title = options.title, message = options.message, parent = self.window, buttons = buttons})
	end
	-- Every page's `self.app`: the app's services, and what only this
	-- window can do.
	self.app = setmetatable({
		waiting = {},
		show = function(id, params) self:show(id, params) end,
		back = function() self:back() end,
		play = function(row, queue, commandClick) self:openVideo(row, queue, commandClick) end,
		refresh = function() self:refresh() end,
		perform = function(name, ...) return self:perform(name, ...) end,
		suggestions = function(video) return self:suggestions(video) end,
		confirm = function(options) return confirm(options, {"Cancel", options.confirm}) == 2 end,
		alert = function(options) confirm(options) end,
		-- A sheet is a form: confirming it posts to the page's action `action`.
		askName = function(options, action)
			self.sheets:askName(options, function(name) self:perform(action, name) end)
		end,
		editGroup = function(group, channels, action)
			self.sheets:editGroup(group, channels, function(name, ids) self:perform(action, group.id, name, ids) end)
		end,
	}, {__index = root.services})
	-- The window's own actions, then a page of the manifest by its id, then
	-- the actions of the page being shown: what the toolbar, the sidebar and
	-- the menu bar name.
	self.actions = setmetatable({
		close = function() root:closeTab(self) end,
		back = function() self:back() end,
		canGoBack = function() return self.position > 1 end,
		forward = function() self:forward() end,
		canGoForward = function() return self.position < #self.history end,
		browse = function() self:show(root.manifest.startup) end,
		searchPage = function() self:searchPage() end,
		-- Return in the collapsed sidebar's field is what leaves the page or
		-- the video; typing in it does not.
		submitQuickSearch = function(command, field)
			if command ~= "submit" then return false end
			local query = field.stringValue:match("^%s*(.-)%s*$")
			if query ~= "" then self:show("search", {query = query}) end
			return true
		end,
	}, {__index = function(_, name)
		if root.manifest.pages[name] then return function() self:show(name) end end
		return self.page and self.page.actions[name]
	end})
	return self
end

-- The window's description; the root controller makes the window from it.
function Tab:configuration()
	local root = self.root
	local config, refs = xml.renderFile(LAYOUT, {resources = root.resources, actions = self.actions, toolbar = {}}, ns)
	self.pages, self.host, self.watchHost = refs.pages, refs.results, refs.watch
	self.navigation = Navigation.new(root.manifest, root.resources, function(id) self:show(id) end, self.actions.account)
	config.sidebar = self.navigation.view
	self.sheets = Sheets.new(function() return self.window end, root.resources, root.store)
	return config
end

function Tab:attach(window)
	self.window = window
end

-- The page `id` of this window, built from its route the first time.
function Tab:request(id)
	local entry = self.root.manifest.pages[id] or error("Video Browser has no page " .. tostring(id), 0)
	if not self.requests[id] then
		self.requests[id] = Routes.page(Routes.find(self.root.routes, entry), entry, self.app, MODULE)
	end
	return self.requests[id], entry
end

-- Shows page `id` at `params`, as a browser opens a URL: the page says where
-- it then is, and that is the visit Back returns to. `restoring` is Back or
-- Forward arriving at a visit already made.
function Tab:show(id, params, restoring)
	local request, entry = self:request(id)
	self:hideVideo()
	self.restoring = restoring
	self.app.waiting = {}
	if request.focus then request:focus(params or {}, restoring) end
	if self.destination == id and self.page then
		self:refresh()
	else
		self:disposePage()
		self.destination, self.pageScope = id, ns.Scope.new()
		self.page = PageController.new({page = entry, request = request, ns = ns, viewsDir = VIEWS,
			resources = self.root.resources, store = self.root.store, backend = self.root.backend,
			located = function(where) self:located(entry, where) end,
			presented = function(data) self:presented(entry, data) end})
		ns.Scope.withScope(self.pageScope, function() self.page:mount(self.host) end)
	end
	self.restoring = nil
end

function Tab:disposePage()
	if not self.page then return end
	self.page:dispose()
	self.pageScope:dispose()
	self.page, self.pageScope = nil, nil
end

-- Asks the page again: work it started has answered, or the rows it shows
-- changed.
function Tab:refresh()
	local page = self.page
	if page then ns.Scope.withScope(self.pageScope, function() page:update(page.state) end) end
end

-- Runs the action `name` of the page being shown, as the view would.
function Tab:perform(name, ...)
	local action = self.page and self.page.actions[name]
	if action then return action(...) end
end

function Tab:go(location, restoring)
	local video = location:sub(1, #WATCH) == WATCH and location:sub(#WATCH + 1)
	if video then return self:watch(video, restoring) end
	local id, params = Location.parse(location, self.root.manifest.pages)
	self:show(id, params, restoring)
end

-- Records where the window is. A new location is a visit and drops the
-- visits Forward would have returned to; one reached by Back or Forward
-- takes its entry's place.
function Tab:visit(location, restoring)
	if self.history[self.position] == location then return end
	if restoring and self.position > 0 then
		self.history[self.position] = location
		return
	end
	for index = #self.history, self.position + 1, -1 do table.remove(self.history, index) end
	table.insert(self.history, location)
	self.position = #self.history
end

function Tab:back()
	if self.position <= 1 then return end
	self.position = self.position - 1
	self:go(self.history[self.position], true)
end

function Tab:forward()
	if self.position >= #self.history then return end
	self.position = self.position + 1
	self:go(self.history[self.position], true)
end

-- The page was drawn at `where`. A page under the player moves nothing.
function Tab:located(entry, where)
	if self.destination ~= entry.id or self.watching then return end
	self:visit(Location.format(entry, where), self.restoring)
end

-- The page was drawn with `data`: the window's title, toolbar and sidebar
-- selection follow from it. While a video plays they are the player's.
function Tab:presented(entry, data)
	self.rows = data.rows or {}
	if self.watching then return end
	local window = self.window
	window.title = data.title or entry.title
	self:updateToolbar(data)
	self.navigation:select(entry.attrs.within or entry.id)
	if data.focus and self.page.refs[data.focus] then window:focus(self.page.refs[data.focus]) end
	window:validateToolbar()
end

-- `data.toolbar` is the page's own toolbar beside Back: `view`, its template,
-- and what that template reads. `replaces = "search"` leaves out the
-- field a collapsed sidebar puts at the trailing edge. It is made again only when it changes, so a
-- field keeps what a person is typing; `data.fields` is the text of its
-- fields by id, set when the page's text changes.
function Tab:updateToolbar(data)
	local toolbar, fields = data.toolbar or {}, data.fields or {}
	local key = describe(toolbar)
	if key ~= self.toolbarKey then
		self.toolbarKey = key
		if self.toolbarScope then self.toolbarScope:dispose() end
		self.toolbarScope = ns.Scope.new()
		ns.Scope.withScope(self.toolbarScope, function()
			local items, refs = xml.toolbarFile(LAYOUT,
				{resources = self.root.resources, actions = self.actions, toolbar = toolbar}, ns)
			self.window:updateToolbar(items)
			self:keepFields(items, refs)
		end)
	end
	for id, text in pairs(fields) do
		if self.toolbarFields[id] ~= text then
			self.toolbarRefs[id].stringValue = text
			self.toolbarFields[id] = text
		end
	end
end

-- The window keeps a field both toolbars have, with what a person is typing
-- in it: that field, not the one just described, is what its name means.
function Tab:keepFields(items, refs)
	local shown, texts = {}, {}
	for _, item in ipairs(self.window.toolbar.items) do shown[item.itemIdentifier] = item.searchField end
	for _, item in ipairs(items) do
		for name, ref in pairs(refs) do
			local field = shown[item.id]
			if field and ref == item.view then
				if self.toolbarRefs and self.toolbarRefs[name] == field then texts[name] = self.toolbarFields[name] end
				refs[name] = field
			end
		end
	end
	self.toolbarRefs, self.toolbarFields = refs, texts
end

-- The search field of a collapsed sidebar, when the toolbar shows it.
function Tab:quickSearch()
	for _, item in ipairs(self.window.toolbar.items) do
		if item.itemIdentifier == "quickSearch" then return item.searchField end
	end
end

-- Find: the field in the toolbar when there is one, over whatever is shown.
-- Otherwise Home's, leaving a playing video; a search already open under the
-- video keeps its results.
function Tab:searchPage()
	local field = self:quickSearch()
	if field then return self.window:focus(field) end
	if self.destination ~= "home" and self.destination ~= "search" then
		self:show("home")
	elseif self.watching then
		self:hideVideo()
		self:refresh()
	end
	self.window:focus(self.toolbarRefs.query)
end

-- Plays `video`, opened from the list `queue` (the rows of the page being
-- shown when omitted): what is suggested beside it and which Shorts flank it.
function Tab:play(video, queue)
	self.played[video.id] = {video = video, queue = queue or self.rows}
	self:watch(video.id)
end

function Tab:openVideo(video, queue, commandClick)
	local target = commandClick and self.root:newTab(self, {background = true}) or self
	target:play(video, queue)
end

-- Shows the player on a video this window played.
function Tab:watch(id, restoring)
	local played = self.played[id]
	if not played then return end
	if not self.player then self.player = Player.new(self) end
	local arriving = not self.watching
	self.watching = true
	-- Keep the document title for native tabs and the Window menu.
	self.window.title = played.video.title
	-- The page underneath keeps its toolbar to itself.
	if arriving then self:updateToolbar({}) end
	self.player:display(played.video, played.queue, restoring)
	if arriving then
		self.pages:selectTab(1)
		self.navigation:select(nil)
	end
	self:visit(WATCH .. id, restoring)
	self.window:validateToolbar()
end

function Tab:hideVideo()
	if not self.watching then return end
	self.watching = false
	self.pages:selectTab(0)
end

function Tab:suggestions(id)
	local played = self.played[id]
	return played and VideoFormat.suggestions(played.queue, id) or {}
end

-- The account's rows, or what is kept on this Mac, changed.
function Tab:libraryChanged()
	self:refresh()
	if self.player then self.player:updateBar() end
end

-- The backend answered a write; `message` is why it refused one, which is
-- undone in the store already.
function Tab:remoteChanged(message)
	local page = self.page
	if page then ns.Scope.withScope(self.pageScope, function() page:remoteChanged(message) end) end
	if not self.player then return end
	self.player:updateBar()
	if message and self.watching then self.player:showMessage(message) end
end

function Tab:close()
	self.sheets:dismiss()
	if self.toolbarScope then self.toolbarScope:dispose() end
	if self.player then self.player:close() end
	self.player = nil
	self:disposePage()
	self.history, self.position = {}, 0
	self.scope:dispose()
end

-- Code enters a window through these methods: each runs with the app's
-- store bound (lua/data/model.lua).
for name, method in pairs(Tab) do
	if type(method) == "function" and name ~= "new" then
		Tab[name] = function(self, ...)
			Model.bind(self.root.store)
			return method(self, ...)
		end
	end
end

return Tab
