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
local Compression = require("apps.photos.controllers.Compression")
local Deletion = require("apps.photos.controllers.Deletion")
local HomeMotion = require("apps.photos.services.HomeMotion")
local GridView = require("apps.photos.services.GridView")

-- Navigation, access and scanning. The home screen and the grids are routes on
-- the page stack (pages/). Compression pushes its own screens over them
-- (controllers/Screen.lua): `stack` lists those, and while it is not empty
-- the page below is covered.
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
-- A covered page is asked again when it is uncovered.
function Controller:redraw() if self.pages and #self.stack == 0 then self.pages:refresh() end end
function Controller:liveBatch() return LiveBatch.new(self.photos) end

-- Draws the page again once no screen covers it.
function Controller:uncovered()
	if #self.stack == 0 then self.pages:uncovered() end
end

function Controller:popToRoot()
	if not self.pages then return end
	local covered = #self.stack > 0
	while #self.stack > 0 do self.stack[#self.stack]:dispose() end
	if #self.pages.entries > 1 then return self.pages:popToRoot() end
	if not covered then return end
	self.ns.popToPage(self.navigation, self.pages:top().screen)
	self.pages:refresh()
end

function Controller:alert(title, message)
	self.ns.confirm({title = title, message = message, destructive = self.t("Got it"), cancel = ""})
end

function Controller:confirm(title, message, label, action)
	self.ns.confirm({title = title, message = message, destructive = label, action = action, cancel = self.t("Cancel")})
end

function Controller:keptBoth() self.session:keptBoth() end

function Controller:deleted(items, copies)
	if copies then self.session:replaced(items, copies) else self.session:removed(items) end
	self:refresh()
end

-- What the routes see as `self.app`.
function Controller:services()
	local photos = self.photos
	return {
		text = self, motion = HomeMotion.new(self.ns), grid = GridView.new(self.ns), largeText = self.ns.accessibilityTextSize,
		alert = function(title, message) self:alert(title, message) end,
		authorize = function() photos.authorize(function() self:refresh() end) end,
		manageAccess = photos.manage,
		scan = function() self:refresh() end,
		openItem = function(item) Compression.detail(self, item) end,
		compress = function(items) Compression.batch(self, items) end,
		remove = function(owner, items, finished) Deletion.remove(self, owner, items, finished) end,
		locate = photos.locate, compareShots = photos.similar,
		previewHeight = function(fraction) return math.floor(self.ns.contentHeight(self.pages:top().screen) * fraction) end,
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
		self:redraw()
	end)
end

function Controller:refresh()
	-- PhotoKit notifies the library after each committed group of stills.
	if self.savingBatch then self.refreshPending = true; return end
	self.refreshPending = nil
	local session, access = self.session, self.photos.status()
	if self.cancelScan then self.cancelScan() end
	self.cancelScan = nil
	if session.access ~= access then self:popToRoot() end
	if session:open(access, self.photos.freeSpace()) and (access == "denied" or access == "restricted") then
		ReviewStore.new(self.photos.reviewPath()):clear()
	end
	local generation = {}
	self.generation = generation
	if session:allowed() and session.pendingConversion == nil then
		local journal = self:liveBatch()
		session.pendingConversion = journal and journal:recover() or false
	end
	self:redraw()
	if not session:allowed() then return end
	self.cancelScan = self.photos.scan(function(event)
		if self.generation ~= generation then return end
		session:scanned(event)
		if not event.cached then self:reviewSimilar(event) end
		self:redraw()
	end)
end

-- Bring the saved review up to date, unless it is open: its page does that
-- itself once the person stops scrolling.
function Controller:reviewSimilar(event)
	local session = self.session
	if event.reset and not session.review then
		session.review = SimilarReview.new(ReviewStore.new(self.photos.reviewPath()))
	end
	local review = session.review
	if not review or session.reviewing then return end
	if event.reset then
		review:reconcile(session.library)
		session.similar = nil
		if #review.groups > 0 then session:reviewed() end
	elseif event.done and review:measure(session.library) then session:reviewed() end
end

function Controller:createWindow()
	local config, refs = xml.renderFile("apps/photos/views/layouts/Window.etlua", {}, self.ns)
	self.navigation = refs.navigation
	-- Ask for access first: the page is drawn once, for the right state.
	self:refresh()
	self.pages = PageStack.new({ns = self.ns, navigation = self.navigation, host = refs.home,
		manifest = Manifest.load("apps/photos/app.xml"), routes = require("apps.photos.routes"),
		module = "apps.photos", viewsDir = "apps/photos/views/", services = self:services(), store = self.store})
	self.stopObserving = self.photos.observe(function() self:refresh() end)
	return self.ns.Window(config)
end
return Controller
