_G.__headless = true

local native = require("AppKitNative")
local ns = require("AppKit")

local t = require("TestKit")
local Controller = require("apps.youtube.Controller")
local rows = {}
for index = 1, 30 do
	table.insert(rows, {id = string.format("%011d", index), title = "Video " .. index, channel = "Channel"})
end
local backend = require("tests.support.youtube").new().backend
local app = Controller.new({popular = function(_, done) done({}) end,
	popularCategory = function(_, _, done) done(rows) end}, backend, {
	load = function() return {} end,
	loadHistory = function() return {} end,
})
local window = app:createWindow()
local tab = app.tabs[1]
-- A chart's page is a grid long enough to scroll.
tab:show("category", {slug = "news"})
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
local topInset = divider.frameInWindow.origin.y - badgeFrame.origin.y - badgeFrame.size.height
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
	for _, name in ipairs({"appCopyright", "youtubeTerms", "googlePrivacy", "appwritePrivacy"}) do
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
local complete, preview
app.subscriptions.load = function(_, done, show)
	complete, preview = done, show
end
tab.actions.subscriptions()
native._runLoopTick(0.001)
preview(rows)
local function topClearance()
	local feed = tab.page.refs.pageScroll
	local clip = feed.contentView.bounds
	return clip.origin.y + clip.size.height - feed.documentView.frame.size.height
end
native._runLoopTick(0.001)
local toolbarHeight = window.contentView.frame.size.height - window.contentLayoutRect.size.height
t.expect(tab.page.request:data({}).refreshing, "the preview is visible with the request pending")
t.assertEqual(topClearance(), toolbarHeight, "the preview clears the toolbar before completion")
complete(rows)
native._runLoopTick(0.001)
t.assertEqual(topClearance(), toolbarHeight, "completion keeps the heading in the same position")
local title = window.title
tab.actions.account()
t.expect(tab.page.refs.accountPage and not window.attachedSheet and not app.settings,
	"Account opens as a page, not a popup")
t.assertEqual(window.title, "Account")
tab.actions.back()
t.assertEqual(window.title, title, "Back returns to the previous feed")
t.expect(tab.page.refs.pageScroll ~= nil, "the feed is restored after leaving Account")
window:close()
os.exit(t.summary() and 0 or 1)
