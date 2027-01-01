_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local Controller = require("apps.photos.Controller")
local Model = require("data.model")
local Routes = require("data.routes")
local Home = require("apps.photos.routes").home
local views = "apps/photos/views/"
local ns = setmetatable({platform = "UIKit"}, {__index = function(_, key)
	return function(props) return {kind = key, props = props} end
end})
local effects, counters, dissolve = {}, {}
local largeText = false
function ns.accessibilityTextSize() return largeText end
local filterControl
function ns.Picker(props)
	if props.options and props.options[1] == "All" then filterControl = props end
	return {kind = "Picker", props = props}
end
function ns.setGridTitle(grid, page, title, offset, distance)
	page.compact = {grid = grid, title = title, offset = offset, distance = distance}
end
function ns.gridPosition(grid)
	if grid.visible then return table.unpack(grid.visible) end
end
function ns.reloadGrid(grid, counts, section, item, offset)
	if section then
		assert(counts[section] and item <= counts[section])
		grid.visible = {section, item, offset}
	end
end
local removal
function ns.removeGridItems(grid, counts, removed)
	t.expect(grid ~= nil, "removal requires a mounted grid")
	removal = {counts = counts, removed = removed}
end
function ns.animateLayer(view, property, options)
	t.expect(view ~= nil, "one-shot effect requires a mounted view")
	table.insert(effects, {property = property, options = options})
end
function ns.animateByteCount(view, bytes, prefix, suffix, duration)
	t.expect(view ~= nil, "counter requires a mounted label")
	counters[view] = {bytes = bytes, prefix = prefix, suffix = suffix, duration = duration}
end
function ns.crossDissolve(view, duration) dissolve = {view = view, duration = duration} end
local pending, deleted, permission, updates, defer, locating
local reviewPath = os.tmpname()
local photos = {
	reviewPath = function() return reviewPath end,
	status = function() return permission end,
	available = function() return true end,
	supports = function() return true end,
	authorize = function(cb) permission = "limited"; cb() end,
	manage = function() end,
	scan = function(cb) updates = cb; return function() end end,
	similar = function(ids, cb) pending = cb; return function() pending = nil end end,
	delete = function(ids, cb)
		deleted = ids
		if defer then defer = cb else cb(true) end
	end,
	locate = function(ids, cb) locating = {ids = ids, finish = cb}; return function() locating = nil end end,
	freeSpace = function() return 13400000000 end,
}
local app = Controller.new(photos, function(_, value) return tostring(value) end, ns)
local localized = Controller.new(photos, function() return "52,5 МБ" end, ns)
t.assertEqual(localized.size(52500000), "52,5\u{a0}МБ", "keep the unit with the amount when a label wraps")
local recoveries = 0
function app:liveBatch()
	return {recover = function() recoveries = recoveries + 1; return false end}
end
local function screen(name, cleanup)
	local self = {name = name, page = {}}
	function self:bar(title, items, actions)
		self.title, self.barActions = title, actions
		self.toolbarItems = xml.toolbarFile(views .. "layouts/Toolbar.etlua", {items = items, actions = actions}, ns)
	end
	function self:update(data)
		local desc = xml.describeFile(views .. name .. ".etlua", data)
		xml.validateActions(desc)
		local root, refs = xml.renderDescription(desc, ns)
		-- The renderer only retains refs for native userdata. Use the same
		-- declarative IDs to observe effects on this headless platform.
		local function index(nodes)
			for _, node in ipairs(nodes) do
				if node.attrs and node.attrs.id then refs[node.attrs.id] = node.attrs end
				if node.children then index(node.children) end
			end
		end
		if name == "pages/Home" or name == "pages/Grid" then index(xml.parse(desc.source)) end
		-- The retained grid keeps its position when the note below it changes.
		if refs.grid then
			if self.refs and self.refs.grid then refs.grid.visible = self.refs.grid.visible end
			root = root.props[1]
		end
		if refs.scroll then
			function refs.scroll:scrollTo(target, animated) app.scrolled = {target, animated} end
		end
		self.data, self.refs, self.root = data, refs, root
		return refs
	end
	function self:toolbar() end
	function self:close() self:dispose() end
	function self:previewHeight() return 480 end
	function self:dispose()
		if cleanup then cleanup() end
		self.closed = true
		table.remove(app.stack)
	end
	app.stack[#app.stack + 1] = self
	return self
end
function app:push(_, name, cleanup) return screen(name, cleanup) end
function app:confirm(_, _, _, action) self.confirmed = action end
-- The home route, asked and drawn as the page stack does, so a test can read
-- the data and the references of its last draw.
local home = screen(Home.view)
app.home = home
local page = Routes.page(Home, {id = "home"}, app:services(), "apps.photos")
app.pages = {}
function app.pages:refresh()
	Model.bind(app.store)
	page:before()
	local data = page:data({})
	local handlers = data.handlers or {}
	data.handlers = nil
	data.actions = setmetatable({}, {__index = function(_, name)
		local method = handlers[name] or page[name]
		return type(method) == "function" and function(...)
			method(page, ...)
			self:refresh()
		end or nil
	end})
	home:bar(data.navigationTitle, data.items, data.actions)
	page:rendered(home:update(data))
end
permission = "notDetermined"
app:refresh()
t.expect(home.data.welcome and home.data.request)
home.data.actions.request()
t.expect(home.data.limited)
t.assertEqual(home.refs.sessionSavings.text, "Removed this session · 0 bytes")
t.assertEqual(home.refs.freeSpace.text, "Free on iPhone · 13400000000", "show the space iOS reports")
t.expect(not home.refs.lastChange)
t.assertEqual(recoveries, 1)
app:refresh()
t.assertEqual(recoveries, 1, "library updates must not prune a running conversion")
t.assertEqual(home.data.largeText, false)
local now = os.time()
local function photo(id, bytes)
	return {id = id, width = 3000, height = 2200, bytes = bytes, date = now, modified = now, duration = 0}
end
updates({cached = 1, total = 3, photos = {count = 1, bytes = 4000}, videos = {count = 0, bytes = 0}})
t.assertEqual(home.data.card.percent, "33%")
t.assertEqual(home.refs.railSheen.addsParentWidth, "true")
t.assertEqual(home.refs.storageShare.duration, "0.28")
t.expect(home.refs.frontPrint.running == "true" and home.refs.backPrint.running == "true")
t.assertEqual(home.refs.scanLight.duration, home.refs.railSheen.duration)
t.assertEqual(counters[home.refs.totalBytes].bytes, 4000)
t.assertEqual(counters[home.refs.photoBytes].prefix, "Photos ")
t.assertEqual(home.refs.scanCheck, nil)
t.assertEqual(home.data.card.track, "#FFFFFF38")
updates({reset = true, items = {photo("a", 3210000), photo("b", 4000), photo("c")}, checked = 2, total = 3})
t.assertEqual(home.data.highlights[1].id, "a")
t.assertEqual(home.refs.storageShare.duration, "0.56")
t.expect(home.toolbarItems[2].menuItems[1].items[1].action ~= nil, "navigation menu opens a category")
home.data.actions["category.photos"]()
local grid = app.grid
local list = grid.screen
t.assertEqual(list.root.kind, "SectionedGrid")
t.assertEqual(list.page.compact.grid, list.refs.grid)
t.assertEqual(list.page.compact.distance, 22)
t.assertEqual(list.page.compact.offset, 28)
t.assertEqual(list.root.props.cell(1,1).kind, "ZStack")
list.root.props.header(1)
list.barActions.oldest()
list.barActions.size()
list.root.props.onLongPress(1,1)
t.assertEqual(grid.selected[1].id, "a")
t.assertEqual(list.page.compact.distance, 0)
local _, picked = list.root.props.cell(1,1)
t.expect(picked, "a selected cell announces its selection")
local oldRail, before = home.refs.storageRail, #effects
updates({items = {photo("c", 5200000)}, checked = 3, done = true})
t.expect(oldRail and dissolve.view == home.refs.storageRail, "the finished rail fades in")
t.assertEqual(dissolve.duration, 0.34)
t.assertEqual(#effects, before + 2, "the completion badge fades in and springs to rest")
t.assertEqual(effects[#effects].options.damping, 0.72)
t.expect(home.refs.backPrint.running == "false" and home.refs.frontPrint.running == "false")
t.expect(home.refs.scanCheck and not home.refs.railSheen and not home.refs.scanLight)
t.assertEqual(home.refs.storageShare.duration, "0")
updates({items = {}, checked = 3, done = true})
t.assertEqual(#effects, before + 2, "no repeat on an unchanged completed dashboard")
t.assertEqual(home.data.card.track, "white")
t.assertEqual(home.data.card.fraction, 0, "finished rail shows video share instead of progress")
t.assertEqual(grid.groups[1][1].id, "a", "membership and order freeze during selection")
list.barActions.select()
t.assertEqual(grid.groups[1][1].id, "c", "selection exit uses newest measurement")
list.root.props.onLongPress(1,1)
list.root.props.onSelect(1,2)
local depth = #app.stack
locating.finish({a = true, c = false})
t.expect(list.data.note:find("about 3210000", 1, true), "only originals on this iPhone free its space")
defer = true
list.barActions.remove()
t.assertEqual(#deleted, 2, "one tap goes straight to the iOS confirmation")
t.assertEqual(app.confirmed, nil, "the app does not ask a second time")
t.assertEqual(#app.stack, depth)
list.root.props.onSelect(1, 3)
t.assertEqual(#grid.selected, 2, "the selection is fixed while iOS asks")
defer(false)
t.assertEqual(#grid.selected, 2, "declining in iOS keeps the selection")
t.assertEqual(removal, nil)
defer = nil
list.barActions.remove()
t.assertEqual(app.stack[#app.stack], list, "deleting stays on the same screen")
t.assertEqual(removal.counts[1], 1)
t.assertEqual(table.concat(removal.removed[1], ","), "1,2")
t.expect(not grid.selecting, "selection ends after deleting, as in Photos")
t.expect(list.data.note:find("Moved to Recently Deleted", 1, true))
t.assertEqual(home.refs.sessionSavings.text, "Removed this session · 8410000")
t.assertEqual(home.refs.lastChange.text, "Moved to Recently Deleted · 8410000")
t.expect(home.refs.emptyTrash, "explain when the space is freed")
t.assertEqual(#grid.groups[1], 1)
updates({reset = true, items = {photo("b", 4000)}, checked = 1, total = 1, done = true})
t.expect(grid.pending, "a library update cannot interrupt the removal")
list.root.props.onSettled()
t.expect(not grid.pending and not grid.removing)
list.root.props.onLongPress(1,1)
t.expect(not list.data.note, "a new selection replaces the last result")
locating.finish({b = false})
t.expect(list.data.note:find("only in iCloud", 1, true))
list:dispose()

local clip = photo("clip", 62000000)
clip.video, clip.duration = true, 78
updates({reset = true, items = {photo("small", 9000), clip, photo("large", 14000)}, checked = 3, done = true})
t.expect(app.scrolled[1] == "top" and not app.scrolled[2])
t.assertEqual(home.refs.sessionSavings.text, "Removed this session · 8410000", "a rescan preserves the session")
t.assertEqual(home.data.highlights[1].badge, "1:18")
t.expect(home.refs.optimize and home.refs.highlight3 and home.refs["category.photos"] and home.refs["category.videos"])
home.data.actions.highlight1()
local largest = app.stack[#app.stack]
t.assertEqual(largest.data.item.id, "clip")
t.expect(largest.data.canPrepare)
largest:close()
home.data.actions.optimize()
local picker = app.grid
local pick = picker.screen
t.expect(picker.picking and picker.selecting and picker.mixed)
t.expect(not pick.barActions.remove, "the optimizer never offers to delete a selection")
pick.root.props.header(1)
pick.root.props.onSelect(1,1)
t.expect(filterControl ~= nil, "the optimizer offers a media filter for mixed libraries")
filterControl.action(1)
t.assertEqual(#picker.groups[1], 2)
t.assertEqual(picker.selected[1].id, "clip", "selecting a type keeps picks outside that type")
pick.root.props.onSelect(1,1)
filterControl.action(2)
t.assertEqual(#picker.groups[1], 1)
t.assertEqual(#picker.selected, 2)
t.assertEqual(picker.selected[2].id, "large")
pick.barActions.next()
local batch = app.stack[#app.stack]
t.assertEqual(batch.name, "pages/Batch")
t.expect(batch.data.choosing)
batch:dispose()
updates({items = {photo("fresh", 75000)}, checked = 4, done = true})
t.assertEqual(#picker.source, 3, "pending results cannot change the active selection")
pick.barActions.clear()
t.assertEqual(#picker.source, 4, "clearing applies pending results")
t.assertEqual(#picker.selected, 0)
pick.barActions.next()
t.assertEqual(app.stack[#app.stack], pick, "empty picks cannot start work")
pick.root.props.onSelect(1,1)
pick.barActions.next()
local single = app.stack[#app.stack]
t.assertEqual(single.name, "pages/Detail", "one file goes straight to the comparison")
t.assertEqual(single.data.item.id, "clip")
single:dispose()
pick:dispose()

updates({reset = true, items = {}, done = true})
t.expect(home.data.empty and not home.refs.optimize and not home.refs.highlights)
local function shots()
	return {photo("s1", 1250000), photo("s2", 1250001), photo("s3", 9), photo("s4"), photo("s5", 3), photo("s6", 4)}
end
updates({reset = true, items = shots(), checked = 6, done = true})
home.data.actions["category.similar"]()
pending({checked = 6, total = 6, skipped = 0, groups = {{"s5", "s6"}, {"s1", "s2"}, {"s3", "s4"}}})
local similar = app.grid
t.assertEqual(similar.groups[1][1].id, "s1", "the largest series comes first")
t.assertEqual(similar.groups[3][1].id, "s5")
t.assertEqual(similar.screen.root.props.columns, 4)
t.assertEqual(app.session.similar.count, 6)
t.assertEqual(#similar.selected, 0)
similar.screen.root.props.onSelect(1,2)
similar.screen.root.props.onLongPress(1,1)
local pager = app.stack[#app.stack]
t.assertEqual(pager.title, "Frame 1 of 2")
pager.root.props.cell(1,1)
pager.root.props.onPage(1,2)
pager.barActions.toggle()
t.assertEqual(#similar.selected, 0)
t.assertEqual(pager.title, "Frame 2 of 2")
app:popTo(similar.screen)
similar.screen.refs.grid.visible = {2, 1, -18.5}
similar.screen.root.props.onSettled()
similar.screen.root.props.onSelect(2, 2)
t.expect(not similar.screen.barActions.search, "refresh cannot discard a selection")
app:popTo(home)
t.assertEqual(pending, nil)
home.data.actions["category.similar"]()
t.assertEqual(pending, nil, "returning from the dashboard doesn't compare the same shots")
t.assertEqual(app.grid.selected[1].id, "s4")
t.assertEqual(app.grid.screen.refs.grid.visible[1], 2)
app:popTo(home)
-- Simulate relaunch, with one earlier pair no longer accessible in Photos.
app.similar = nil
largeText = true
local remaining = shots()
table.remove(remaining, 1)
updates({reset = true, items = remaining, checked = 5, done = true})
t.assertEqual(app.session.similar.count, 4)
t.assertEqual(home.data.largeText, true)
t.assertEqual(home.refs.optimize.title, "Choose Files")
t.expect(not home.refs.frontPrint and not home.refs.scanCheck, "accessibility sizes omit decorative artwork")
home.data.actions.optimize()
local accessiblePicker = app.grid.screen
t.assertEqual(accessiblePicker.root.props.header(1).kind, "VStack")
accessiblePicker.root.props.onSelect(1,1)
accessiblePicker.barActions.next()
t.assertEqual(app.stack[#app.stack].name, "pages/Detail")
app:popTo(home)
home.data.actions["category.similar"]()
local restored = app.grid
t.assertEqual(pending, nil, "relaunch restores a completed search")
t.assertEqual(restored.groups[1][1].id, "s3")
t.assertEqual(restored.selected[1].id, "s4")
t.assertEqual(restored.screen.refs.grid.visible[1], 1)
t.assertEqual(restored.screen.refs.grid.visible[3], -18.5)
restored.screen.refs.grid.dragging = true
updates({reset = true, items = remaining, checked = 5, done = true})
t.expect(restored.pending, "a foreground inventory waits for the user's scroll")
restored.screen.refs.grid.dragging = false
restored.screen.root.props.onSettled()
t.assertEqual(restored.selected[1].id, "s4")
t.assertEqual(restored.screen.refs.grid.visible[3], -18.5)
t.assertEqual(pending, nil)
restored.screen.root.props.onLongPress(1,2)
t.assertEqual(app.stack[#app.stack].title, "Frame 2 of 2")
app.stack[#app.stack].barActions.remove()
t.assertEqual(app.stack[#app.stack], restored.screen, "deleting while comparing returns to the series")
t.assertEqual(removal.removed[1], true, "a series with one shot left goes away whole")
t.assertEqual(#removal.removed[2], 0)
t.assertEqual(removal.counts[1], 2)
t.assertEqual(deleted[1], "s4")
t.assertEqual(#restored.selected, 0)
t.assertEqual(restored.groups[1][1].id, "s5", "a completed pair advances to the next group")
restored.screen.root.props.onSettled()
app:popTo(home)
app.similar = nil
updates({reset = true, items = shots(), checked = 6, done = true})
home.data.actions["category.similar"]()
t.assertEqual(#app.grid.groups, 1, "a stale inventory can't bring back committed deletions")
t.assertEqual(app.grid.groups[1][1].id, "s5")
app.grid.screen.barActions.search()
app:popTo(home)
home.data.actions["category.similar"]()
t.assertEqual(pending, nil, "leaving an unfinished recheck preserves the review")
app.grid.screen.barActions.search()
local empty = app.grid.screen
t.expect(empty.root.props.loading)
pending({checked = 2, total = 2, skipped = 0, groups = {}})
t.assertEqual(empty.title, "")
t.assertEqual(empty.root.props.style, "system")
t.assertEqual(empty.root.props.title, "No similar shots found")
app:popTo(home)
local original = photo("source", 9000000)
app:deleted({original}, {{item = original, bytes = 1000000}})
t.assertEqual(home.refs.sessionSavings.text, "Removed this session · 16410000")
t.assertEqual(home.refs.lastChange.text, "Originals replaced · 8000000 saved")
app:deleted({photo("unknown")}, {{item = photo("unknown"), bytes = 1000}})
t.assertEqual(home.refs.lastChange.text, "Originals replaced")
t.assertEqual(app.session.saved, 16410000, "unknown sizes do not produce estimated savings")
app:keptBoth()
app:refresh()
t.assertEqual(home.refs.lastChange.text, "Both versions are still in Photos.")
t.assertEqual(home.refs.sessionSavings.text, "Removed this session · 16410000")
app:deleted({original}, {{item = original, bytes = 9200000}})
t.assertEqual(app.session.saved, 16210000, "larger stills offset savings from earlier replacements")
t.assertEqual(home.refs.lastChange.text, "Originals replaced")
t.assertEqual(Controller.new(photos, tostring, ns).session.saved, 0)
permission = "denied"
app:refresh()
t.expect(home.data.welcome and not home.data.request)
t.assertEqual(#app.session.library.items, 0)
t.expect(not io.open(reviewPath, "rb"))


-- The comparison deletes the frame on screen, never picks made elsewhere.
permission = "authorized"
app.similar = nil
app:refresh()
updates({reset = true, items = {photo("p1", 40), photo("p2", 30), photo("p3", 20), photo("q1", 5), photo("q2", 5)}, checked = 5, done = true})
home.data.actions["category.similar"]()
pending({checked = 5, total = 5, skipped = 0, groups = {{"p1", "p2", "p3"}, {"q1", "q2"}}})
local series = app.grid
series.screen.root.props.onSelect(2, 1)
series.screen.root.props.onLongPress(1, 3)
local frames = app.stack[#app.stack]
frames.barActions.remove()
t.assertEqual(table.concat(deleted, ","), "p3")
t.assertEqual(app.stack[#app.stack], frames, "the comparison stays open while shots remain")
t.assertEqual(frames.title, "Frame 2 of 2", "deleting the last frame shows the one before it")
t.assertEqual(series.selected[1].id, "q1", "picks in other series survive")
frames.barActions.remove()
t.assertEqual(deleted[1], "p2")
t.assertEqual(app.stack[#app.stack], series.screen, "nothing is left to compare")
t.assertEqual(series.groups[1][1].id, "q1")

do
	local Screen = require("apps.photos.controllers.Screen")
	local hidden = {}
	local page = setmetatable({page = {}, template = {update = function() return nil, {} end},
		app = {ns = {setPageBackButtonHidden = function(_, value) table.insert(hidden, value) end}}}, Screen)
	page:update({})
	t.assertEqual(#hidden, 0, "a page without running work leaves its back button alone")
	page:update({saving = true})
	page:update({saving = false, deleting = false})
	t.expect(hidden[1] == true and hidden[2] == false, "saving hides the back button until it ends")
end

os.exit(t.summary() and 0 or 1)
