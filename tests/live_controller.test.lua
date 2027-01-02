_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local Controller = require("apps.stocks.Controller")

local originalAsync = ns.async
local originalFetchJSON = ns.fetch_json
local originalFetch = ns.fetch

local loadingCalls = {}
local rows
local controller = Controller.new()
controller.showSelected = function() end
controller.stockList = {
	showLoading = function() table.insert(loadingCalls, "show") end,
	hideLoading = function() table.insert(loadingCalls, "hide") end,
	clearRows = function() rows = nil end,
	replaceRows = function(_, value) rows = value end,
	selectRow = function() end,
}
controller.selectedSymbol = "^IXIC"

-- Run the app coroutine inline so the test can verify its lifecycle without
-- opening a window or making network requests.
ns.async = function(fn) fn() end
ns.fetch = function() return "" end
ns.fetch_json = function()
	return {
		chart = { result = { { meta = {
			regularMarketPrice = 101,
			chartPreviousClose = 100,
			shortName = "Example Corp",
		}, timestamp = {1, 2, 3, 4}, indicators = { quote = {{
			close = {[1] = 100, [3] = 100.5, [4] = 101},
		}} } } } },
	}
end

controller:refresh()

t.assertEqual(table.concat(loadingCalls, ","), "show,hide",
	"refresh starts and stops the native loading indicator")
t.assertEqual(#rows, #require("apps.stocks.Model").symbols + 1,
	"refresh includes Business News and every watchlist row")
t.assertEqual(rows[2].price, "$101.00", "refresh formats fetched prices")
t.assertEqual(#controller.stockData["^IXIC"].chartData, 3,
	"intraday parsing continues after a missing close value")

-- A later failure takes the price away instead of leaving an old one.
ns.fetch_json = function() error("offline") end
controller:refresh()
t.assertEqual(rows[2].price .. rows[2].change, "--", "a failed quote shows no price and no change")
t.assertEqual(rows[2].name, "NASDAQ Composite", "a failed quote keeps the company's name")

ns.async = originalAsync
ns.fetch_json = originalFetchJSON
ns.fetch = originalFetch

os.exit(t.summary() and 0 or 1)
