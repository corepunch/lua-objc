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
t.assertEqual(scroll.frame.size.height, tab.pages.frame.size.height,
	"the native scroll view fills the content pane")
t.expect(window.contentLayoutRect.size.height < scroll.frame.size.height,
	"the scroll view reaches beyond the toolbar safe area")
t.expect(scroll.documentView.frame.size.height > scroll.contentSize.height, "the fixture can scroll")
scroll:scrollTo("bottom", false)
local bottom = scroll.contentView.bounds.origin.y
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
tab.actions.account()
window:layout(window.size.width)
local heading = tab.results.refs.accountHeading.frameInWindow
local clip = tab.results.refs.pageScroll.contentView.frameInWindow
t.expect(heading.origin.y + heading.size.height <= clip.origin.y + clip.size.height,
	"short account pages keep their heading below the toolbar")
local content = tab.results.refs.accountContent.frameInWindow
local pane = tab.pages.frameInWindow
t.expect(math.abs((content.origin.x + content.size.width / 2) - (pane.origin.x + pane.size.width / 2)) < 1,
	"the account is horizontally centered in the content pane")
t.expect(math.abs((content.origin.y + content.size.height / 2) - (pane.origin.y + (pane.size.height - toolbarHeight) / 2)) < 1,
	"the account is vertically centered below the toolbar")
window:close()
os.exit(t.summary() and 0 or 1)
