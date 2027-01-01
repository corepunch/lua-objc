local xml = require("ui.xml")
local Manifest = require("data.manifest")
local Model = require("data.model")
local PageStack = require("data.pagestack")
local Store = require("apps.photos.Store")
local Sessions = require("apps.photos.models.Session")
local LiveBatch = require("apps.photos.services.LiveBatch")
local SimilarReview = require("apps.photos.models.SimilarReview")
local ReviewStore = require("apps.photos.services.ReviewStore")
local Screen = require("apps.photos.controllers.Screen")
local Grid = require("apps.photos.controllers.Grid")
local Compression = require("apps.photos.controllers.Compression")
local HomeMotion = require("apps.photos.services.HomeMotion")

-- Navigation, access and scanning. The home screen is a route on the page
-- stack (pages/Home.lua). The screens over it are controllers that push
-- themselves (controllers/Screen.lua), so `stack` says what is in front.
local Controller = {}
Controller.__index = Controller

function Controller.new(photos, format, platform)
	local ns = platform or require("ns")
	format = format or ns.localizedFormat
	local self = setmetatable({ns = ns, photos = photos or require("Photos"), store = Model.bind(Store()), stack = {}}, Controller)
	self.session = Sessions:current()
	local strings = {}
	function self.number(value) return format("number", value) end
	function self.t(key, ...)
		if not strings[key] then strings[key] = format("key", key) end
		if select("#", ...) == 0 then return strings[key] end
		local args = {...}
		return (strings[key]:gsub("%%(%d+)%$@", function(i)
			local value = assert(args[tonumber(i)], "missing argument for " .. key)
			return type(value) == "number" and self.number(value) or value
		end))
	end
	function self.size(bytes)
		if not bytes then return "—" end
		-- Wrap the whole measurement together on narrow screens.
		return (format("size", bytes):gsub(" ", "\u{a0}"))
	end
	function self.compareSize(bytes) return bytes and format("compare", bytes) or "—" end
	function self.exactSize(bytes) return bytes and format("exact", bytes) or self.t("Size unknown") end
	function self.day(epoch) return epoch and format("day", epoch) or "" end
	function self.time(epoch) return epoch and format("time", epoch) or "" end
	function self.date(epoch) return epoch and format("date", epoch) or "" end
	function self.duration(s) return ("%d:%02d"):format(math.floor(s / 60), math.floor(s % 60)) end
	return self
end

function Controller:push(...) return Screen.push(self, ...) end
-- Any screen whose work changes what the home screen shows asks for it here.
function Controller:drawHome() if self.pages then self.pages:refresh() end end
function Controller:liveBatch() return LiveBatch.new(self.photos) end

function Controller:popTo(screen)
	if not screen or screen.closed or self.stack[#self.stack] == screen then return end
	while #self.stack > 1 and self.stack[#self.stack] ~= screen do self.stack[#self.stack]:dispose() end
	self.ns.popToPage(self.navigation, screen.page)
end

function Controller:alert(title, message)
	self.ns.confirm({title = title, message = message, destructive = self.t("Got it"), cancel = ""})
end

function Controller:confirm(title, message, label, action)
	self.ns.confirm({title = title, message = message, destructive = label, action = action, cancel = self.t("Cancel")})
end

function Controller:keptBoth() self.session:keptBoth() end

function Controller:deleted(items, copies)
	if copies then self.session:replaced(copies) else self.session:removed(items) end
	if self.grid then self.grid:remove(items) end
	self:refresh()
end

-- What the routes see as `self.app`.
function Controller:services()
	local photos = self.photos
	return {
		text = self, motion = HomeMotion.new(self.ns), largeText = self.ns.accessibilityTextSize,
		isFront = function() return self.stack[#self.stack] == self.home end,
		alert = function(title, message) self:alert(title, message) end,
		authorize = function() photos.authorize(function() self:refresh() end) end,
		manageAccess = photos.manage,
		scan = function() self:refresh() end,
		openItem = function(item) Compression.detail(self, item) end,
		openGroup = function(rule) Grid.open(self, rule) end,
		chooseFiles = function() Grid.choose(self) end,
		resumeConversion = function() Compression.resume(self) end,
		discardConversion = function() self:discardConversion() end,
	}
end

function Controller:discardConversion()
	if self.savingBatch then return end
	local t = self.t
	local label = t("Discard Prepared Copies")
	self:confirm(label, t("This removes the temporary copies. Your originals and any copies already saved in Photos will stay there."), label, function()
		if self.savingBatch then return end
		local journal, err = self:liveBatch()
		if not journal then return self:alert(label, err) end
		local ok, message = journal:discard()
		if not ok then return self:alert(label, message) end
		self.session.pendingConversion = false
		self:drawHome()
	end)
end

function Controller:refresh()
	-- PhotoKit notifies the library after each committed group of stills.
	if self.savingBatch then self.refreshPending = true; return end
	self.refreshPending = nil
	local session, access = self.session, self.photos.status()
	if self.cancelScan then self.cancelScan() end
	self.cancelScan = nil
	if session.access ~= access then self:popTo(self.home) end
	if session:open(access, self.photos.freeSpace()) and (access == "denied" or access == "restricted") then
		ReviewStore.new(self.photos.reviewPath()):clear()
		self.similar = nil
	end
	local generation = {}
	self.generation = generation
	if session:allowed() and session.pendingConversion == nil then
		local journal = self:liveBatch()
		session.pendingConversion = journal and journal:recover() or false
	end
	self:drawHome()
	if not session:allowed() then return end
	self.cancelScan = self.photos.scan(function(event)
		if self.generation ~= generation then return end
		session:scanned(event)
		if not event.cached then
			self:reviewSimilar(event)
			if self.grid then self.grid:refresh() end
		end
		self:drawHome()
	end)
end

-- Bring the saved review up to date, unless it is open: its screen does
-- that itself once the person stops scrolling.
function Controller:reviewSimilar(event)
	local session, reviewing = self.session, self.grid and self.grid.session
	if event.reset then
		self.similar = self.similar or SimilarReview.new(ReviewStore.new(self.photos.reviewPath()))
		if not reviewing then
			self.similar:reconcile(session.library)
			session.similar = #self.similar.groups > 0 and self.similar:summary() or nil
		end
	elseif event.done and self.similar and not reviewing and self.similar:measure(session.library) then
		session.similar = self.similar:summary()
	end
end

function Controller:createWindow()
	local config, refs = xml.renderFile("apps/photos/views/layouts/Window.etlua", {}, self.ns)
	self.navigation = refs.navigation
	-- Ask for access first: the page is drawn once, for the right state.
	self:refresh()
	self.pages = PageStack.new({ns = self.ns, navigation = self.navigation, host = refs.home,
		manifest = Manifest.load("apps/photos/app.xml"), routes = require("apps.photos.routes"),
		module = "apps.photos", viewsDir = "apps/photos/views/", services = self:services(), store = self.store})
	self.home = {page = self.pages:top().screen, resume = function() self:drawHome() end}
	self.stack[1] = self.home
	self.stopObserving = self.photos.observe(function() self:refresh() end)
	return self.ns.Window(config)
end
return Controller
