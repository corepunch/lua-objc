-- One app for Mac, iPad and iPhone: the watchlist in the window's sidebar and
-- the chosen stock, or the news, as its content. The platform lays the two
-- out: side by side on a Mac and iPad, one screen at a time on iPhone.
local ns = require("ns")
local xml = require("ui.xml")
local Template = require("ui.template")
local Model = require("apps.stocks.Model")
local Market = require("apps.stocks.services.Market")
local Format = require("apps.stocks.helpers.Format")

local VIEWS = "apps/stocks/views/"
local NEWS = "news"
local NEWS_SYMBOL = "^IXIC"
local NEWS_COUNT, SAMPLE_NEWS_COUNT = 10, 8

local Controller = {}
Controller.__index = Controller

function Controller.new(market)
	local self = setmetatable({
		market = market or Market.new(ns),
		stockData = {},
		selectedSymbol = "^IXIC",
		query = "",
	}, Controller)
	for _, symbol in ipairs(Model.symbols) do self.stockData[symbol] = Model.sampleStock(symbol) end
	return self
end

function Controller:visibleRows()
	local rows = {{id = NEWS, symbol = "Business News", name = "Latest market stories",
		price = "", change = "", chartData = {}}}
	local query = self.query:lower()
	for _, symbol in ipairs(Model.symbols) do
		local stock = self.stockData[symbol]
		if query == "" or symbol:lower():find(query, 1, true) or stock.name:lower():find(query, 1, true) then
			table.insert(rows, Format.row(symbol, stock))
		end
	end
	return rows
end

-- New rows drop the native selection; the shown page's row is selected again
-- without choosing it again.
function Controller:updateSidebar()
	local rows, selected = self:visibleRows(), nil
	for index, row in ipairs(rows) do
		if row.id == self.selectedSymbol then selected = index - 1 end
	end
	self.restoring = true
	self.stockList:replaceRows(rows)
	self.stockList:selectRow(selected, false)
	self.restoring = false
end

function Controller:showSelected()
	if self.selectedSymbol == NEWS then
		local articles = self.generalNews or Model.sampleNews(nil, SAMPLE_NEWS_COUNT)
		self.news:update({newsColumns = Format.newsColumns(articles)})
	else
		self.stock:update({stock = Format.stock(self.stockData[self.selectedSymbol])})
	end
	self.newsPane.hidden = self.selectedSymbol ~= NEWS
	self.stockPane.hidden = self.selectedSymbol == NEWS
end

function Controller:select(symbol)
	self.selectedSymbol = symbol
	self:showSelected()
	ns.showContent(self.window)
end

function Controller:search(query)
	self.query = query
	self:updateSidebar()
end

function Controller:load()
	self.generalNews = self.market:news(NEWS_SYMBOL, NEWS_COUNT) or self.generalNews
	for _, symbol in ipairs(Model.symbols) do
		self.stockData[symbol] = self.market:stock(symbol) or self.stockData[symbol]
	end
	self:updateSidebar()
	self:showSelected()
	self.stockList:hideLoading()
end

function Controller:refresh()
	self.stockList:showLoading()
	ns.async(function() self:load() end)
end

function Controller:actions()
	return {
		refresh = function() self:refresh() end,
		search = function(query) self:search(query) end,
		select = function(_, _, row)
			if row and row.id and not self.restoring then self:select(row.id) end
		end,
	}
end

function Controller:createWindow()
	local actions = self:actions()
	local config, refs = xml.renderFile(VIEWS .. "layouts/Window.etlua", {actions = actions}, ns)
	local sidebar, sidebarRefs = xml.renderFile(VIEWS .. "layouts/Sidebar.etlua", {actions = actions}, ns)
	config.sidebar = sidebar
	self.sidebar, self.searchField, self.stockList = sidebar, sidebarRefs.search, sidebarRefs.stocks
	self.detailPane, self.stockPane, self.newsPane = refs.detail, refs.stock, refs.news
	self.stock = Template.new(self.stockPane, VIEWS .. "pages/Stock.etlua", ns)
	self.news = Template.new(self.newsPane, VIEWS .. "pages/News.etlua", ns)
	self:updateSidebar()
	self:showSelected()
	self.window = ns.Window(config)
	if not _G.__headless then self:refresh() end
	return self.window
end

return Controller
