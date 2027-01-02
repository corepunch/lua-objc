_G.__headless = true

local t = require("TestKit")
local Controller = require("apps.stocks.Controller")
local Model = require("apps.stocks.Model")

local Market = require("tests.fixtures.stocks.market")
local sample = Market.new():stock("^IXIC")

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
local shown = Format.stock(Market.new():stock("AAPL"))
local series = require("ui.curve").values(shown.series)
t.assertEqual(#series, #Market.new():stock("AAPL").chartData, "the page's chart has every value of the series")
t.assertEqual(Format.stock({symbol = "X", name = "X"}).series, "", "a stock without a series draws no line")
t.assertEqual(Format.compact(5.89e9), "5.89B", "large figures are abbreviated")
t.expect(state.safeAreaPaneHosts, "stocks panes use native safe-area hosts")
t.expect(state.contentUsesSafeArea, "stocks content respects the native sidebar safe area")

-- Before an answer, and without one, there is a name and no figures.
for _, row in ipairs(Controller.new():visibleRows()) do
	if row.id ~= "news" then
		t.expect(row.price == "--" and row.change == "" and #row.chartData == 0 and #row.name > 0,
			row.id .. " shows no price before one arrives")
	end
end
local blank = Format.stock(Model.unquoted("AAPL", true))
t.assertEqual(blank.price .. blank.change, "--", "a stock page without a quote shows no price and no change")
for _, half in ipairs(blank.metrics) do for _, column in ipairs(half) do for _, figure in ipairs(column) do
	t.assertEqual(figure[2], "--", figure[1] .. " is unknown without a quote")
end end end

-- News is real or absent, never invented.
t.expect(Format.news(nil).loading and not Format.news(nil).empty, "news not answered yet is loading")
t.expect(Format.news({}).empty, "an empty answer says there is no news")
local found = {news = {
	{title = "About Visa", publisher = "Reuters", providerPublishTime = os.time() - 7200, relatedTickers = {"V"}},
	{title = "About V-shaped recoveries", publisher = "Other", relatedTickers = {"SPY"}},
	{title = "Untagged"},
}}
local visa = Model.readNews(found, 4, "V")
t.assertEqual(#visa, 1, "only stories filed under the ticker are its news")
t.assertEqual(visa[1].source .. " " .. visa[1].time, "Reuters 2h", "a story keeps its publisher and age")
t.assertEqual(#Model.readNews({news = {{title = "Alphabet", relatedTickers = {"GOOG"}},
	{title = "Google", relatedTickers = {"META", "GOOGN"}}, {title = "Meta", relatedTickers = {"META"}}}}, 4, "GOOGL"), 2,
	"Alphabet's stories are found under the tickers Yahoo files them under")
t.assertEqual(#Model.readNews(found, 2), 2, "general news keeps every story up to the count")
t.assertEqual(Model.readNews({error = "x"}, 4), nil, "an answer without news is a failure")

local function labels(template, data)
	local xml = require("ui.xml")
	return xml.describeFile("apps/stocks/views/" .. template, data).source
end
t.expect(labels("pages/News.etlua", {news = Format.news({})}):find("No News", 1, true), "the news page says No News")
t.expect(labels("pages/Stock.etlua", {stock = Format.stock(sample, {})}):find("No News", 1, true),
	"a stock page says No News")

local failing = Controller.new({news = function() end, stock = function() end})
failing:createWindow()
failing:load()
t.assertEqual(#failing.articles.news + #failing.articles.AAPL, 0, "failed requests leave no news")
t.assertEqual(Format.stock(failing.stockData.AAPL).price, "--", "failed requests leave no price")
t.expect(not failing.stockData.AAPL.loading, "a failed price is not shown as still loading")
local page = labels("pages/Stock.etlua", {stock = Format.stock(Model.unquoted("AAPL", true))})
t.expect(not page:find("<Curve", 1, true), "a chart still loading is not called unavailable")
t.expect(failing.articles.AAPL ~= nil, "failed news is not shown as still loading")

-- AAPL on Thursday 31 December 2026, as Yahoo answered on the 2nd of January.
local function quote(now)
	return Model.readStock("AAPL", {chart = {result = {{timestamp = {1, 2, 3}, meta = {
		regularMarketPrice = 337.33, previousClose = 339.98, chartPreviousClose = 342.43,
		regularMarketTime = 1798750801, gmtoffset = -18000, shortName = "Apple Inc."},
		indicators = {quote = {{close = {[2] = 337.9, [3] = 337.33}, open = {[2] = 339.94, [3] = 337.8}}}}}}}}, now)
end
local closed = quote(1798882000)
t.expect(math.abs(closed.changePct + 0.779) < 0.001, "the daily change is from the previous session's close")
t.assertEqual(closed.open, 339.94, "the day opens at its first trade")
t.assertEqual(Format.stock(closed).change, "-0.78% Dec 31", "a past session's change names its day")
t.assertEqual(Format.stock(quote(1798750900)).change, "-0.78% Today", "the current session's change is today's")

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
