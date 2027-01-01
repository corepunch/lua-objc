_G.__headless = true
-- lua/data/pagestack.lua over the demo's routes. AppKit renders the views;
-- the navigation stack is a fake that leaves pages as UIKit does: a pop is
-- reported later, and only for the page that was on top.
local t = require("TestKit")
local appkit = require("AppKit")
local Model = require("data.model")
local Manifest = require("data.manifest")
local Routes = require("data.routes")
local PageStack = require("data.pagestack")

local function stack(extra)
	local native = {screens = {{title = "root"}}, toolbars = 0, synced = 0}
	local ns = setmetatable({}, {__index = appkit})
	function ns.Page(props)
		native.made = {leave = props.onDisappear}
		return appkit.VStack {props.content}
	end
	function ns.navigationPages() return native.screens end
	function ns.pushScreen(_, _, builder)
		local scope = appkit.Scope.push()
		local ok, err = pcall(builder)
		if not ok then scope:close(); error(err, 2) end
		appkit.Scope.drop(scope)
		native.made.scope = scope
		table.insert(native.screens, native.made)
		return native.made
	end
	function ns.popToPage(_, screen)
		t.expect(screen ~= nil, "a pop names its target")
		native.popped = native.screens[#native.screens]
		while native.screens[#native.screens] ~= screen do table.remove(native.screens).scope:dispose() end
	end
	function ns.syncNavigation() native.synced = native.synced + 1 end
	function ns.updatePageToolbar(screen, items) screen.items, native.toolbars = items, native.toolbars + 1 end
	function ns.setPageBackButtonHidden(screen, hidden) screen.backHidden = hidden end
	-- The person goes back to screen `index`: UIKit reports the top one.
	function native.back(index)
		local top = native.screens[#native.screens]
		while #native.screens > index do table.remove(native.screens) end
		top.leave()
	end
	local routes = {}
	for name, route in pairs(require("demo.page-stack.routes")) do routes[name] = Routes.extend(route, {}) end
	local options = {ns = ns, navigation = {}, host = appkit.VStack {}, manifest = Manifest.load("demo/page-stack/app.xml"),
		routes = routes, module = "demo.page-stack", viewsDir = "demo/page-stack/views/",
		store = Model.bind(require("demo.page-stack.Store")())}
	for key, value in pairs(extra or {}) do options[key] = value end
	return PageStack.new(options), native, routes
end

local function log(routes, name)
	local events = {}
	routes[name].activate = function(self) table.insert(events, "+" .. (self.params.album or name)) end
	routes[name].deactivate = function(self) table.insert(events, "-" .. (self.params.album or name)) end
	return events
end

do -- pushing, drawing and the navigation bar
	local pages, native = stack()
	t.assertEqual(native.screens[1].title, "Albums", "the root takes its manifest title")
	local root = pages:top().controller
	t.expect(root.refs.open_1 ~= nil, "the root page is mounted in the host")
	root.actions.open_1()
	local summer = pages:top()
	t.assertEqual(#pages.entries, 2)
	t.assertEqual(native.screens[2].title, "Summer", "data names the title")
	t.assertEqual(summer.request.params.album, "summer", "push params reach the route")
	t.assertEqual(summer.request.params.background, "systemGroupedBackground", "beside the manifest's attributes")
	t.assertEqual(native.toolbars, 1)
	native.screens[2].items[1].action()
	t.assertEqual(summer.controller.refs.plays.text, "Played 1 times", "a toolbar action asks its page again")
	t.assertEqual(native.toolbars, 1, "an unchanged toolbar is left alone")
	t.expect(root.refs.open_1.title ~= "Summer · 1 plays", "a covered page is not drawn")
	summer.controller.actions.lock()
	t.assertEqual(native.screens[2].backHidden, true, "a busy page hides its back button")
	t.assertEqual(native.toolbars, 2, "a changed toolbar is replaced")
	summer.controller.actions.lock()
	t.assertEqual(native.screens[2].backHidden, false)
end

do -- a grid's shorter title, a tint and screens of the app's own
	local titles = {}
	local pages, native, routes = stack()
	function pages.ns.setGridTitle(grid, screen, text, start, distance)
		table.insert(titles, {grid = grid, title = screen.title, text = text, start = start, distance = distance})
	end
	local text, answer = "Short", routes.album.data
	routes.album.data = function(self, state)
		local data = answer(self, state)
		data.gridTitle = {grid = "plays", text = text, start = 28, distance = 22}
		return data
	end
	pages:push("album", {album = "summer", tint = "systemPink"})
	t.assertEqual(#titles, 1)
	t.assertEqual(titles[1].title, "Summer", "the screen has its title first")
	t.expect(titles[1].grid == pages:top().controller.refs.plays)
	pages:refresh()
	t.assertEqual(#titles, 1, "an unchanged title is left alone")
	text = "Shorter"
	pages:refresh()
	t.assertEqual(titles[2].text, "Shorter")
	pages:push("album", {album = "winter"})
	pages:uncovered()
	t.assertEqual(#pages.entries, 3, "pages still on the stack stay")
	while #native.screens > 1 do table.remove(native.screens) end
	pages:uncovered()
	t.assertEqual(#pages.entries, 1, "pages dropped together with the app's own screens are released")
end

do -- one route twice, then a programmatic pop
	local pages, native, routes = stack()
	local events = log(routes, "album")
	pages:push("album", {album = "summer"})
	pages:push("album", {album = "winter"})
	t.expect(pages.entries[2].request ~= pages.entries[3].request, "every push is a new page")
	pages.entries[2].request.locked = true
	t.expect(not pages.entries[3].request.locked, "pages of one route share no state")
	local summer, winter = pages.entries[2], pages.entries[3]
	winter.controller.actions.play()
	winter.controller.actions.home()
	t.assertEqual(#pages.entries, 1)
	t.assertEqual(pages:top().controller.refs.open_2.title, "Winter · 1 plays", "the uncovered page is asked again")
	t.assertEqual(table.concat(events, " "), "+summer +winter -summer", "a page in between goes at once")
	t.expect(summer.gone and not winter.gone and winter.controller.refs.plays, "the page sliding away keeps its content")
	native.popped.leave()
	t.expect(winter.gone and not winter.controller.template, "and is released when it is gone")
	native.popped.leave()
	t.assertEqual(table.concat(events, " "), "+summer +winter -summer -winter", "each page leaves once")
end

do -- the person swipes, then holds the back button
	local pages, native, routes = stack()
	local events = log(routes, "album")
	pages:push("album", {album = "summer"})
	pages:push("album", {album = "winter"})
	pages.entries[3].controller.actions.play()
	native.back(2)
	t.assertEqual(#pages.entries, 2)
	t.assertEqual(pages:top().request.params.album, "summer", "a swipe uncovers the page below")
	pages:push("album", {album = "winter"})
	t.assertEqual(pages:top().controller.refs.plays.text, "Played 1 times", "a new page reads the store")
	native.back(1)
	t.assertEqual(#pages.entries, 1, "pages UIKit dropped without a report are gone too")
	t.assertEqual(table.concat(events, " "), "+summer +winter -winter +winter -winter -summer")
	t.assertEqual(native.synced, 2, "the navigation's own scopes follow")
end

do -- a page pushed before the previous one has finished leaving
	local pages, native = stack()
	pages:push("album", {album = "summer"})
	local leaving = table.remove(native.screens)
	pages:push("album", {album = "winter"})
	leaving.leave()
	t.assertEqual(#pages.entries, 2)
	t.assertEqual(pages:top().request.params.album, "winter", "the late report takes only its own page")
end

do -- services, refusals, failures and disposal
	local services = {name = "services"}
	local pages, native, routes = stack({services = services})
	local events = log(routes, "album")
	local page = pages:push("album", {album = "summer"})
	t.assertEqual(page.app.name, "services", "self.app still carries the app's services")
	page.app.count = 3
	t.assertEqual(services.count, 3, "and writes to them")
	page.app.popTo("albums")
	t.assertEqual(#pages.entries, 1)
	page.app.pop()
	t.assertEqual(#pages.entries, 1, "the root never pops")
	t.expect(not pcall(page.app.popTo, "album"), "popTo names a page that is on the stack")
	t.expect(not pcall(page.app.push, "missing"), "an unknown page is an error")
	local data = routes.album.data
	routes.album.data = function() error("broken") end
	local depth = #native.screens
	t.expect(not pcall(page.app.push, "album", {album = "summer"}), "a page that cannot draw is an error")
	t.assertEqual(#pages.entries, 1, "and is not left on the stack")
	t.assertEqual(#native.screens, depth)
	routes.album.data = data
	pages:push("album", {album = "winter"})
	pages:dispose()
	t.assertEqual(events[#events], "-winter", "disposing the stack releases its pages")
	t.assertEqual(#pages.entries, 0)
end

os.exit(t.summary() and 0 or 1)
