local xml = require("ui.xml")
local Library = require("apps.photos.models.Library")
local Compression = require("apps.photos.helpers.Compression")
local LiveBatch = require("apps.photos.services.LiveBatch")
local SimilarReview = require("apps.photos.models.SimilarReview")
local ReviewStore = require("apps.photos.services.ReviewStore")
local Screen = require("apps.photos.controllers.Screen")
local Dashboard = require("apps.photos.controllers.Dashboard")
local Controller = {}
Controller.__index = Controller

function Controller.new(photos, format, platform)
	local ns = platform or require("ns")
	format = format or ns.localizedFormat
	local self = setmetatable({ns = ns, photos = photos or require("Photos"), library = Library.new(), stack = {},
		sessionSaved = 0}, Controller)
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
function Controller:drawHome() Dashboard.draw(self) end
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

function Controller:keptBoth()
	self.lastChange, self.showChange, self.emptyTrash = self.t("Both versions are still in Photos."), true, nil
end

function Controller:deleted(items, copies)
	-- Count only completed PhotoKit transactions. Library scans also include
	-- unrelated edits, iCloud downloads and copies whose originals were kept.
	local delta
	if copies then
		local original, compact = Compression.sizes(copies)
		if original then delta = original - compact end
	else
		local removed = Library.summary(items)
		if removed.known == removed.count then delta = removed.bytes end
	end
	self.lastChange = self.t(copies and "Originals replaced" or "Moved to Recently Deleted")
	if delta then
		-- A still photo can be larger than its source. Keep the net change
		-- so the session total never overstates the reduction in library size.
		self.sessionSaved = self.sessionSaved + delta
		if delta > 0 then
			self.lastChange = self.lastChange .. " · " .. (copies and self.t("%1$@ saved", self.size(delta)) or self.size(delta))
		end
	end
	self.showChange, self.emptyTrash = true, true
	if self.grid then self.grid:remove(items) end
	self:refresh()
end

function Controller:refresh()
	-- PhotoKit notifies the library after each committed group of stills.
	if self.savingBatch then self.refreshPending = true; return end
	self.refreshPending = nil
	local access = self.photos.status()
	self.freeSpace = self.photos.freeSpace()
	if self.cancelScan then self.cancelScan() end
	self.cancelScan, self.results, self.cache = nil, nil, nil
	if self.access ~= access then
		self.access = access
		self:popTo(self.home)
		self.library = Library.new()
		if access == "denied" or access == "restricted" then
			ReviewStore.new(self.photos.reviewPath()):clear()
			self.similar = nil
		end
	end
	local generation = {}
	self.generation = generation
	local allowed = access == "authorized" or access == "limited"
	if allowed and self.pendingConversion == nil then
		local journal = self:liveBatch()
		self.pendingConversion = journal and journal:recover() or false
	end
	self.opening = allowed
	Dashboard.draw(self)
	if not allowed then return end
	self.cancelScan = self.photos.scan(function(event)
		if self.generation ~= generation then return end
		if event.cached then
			self.cache = event
		else
			self.cache, self.opening = nil, false
			if event.reset then self.library = Library.new() end
			self.library:apply(event)
			if event.reset then
				self.similar = self.similar or SimilarReview.new(ReviewStore.new(self.photos.reviewPath()))
				if not (self.grid and self.grid.session) then
					self.similar:reconcile(self.library)
					self.results = #self.similar.groups > 0 and self.similar:summary() or nil
				end
			elseif event.done and self.similar and not (self.grid and self.grid.session)
				and self.similar:measure(self.library) then
				self.results = self.similar:summary()
			end
			if self.grid then self.grid:refresh() end
			if self.home.refs.scroll then self.ns.endRefreshing(self.home.refs.scroll) end
		end
		Dashboard.draw(self)
	end)
end

function Controller:createWindow()
	local config, refs = xml.renderFile("apps/photos/views/layouts/Window.etlua", {}, self.ns)
	local window = self.ns.Window(config)
	self.navigation = refs.navigation
	self.home = Screen.home(self, refs.home)
	self.home.resume = function()
		if self.showChange or self.home.dataPending ~= self.pendingConversion then Dashboard.draw(self) end
	end
	self.stack[1] = self.home
	self.stopObserving = self.photos.observe(function() self:refresh() end)
	self:refresh()
	return window
end
return Controller
