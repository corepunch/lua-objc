_G.__headless = true

local native = require("AppKitNative")
local ns = require("AppKit")

require("ui.webpage").loadURL = function() end
local t = require("TestKit")
local Controller = require("apps.youtube.Controller")
local rows = {}
for index = 1, 30 do
	table.insert(rows, {id = string.format("%011d", index), title = "Video " .. index, channel = "Channel"})
end
local backend = require("tests.support.youtube").new().backend
local app = Controller.new({popular = function(_, done) done({}) end,
	videoDetails = function(_, _, done) done({}) end,
	comments = function(_, _, _, _, done) done({}) end,
	search = function(_, _, done) done(rows) end,
	withPlaybackDetails = function(_, videos, done) done(videos) end}, backend, {
	load = function() return {} end, save = function() return true end, saveHistory = function() return true end,
	accepted = function() return true end, loadHistory = function() return {} end,
})
local window = app:createWindow()
local tab = app.tabs[1]
t.assertEqual(window.size.height, tonumber(app.resources.windowHeight), "the toolbar does not shrink the window")
local function topClearance()
	local feed = tab.page.refs.pageScroll
	local clip = feed.contentView.bounds
	return clip.origin.y + clip.size.height - feed.documentView.frame.size.height
end
-- A page of results is a grid long enough to scroll.
tab:show("search", {query = "news"})
local scroll = tab.page.refs.pageScroll
scroll:layout(scroll.frame.size.width)
t.assertEqual(tab.pages.frame.size.height, window.contentView.frame.size.height,
	"the content pane extends behind the window toolbar")
local footer = assert(tab.page.refs.sourceFooter)
t.assertEqual(scroll.frame.size.height, tab.pages.frame.size.height,
	"the native scroll view fills the content pane instead of reserving a status bar")
t.assertEqual(footer.superview, scroll.documentView, "the footer belongs to the scrolling document")
local divider = assert(tab.page.refs.sourceDivider)
t.assertEqual(divider.frame.size.width, scroll.contentSize.width, "the footer divider is edge to edge")
t.expect(tab.page.refs.youtubeTerms.frameInWindow.origin.x > divider.frameInWindow.origin.x,
	"the policy links keep their content inset")
t.expect(footer.frameInWindow.origin.y + footer.frame.size.height
	- divider.frameInWindow.origin.y - divider.frame.size.height >= 29,
	"the divider has breathing room above it")
local badgeFrame = tab.page.refs.youtubeAttribution.frameInWindow
local bottomInset = badgeFrame.origin.y - footer.frameInWindow.origin.y
local copyright = tab.page.refs.appCopyright.frameInWindow
local topInset = divider.frameInWindow.origin.y - copyright.origin.y - copyright.size.height
t.expect(math.abs(topInset - bottomInset) <= 1 and math.abs(bottomInset - tonumber(app.resources.pagePadding)) <= 1,
	"the content below the divider has matching top and bottom padding")
for _, width in ipairs({620, 1000, 1500}) do
	window.size = ns.Size(width, 660)
	window:layout(width)
	local refs = tab.page.refs
	local rowFrame, footerFrame = refs.sourceFooterRow.frameInWindow, footer.frameInWindow
	t.expect(math.abs((rowFrame.origin.x + rowFrame.size.width / 2)
		- (footerFrame.origin.x + footerFrame.size.width / 2)) <= 1, "the legal row is centered in the content pane")
	local badge = refs.youtubeAttribution.frameInWindow
	local credit = refs.appCopyright
	t.expect(credit.frame.size.width >= credit.intrinsicContentSize.width, "the copyright fits above the policy links")
	t.expect(math.abs(credit.frameInWindow.origin.x + credit.frame.size.width / 2
		- footerFrame.origin.x - footerFrame.size.width / 2) <= 1, "the copyright is centered over the links")
	t.expect(credit.frameInWindow.origin.y >= badge.origin.y + badge.size.height, "the rows do not overlap")
	for _, name in ipairs({"youtubeTerms", "googlePrivacy", "appwritePrivacy"}) do
		local view = refs[name]
		local item = view.frameInWindow
		t.expect(item.size.width >= view.intrinsicContentSize.width, "footer text is not clipped")
		t.expect(math.abs((item.origin.y + item.size.height / 2)
			- (badge.origin.y + badge.size.height / 2)) <= 1, "legal links and artwork share one line")
	end
end
window.size = ns.Size(1000, 660)
window:layout(1000)
local footerAtTop = footer.frameInWindow.origin.y
t.expect(window.contentLayoutRect.size.height < scroll.frame.size.height,
	"the scroll view reaches beyond the toolbar safe area")
t.expect(scroll.documentView.frame.size.height > scroll.contentSize.height, "the fixture can scroll")
scroll:scrollTo("bottom", false)
local bottom = scroll.contentView.bounds.origin.y
t.expect(math.abs(footer.frameInWindow.origin.y - footerAtTop) > 20, "the footer moves when the document scrolls")
scroll:scrollTo("top", false)
t.expect(scroll.contentView.bounds.origin.y > bottom, "the feed scrolls back to its beginning")
scroll:layout(scroll.frame.size.width)
t.expect(scroll.contentView.bounds.origin.y > bottom, "relayout preserves the reading position")

-- Search removes the feed scroll view. Opening Subscriptions installs a new one
-- while the subscription request is still delivering its preliminary rows.
tab.actions.searchPage()
tab:show("search", {query = "News"})
native._runLoopTick(0.001)
local toolbarHeight = window.contentView.frame.size.height - window.contentLayoutRect.size.height
t.assertEqual(topClearance(), toolbarHeight, "results clear the native search field")
local complete, preview
app.subscriptions.load = function(_, done, show)
	complete, preview = done, show
end
tab.actions.subscriptions()
native._runLoopTick(0.001)
preview(rows)
native._runLoopTick(0.001)
t.expect(tab.page.request:data({}).refreshing, "the preview is visible with the request pending")
t.assertEqual(topClearance(), 0, "the preview reaches the top after leaving Search")
complete(rows)
native._runLoopTick(0.001)
t.assertEqual(topClearance(), 0, "completion keeps the feed at the top")
window:toggleSidebar()
native._appkitLayout(window)
t.assertEqual(topClearance(), toolbarHeight, "without the sidebar the feed clears the window buttons")
window:toggleSidebar()
native._appkitLayout(window)
t.assertEqual(topClearance(), 0, "restoring the sidebar releases the space without scrolling the feed")
window.tabBarVisible = true
native._appkitLayout(window)
t.assertEqual(topClearance(), window.size.height - window.contentLayoutRect.size.height,
	"the feed clears a visible native tab strip")
window.tabBarVisible = false
native._appkitLayout(window)
t.assertEqual(topClearance(), 0, "hiding the tab strip returns the feed to the top")
local title = window.title
tab.actions.account()
t.expect(tab.page.refs.accountPage and not window.attachedSheet,
	"Account opens as a page, not a popup")
t.assertEqual(window.title, "Account")
t.assertEqual(tab.page.refs.accountScroll.frame.size.height, window.size.height, "Account fills the window")
tab.actions.back()
t.assertEqual(window.title, title, "Back returns to the previous feed")
t.expect(tab.page.refs.pageScroll ~= nil, "the feed is restored after leaving Account")
local function item(id)
	for _, entry in ipairs(window.toolbar.items) do
		if entry.itemIdentifier == id then return entry end
	end
end
local function expectCapsule(when)
	local group, visible = assert(item("navigation"), "the navigation group " .. when), false
	for _, entry in ipairs(window.toolbar.visibleItems) do
		if entry == group then visible = true end
	end
	t.expect(visible, "the sidebar toggle and Back are visible " .. when)
	local toggle, back = group.subitems[1], group.subitems[2]
	t.assertEqual(toggle.itemIdentifier, "toggleSidebar")
	t.expect(toggle.image ~= nil and toggle.label == "Toggle Sidebar", "the sidebar toggle has its icon and name " .. when)
	t.assertEqual(back.itemIdentifier, "back")
end
expectCapsule("with the sidebar open")
t.assertEqual(#item("navigation").subitems, 2, "Forward is not in the narrow sidebar")
t.assertEqual(item("navigation").bordered, false, "beside the sidebar the symbols are plain")
for _, id in ipairs({"homeShortcut", "categoriesShortcut", "accountShortcut", "quickSearch"}) do
	t.expect(not item(id), id .. " is hidden while the sidebar is open")
end
window:toggleSidebar()
native._appkitLayout(window)
for _, id in ipairs({"homeShortcut", "categoriesShortcut", "accountShortcut", "quickSearch"}) do
	local found = assert(item(id), "missing toolbar item " .. id)
	local visible = false
	for _, entry in ipairs(window.toolbar.visibleItems) do
		if entry == found then visible = true end
	end
	t.expect(visible, id .. " remains visible with the sidebar closed")
end
expectCapsule("with the sidebar closed")
t.assertEqual(item("navigation").bordered, true, "without the sidebar the symbols share a capsule")
t.assertEqual(item("homeShortcut").bordered, true)
local forward = assert(item("navigation").subitems[3], "Forward follows Back")
t.assertEqual(forward.itemIdentifier, "forward")
t.assertEqual(item("quickSearch").preferredWidthForSearchField, tonumber(app.resources.searchWidth),
	"the field is narrow enough for the smallest window to keep the shortcuts")
native._invokeAction(item("categoriesShortcut"))
t.assertEqual(tab.destination, "categories", "Categories shortcut opens its page")
native._invokeAction(item("accountShortcut"))
t.assertEqual(tab.destination, "account", "Account shortcut opens its page")
native._invokeAction(item("homeShortcut"))
t.assertEqual(tab.destination, "home", "Home shortcut opens its page")
window:validateToolbar()
t.expect(not item("navigation").subitems[3].enabled, "Forward is dimmed on the newest page")
tab.actions.back()
window:validateToolbar()
t.expect(item("navigation").subitems[3].enabled, "Forward is available after Back")
native._invokeAction(item("navigation").subitems[3])
t.assertEqual(tab.destination, "home", "Forward returns to the page")
window:toggleSidebar()
t.expect(#item("navigation").subitems == 2 and item("navigation").bordered == false,
	"showing the sidebar makes the symbols plain again")
window:toggleSidebar()
t.expect(#item("navigation").subitems == 3 and item("navigation").bordered == true, "and hiding it restores the capsule")
t.expect(item("youtubeSearch") and not item("quickSearch"), "Home has the one search field")
tab:play({id = "M7lc1UVf-VE", title = "Video", channel = "Channel"}, {})
native._appkitLayout(window)
-- The strip under the toolbar is not drawn over the player.
local watch = tab.player.refs.watchScroll
local strip = assert(watch.titlebarStrip, "the toolbar has a strip of its own over the page")
t.expect(strip.frameInWindow.origin.y >= window.contentLayoutRect.size.height, "the strip ends where the player starts")
-- A video has a dark bar, as on youtube.com, and only the bar: the page and
-- its sheets keep the app's appearance.
window.appearanceStyle = "light"
local function appearances() return window.toolbarColorScheme, window.effectiveAppearance.name, window.contentView.effectiveAppearance.name end
local DARK, LIGHT = "NSAppearanceNameDarkAqua", "NSAppearanceNameAqua"
local function expectBar(scheme, bar, when)
	local actual, toolbar, content = appearances()
	t.assertEqual(actual, scheme, "the toolbar's color scheme " .. when)
	t.assertEqual(toolbar, bar, "the toolbar is drawn that way " .. when)
	t.assertEqual(content, LIGHT, "the page stays light " .. when)
end
expectBar("dark", DARK, "over a video")
t.assertEqual(window.appearanceStyle, "light", "the window's own appearance is still light")
window.appearanceStyle = "dark"
t.assertEqual(window.contentView.effectiveAppearance.name, DARK, "the page follows the window's appearance")
window.appearanceStyle = "light"
tab:play({id = "short000001", title = "Short", channel = "Channel", isShort = true}, {})
expectBar("system", LIGHT, "over a Short, whose page is not black")
t.expect(tab.player.refs.watchScroll == watch, "the bar changes without rebuilding the page")
tab:play({id = "M7lc1UVf-VE", title = "Video", channel = "Channel"}, {})
expectBar("dark", DARK, "over the next video")
window:toggleSidebar()
native._appkitLayout(window)
expectBar("system", LIGHT, "while the sidebar holds the window controls")
-- The player is under the title bar now; the window still moves by it.
local web = tab.player.refs.web
local player = web.frameInWindow
local x, titlebar = player.origin.x + player.size.width / 2, window.contentView.frame.size.height - 20
t.expect(player.origin.y + player.size.height > window.contentLayoutRect.size.height, "the player reaches under the title bar")
t.assertEqual(native._testWebViewPress(web, x, titlebar, 40), "window", "dragging the title bar moves the window")
t.assertEqual(native._testWebViewPress(web, x, titlebar, 0), "page", "a click there is the page's")
t.assertEqual(native._testWebViewPress(web, x, titlebar, 2), "page", "and so is one by an unsteady hand")
t.assertEqual(native._testWebViewPress(web, x, window.contentLayoutRect.size.height - 20, 40), "page", "below it a drag is the page's")
window:toggleSidebar()
native._appkitLayout(window)
expectBar("dark", DARK, "when the sidebar collapses again")
for _ = 1, 3 do tab.actions.back() end
native._appkitLayout(window)
expectBar("system", LIGHT, "after leaving the video")
for _ = 1, 3 do tab.actions.forward() end
native._appkitLayout(window)
expectBar("dark", DARK, "after returning to it")
t.assertThrows(function() watch.toolbarColorScheme = "sepia" end, "unknown color schemes are rejected")
window.appearanceStyle = "system"
local items = window.toolbar.items
t.assertEqual(items[#items].itemIdentifier, "quickSearch", "the search field is the last item, at the trailing edge")
tab.actions.searchPage()
local quick = item("quickSearch").searchField
t.expect(window:isFirstResponder(quick), "Find focuses the toolbar's field")
native._textFieldTestInput(quick, "ironheart")
t.expect(tab.watching and tab.destination == "home", "typing a search leaves the video playing")
native._textFieldTestInput(quick, "  ")
native._textFieldTestCommand(quick, "submit")
t.expect(tab.watching, "an empty search goes nowhere")
native._textFieldTestInput(quick, " ironheart ")
t.expect(native._textFieldTestCommand(quick, "submit"), "Return searches")
t.expect(not tab.watching and tab.destination == "search" and tab.page.request.args.query == "ironheart", "and opens the results")
t.expect(item("youtubeSearch") ~= nil and not item("quickSearch"), "the Search page's own field takes its place")
native._appkitLayout(window)
t.expect(tab.page.refs.pageScroll.titlebarStrip ~= nil, "a page scrolls beneath the toolbar, not behind its symbols")
t.assertEqual(tab.toolbarRefs.query.stringValue, "ironheart", "with the query")
tab.actions.back()
t.expect(tab.watching and item("quickSearch"), "Back returns to the video")
-- The field the window kept from another page still works.
tab.actions.history()
tab.actions.categories()
native._textFieldTestInput(item("quickSearch").searchField, "again")
native._textFieldTestCommand(item("quickSearch").searchField, "submit")
t.assertEqual(tab.page.request.args.query, "again", "a field carried across pages still searches")
local searchField = tab.toolbarRefs.query
window:toggleSidebar()
native._appkitLayout(window)
t.assertEqual(item("youtubeSearch").searchField, searchField, "reopening the sidebar keeps the search field")
for _, id in ipairs({"homeShortcut", "categoriesShortcut", "accountShortcut", "quickSearch"}) do
	t.expect(not item(id), id .. " disappears when the sidebar reopens")
end
expectCapsule("after the sidebar reopens")
window:close()
os.exit(t.summary() and 0 or 1)
