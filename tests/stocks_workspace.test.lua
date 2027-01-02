_G.__headless = true

local t = require("TestKit")
local Controller = require("apps.stocks.Controller")
local Model = require("apps.stocks.Model")

local sample = Model.sampleStock("^IXIC")
t.assertEqual(sample.name, "NASDAQ Composite", "stocks fallback data names the selected index")
t.expect(#sample.chartData > 20, "stocks fallback data includes a useful chart series")

local controller = Controller.new()
local window = controller:createWindow()
local state = window:workspaceState()
t.assertEqual(state.itemCount, 2, "stocks window has semantic sidebar and content panes")
t.expect(state.nativeSidebar, "stocks uses AppKit's semantic sidebar")
t.expect(state.hasSidebarToggle, "stocks exposes the standard sidebar toggle")
t.expect(state.tracksSidebarDivider, "stocks sidebar toggle tracks the native divider")
t.expect(controller.sidebar ~= nil, "stocks sidebar includes a native container")
t.expect(controller.searchField ~= nil, "stocks sidebar includes a native search field")
t.assertEqual(controller.searchField.className, "NSSearchField",
	"stocks uses AppKit's native capsule search control")
t.assertEqual(controller.searchField.bezelStyle, 1,
	"stocks search uses NSTextFieldRoundedBezel")
t.assertEqual(controller.searchField.controlSize, 4,
	"stocks search field uses AppKit's macOS 26 extra-large control size")
t.assertEqual(controller.searchField.intrinsicContentSize.height, 36,
	"stocks search field receives native 36-point capsule geometry")
t.assertEqual(controller.searchField.size.height, 36,
	"stocks search field frame follows its extra-large intrinsic height")
t.expect(controller.searchField.size.width > 200, "stocks search field fills the sidebar width")
t.assertEqual(controller.selectedSymbol, "^IXIC", "stocks selects NASDAQ by default")
t.assertEqual(controller.stockList.rowCount, #Model.symbols + 1,
	"stocks includes Business News plus the watchlist rows")
local ixNews = Model.sampleStock("^IXIC").news
t.expect(#ixNews >= 4, "stock details include several related stories")
local aaplNews = Model.sampleStock("AAPL").news
t.assertEqual(#aaplNews, 4,
	"a company detail fills sparse ticker coverage with market news")
local generalNews = Model.sampleNews(nil, 8)
t.expect(#generalNews >= 8, "Business News has a useful set of stories")

-- Choosing a row shows its page; restoring the selection is not a choice.
local actions = controller:actions()
t.assertEqual(controller.stockList.documentView.selectedRow, 1, "the shown stock's row is selected")
t.expect(controller.newsPane.hidden and not controller.stockPane.hidden, "a stock page is shown first")
actions.select(nil, 1, {id = "news"})
t.assertEqual(controller.selectedSymbol, "news", "choosing Business News shows it")
t.expect(controller.stockPane.hidden and not controller.newsPane.hidden, "the news replaces the stock page")
actions.select(nil, 3, {id = "AAPL"})
t.expect(controller.newsPane.hidden and not controller.stockPane.hidden, "choosing a stock returns to its page")
actions.search("micro")
t.assertEqual(controller.stockList.rowCount, 2, "search keeps the news and the matching company")
t.assertEqual(controller.selectedSymbol, "AAPL", "searching does not change the shown page")
actions.search("")
t.assertEqual(controller.stockList.documentView.selectedRow, 2, "clearing the search selects the shown row again")

-- The same templates on a phone: its bridge gets a sidebar, content and no Mac-only control.
local Format = require("apps.stocks.helpers.Format")
local shown = Format.stock(Model.sampleStock("AAPL"))
local series = require("ui.curve").values(shown.series)
t.assertEqual(#series, #Model.sampleStock("AAPL").chartData, "the page's chart has every value of the series")
t.assertEqual(Format.stock({symbol = "X", name = "X"}).series, "", "a stock without a series draws no line")
t.assertEqual(Format.compact(5.89e9), "5.89B", "large figures are abbreviated")
t.expect(state.safeAreaPaneHosts, "stocks panes use native safe-area hosts")
t.expect(state.contentUsesSafeArea, "stocks content respects the native sidebar safe area")

-- Content / detail pane layout
local windowFrame = window.frame
local sidebarW = controller.sidebar.size.width
local detailW = controller.detailPane.size.width
local expectedDetailW = windowFrame.size.width - sidebarW
t.expect(detailW > 0, "stocks detail pane has non-zero width")
t.expect(math.abs(detailW - expectedDetailW) < 50,
	"stocks detail pane fills the space after the sidebar (" ..
	tostring(detailW) .. " ≈ " .. tostring(expectedDetailW) .. ")")
t.expect(detailW > sidebarW,
	"stocks detail pane is wider than the sidebar")

window:toggleSidebar()
window:layout()
local expandedDetailW = controller.detailPane.size.width
t.expect(expandedDetailW > 0, "stock details stay laid out while the sidebar collapses")
window:toggleSidebar()
window:layout()
t.expect(math.abs(controller.detailPane.size.width - detailW) < 1,
	"restoring the sidebar restores the stock detail width")

-- Detail content should start after the sidebar (not at x=0)
t.expect(controller.detailPane.size.width > 0,
	"stocks detail content has measurable width")

-- Sidebar child frames should be within the sidebar's bounds
local searchW = controller.searchField.size.width
t.expect(searchW > 200, "stocks search field fills the sidebar width")
t.expect(searchW <= sidebarW + 8, "stocks search field does not overflow the sidebar")
t.expect(controller.stockList.size.width > searchW,
	"stocks list uses the sidebar edges beyond the inset search field")

os.exit(t.summary() and 0 or 1)
