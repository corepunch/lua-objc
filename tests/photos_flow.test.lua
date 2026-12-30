_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local Controller = require("apps.photos.Controller")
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
function ns.animateLayer(view, property, options)
	t.expect(view ~= nil, "one-shot effect requires a mounted view")
	table.insert(effects, {property = property, options = options})
end
function ns.animateByteCount(view, bytes, prefix, suffix, duration)
	t.expect(view ~= nil, "counter requires a mounted label")
	counters[view] = {bytes = bytes, prefix = prefix, suffix = suffix, duration = duration}
end
function ns.crossDissolve(view, duration) dissolve = {view = view, duration = duration} end
local pending, deleted, permission, updates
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
	delete = function(ids, cb) deleted = ids; cb(true) end,
}
local app = Controller.new(photos, function(_, value) return tostring(value) end, ns)
local recoveries = 0
function app:liveBatch()
	return {recover = function() recoveries = recoveries + 1; return false end}
end
local function screen(name, cleanup)
	local self = {name = name, page = {}}
	function self:bar(title, items, actions)
		self.title, self.barActions = title, actions
		self.toolbarItems = xml.toolbarFile(views .. "Toolbar.etlua", {items = items, actions = actions}, ns)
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
		if name == "Dashboard" or name == "Grid" then index(xml.parse(desc.source)) end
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
local home = screen("Dashboard")
app.home = home
permission = "notDetermined"
app:refresh()
t.expect(home.data.welcome and home.data.request)
home.data.actions.request()
t.expect(home.data.limited)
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
t.assertEqual(dissolve.view, oldRail)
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
list.barActions.remove()
local review = app.stack[#app.stack]
t.assertEqual(review.title, "To Delete")
review.barActions.remove()
t.assertEqual(deleted, nil, "review and confirmation are separate")
app.confirmed()
t.assertEqual(#deleted, 2)
t.assertEqual(#grid.groups[1], 1)
list:dispose()

local clip = photo("clip", 62000000)
clip.video, clip.duration = true, 78
updates({reset = true, items = {photo("small", 9000), clip, photo("large", 14000)}, checked = 3, done = true})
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
t.assertEqual(batch.name, "Batch")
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
t.assertEqual(single.name, "Detail", "one file goes straight to the comparison")
t.assertEqual(single.data.item.id, "clip")
single:dispose()
pick:dispose()

updates({reset = true, items = {}, done = true})
t.expect(home.data.empty and not home.refs.optimize and not home.refs.highlights)
local function shots()
	return {photo("s1", 1250000), photo("s2", 1250001), photo("s3", 1), photo("s4"), photo("s5", 3), photo("s6", 4)}
end
updates({reset = true, items = shots(), checked = 6, done = true})
home.data.actions["category.similar"]()
pending({checked = 6, total = 6, skipped = 0, groups = {{"s1", "s2"}, {"s3", "s4"}, {"s5", "s6"}}})
local similar = app.grid
t.assertEqual(app.results.count, 6)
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
t.assertEqual(app.results.count, 4)
t.assertEqual(home.data.largeText, true)
t.assertEqual(home.refs.optimize.title, "Choose Files")
t.expect(not home.refs.frontPrint and not home.refs.scanCheck, "accessibility sizes omit decorative artwork")
home.data.actions.optimize()
local accessiblePicker = app.grid.screen
t.assertEqual(accessiblePicker.root.props.header(1).kind, "VStack")
accessiblePicker.root.props.onSelect(1,1)
accessiblePicker.barActions.next()
t.assertEqual(app.stack[#app.stack].name, "Detail")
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
restored.screen.barActions.remove()
app.stack[#app.stack].barActions.remove()
app.confirmed()
t.assertEqual(deleted[1], "s4")
t.assertEqual(#restored.selected, 0)
t.assertEqual(restored.groups[1][1].id, "s5", "a completed pair advances to the next group")
t.assertEqual(restored.screen.refs.grid.visible[3], 0, "show the next group from its first row")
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
permission = "denied"
app:refresh()
t.expect(home.data.welcome and not home.data.request)
t.assertEqual(#app.library.items, 0)
t.expect(not io.open(reviewPath, "rb"))

os.exit(t.summary() and 0 or 1)
