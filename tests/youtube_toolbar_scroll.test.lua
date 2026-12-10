_G.__headless = true

local native = require("AppKitNative")

local t = require("TestKit")
local Controller = require("apps.youtube.Controller")
local rows = {}
for index = 1, 30 do
	table.insert(rows, {id = string.format("%011d", index), title = "Video " .. index, channel = "Channel"})
end
local backend = {account = {}, rows = {list = function(_, _, _, done) done({}) end}, client = {}}
function backend:start(done) done(nil) end
local app = Controller.new({popular = function(_, done) done(rows) end}, backend, {
	load = function() return {} end,
	loadHistory = function() return {} end,
})
local window = app:createWindow()
local tab = app.tabs[1]
local scroll = tab.results.refs.pageScroll
scroll:layout(scroll.frame.size.width)
t.assertEqual(tab.pages.frame.size.height, window.contentView.frame.size.height,
	"the content pane extends behind the window toolbar")
local footer = assert(tab.results.refs.sourceFooter)
t.assertEqual(scroll.frame.size.height, tab.pages.frame.size.height,
	"the native scroll view fills the content pane instead of reserving a status bar")
t.assertEqual(footer.superview, scroll.documentView, "the footer belongs to the scrolling document")
local divider = assert(tab.results.refs.sourceDivider)
t.assertEqual(divider.frame.size.width, scroll.contentSize.width, "the footer divider is edge to edge")
t.expect(tab.results.refs.youtubeTerms.frameInWindow.origin.x > divider.frameInWindow.origin.x,
	"the policy links keep their content inset")
t.expect(footer.frameInWindow.origin.y + footer.frame.size.height
	- divider.frameInWindow.origin.y - divider.frame.size.height >= 29,
	"the divider has breathing room above it")
local badgeFrame = tab.results.refs.youtubeAttribution.frameInWindow
local bottomInset = badgeFrame.origin.y - footer.frameInWindow.origin.y
local topInset = divider.frameInWindow.origin.y - badgeFrame.origin.y - badgeFrame.size.height
t.expect(math.abs(topInset - bottomInset) <= 1 and math.abs(bottomInset - tonumber(app.resources.pagePadding)) <= 1,
	"the content below the divider has matching top and bottom padding")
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
local complete, preview
app.subscriptions.load = function(_, done, show)
	complete, preview = done, show
end
tab.actions.subscriptions()
native._runLoopTick(0.001)
preview(rows)
local function topClearance()
	local feed = tab.results.refs.pageScroll
	local clip = feed.contentView.bounds
	return clip.origin.y + clip.size.height - feed.documentView.frame.size.height
end
native._runLoopTick(0.001)
local toolbarHeight = window.contentView.frame.size.height - window.contentLayoutRect.size.height
t.expect(tab.page:data().refreshing, "the preview is visible with the request pending")
t.assertEqual(topClearance(), toolbarHeight, "the preview clears the toolbar before completion")
complete(rows)
native._runLoopTick(0.001)
t.assertEqual(topClearance(), toolbarHeight, "completion keeps the heading in the same position")
local title, feed = window.title, tab.results.refs.pageScroll
tab.actions.account()
t.expect(app.accountDialog.current and app.accountDialog.current.mode == "login" and not app.settings, "account opens a dedicated login sheet")
t.assertEqual(window.title, title, "opening account does not replace the media page title")
t.assertEqual(tab.results.refs.pageScroll, feed, "opening account preserves the feed and its scroll position")
app.accountDialog.current.actions.cancel()
t.assertEqual(tab.results.refs.pageScroll, feed, "closing login leaves the underlying feed in place")
window:close()
os.exit(t.summary() and 0 or 1)
