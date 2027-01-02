-- Quotes and news from Yahoo Finance. Calls wait for the answer, so they run
-- inside `ns.async`. A failed request is reported and answers nil.
local Model = require("apps.stocks.Model")

local CRUMB_URL = "https://query2.finance.yahoo.com/v1/test/getcrumb"
local COOKIE_URL = "https://fc.yahoo.com/"
local NEWS_URL = "https://query2.finance.yahoo.com/v10/finance/quoteSummary/%s?modules=news&crumb=%s"
local CHART_URL = "https://query1.finance.yahoo.com/v8/finance/chart/%s?interval=1d&range=5d"
local RELATED_STORIES = 4

local Market = {}
Market.__index = Market

function Market.new(ns)
	return setmetatable({ns = ns}, Market)
end

local function report(what, err)
	io.stderr:write("stocks: " .. what .. ": " .. tostring(err) .. "\n")
end

-- The news answer needs a crumb, which belongs to the cookie fc.yahoo.com
-- sets; the shared URL session keeps it between the calls.
function Market:readCrumb()
	if self.crumb then return self.crumb end
	pcall(self.ns.fetch, COOKIE_URL)
	local ok, raw = pcall(self.ns.fetch, CRUMB_URL)
	if not ok then report("crumb", raw) return nil end
	raw = tostring(raw or ""):match("^%s*(.-)%s*$")
	if raw == "" then return nil end
	self.crumb = raw
	return raw
end

function Market:news(symbol, count)
	local crumb = self:readCrumb()
	if not crumb then return nil end
	local ok, data = pcall(self.ns.fetch_json, NEWS_URL:format(symbol, crumb))
	if not ok or not data then
		report("news " .. symbol, data)
		self.crumb = nil
		return nil
	end
	return Model.readNews(data, count)
end

function Market:stock(symbol)
	local ok, data = pcall(self.ns.fetch_json, CHART_URL:format(symbol))
	if not ok or not data then report("quote " .. symbol, data) return nil end
	return Model.readStock(symbol, data, self:news(symbol, RELATED_STORIES))
end

return Market
