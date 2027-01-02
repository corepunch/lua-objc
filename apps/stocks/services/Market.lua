-- Quotes and news from Yahoo Finance. Calls wait for the answer, so they run
-- inside `ns.async`. A failed request is reported and answers nil.
local Model = require("apps.stocks.Model")

local NEWS_URL = "https://query1.finance.yahoo.com/v1/finance/search?q=%s&newsCount=%d&quotesCount=0"
local CHART_URL = "https://query1.finance.yahoo.com/v8/finance/chart/%s?interval=5m&range=1d"
-- Asked for, so enough remain once stories about other companies are left out.
local NEWS_REQUESTED = 20

local Market = {}
Market.__index = Market

function Market.new(ns)
	return setmetatable({ns = ns}, Market)
end

local function report(what, err)
	io.stderr:write("stocks: " .. what .. ": " .. tostring(err) .. "\n")
end

local function escape(symbol)
	return (symbol:gsub("[^%w]", function(char) return ("%%%02X"):format(char:byte()) end))
end

function Market:request(what, url, ...)
	local ok, data = pcall(self.ns.fetch_json, url:format(...))
	if ok and type(data) == "table" then return data end
	report(what, data)
end

-- At most `count` recent stories about `symbol`, newest first as Yahoo lists
-- them, or nil when the request failed. `any` keeps every story it found.
function Market:news(symbol, count, any)
	local data = self:request("news " .. symbol, NEWS_URL, escape(symbol), NEWS_REQUESTED)
	return data and Model.readNews(data, count, not any and symbol or nil)
end

function Market:stock(symbol)
	local data = self:request("quote " .. symbol, CHART_URL, escape(symbol))
	return data and Model.readStock(symbol, data)
end

return Market
