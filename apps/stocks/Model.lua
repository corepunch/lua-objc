-- Market data as plain Lua: the watchlist, the sample quotes shown until (or
-- instead of) a quote arrives, and the readers of Yahoo Finance's answers.
-- There is no sample news: an invented story would read as a real one.
-- Requests are services/Market.lua.
local Model = {}

Model.symbols = {
	"^IXIC", "AAPL", "GOOGL", "MSFT", "AMZN", "META",
	"TSLA", "NVDA", "JPM", "V",  "WMT",
}

local STOCKS = {
	["^IXIC"] = { name = "NASDAQ Composite", price = 21178.58 },
	AAPL = { name = "Apple Inc.", price = 229.35 },
	GOOGL = { name = "Alphabet Inc.", price = 196.52 },
	MSFT = { name = "Microsoft Corporation", price = 527.75 },
	AMZN = { name = "Amazon.com, Inc.", price = 230.19 },
	META = { name = "Meta Platforms, Inc.", price = 769.30 },
	TSLA = { name = "Tesla, Inc.", price = 309.26 },
	NVDA = { name = "NVIDIA Corporation", price = 180.00 },
	JPM = { name = "JPMorgan Chase & Co.", price = 295.77 },
	V = { name = "Visa Inc.", price = 337.54 },
	WMT = { name = "Walmart Inc.", price = 102.74 },
}

local function contains(values, needle)
	for _, value in ipairs(values or {}) do
		if value == needle then return true end
	end
	return false
end

local function relativeTime(unixTime)
	local now = os.time()
	local diff = math.max(0, now - unixTime)
	if diff < 60 then return "Just now" end
	if diff < 3600 then return math.floor(diff / 60) .. "m" end
	if diff < 86400 then return math.floor(diff / 3600) .. "h" end
	return math.floor(diff / 86400) .. "d"
end

-- The tickers Yahoo files a company's stories under, when not its own symbol.
local NEWS_TICKERS = { GOOGL = { "GOOG", "GOOGN" } }

local function isAbout(item, symbol)
	if contains(item.relatedTickers, symbol) then return true end
	for _, ticker in ipairs(NEWS_TICKERS[symbol] or {}) do
		if contains(item.relatedTickers, ticker) then return true end
	end
	return false
end

-- Articles from a search answer, at most `count`, or nil when it is not one.
-- Search also finds stories that only mention the words, so with `symbol`
-- only those Yahoo files under that ticker are kept.
function Model.readNews(data, count, symbol)
	if type(data.news) ~= "table" then return nil end
	local articles = {}
	for _, item in ipairs(data.news) do
		if #articles >= count then break end
		if item.title and (not symbol or isAbout(item, symbol)) then
			table.insert(articles, {
				title = item.title,
				source = item.publisher or "",
				time = item.providerPublishTime and relativeTime(item.providerPublishTime) or "",
			})
		end
	end
	return articles
end

function Model.sampleStock(symbol)
	local info = STOCKS[symbol] or { name = symbol, price = 100 }
	local seed = 0
	for i = 1, #symbol do seed = seed + symbol:byte(i) end
	local previous = info.price * (0.994 + (seed % 9) / 1000)
	local chartData = {}
	for point = 1, 79 do
		local progress = (point - 1) / 78
		local drift = (info.price - previous) * progress
		local wave = math.sin(point * 0.31 + seed) * info.price * 0.0018
		chartData[point] = previous + drift + wave
	end
	chartData[#chartData] = info.price
	return {
		symbol = symbol,
		name = info.name,
		price = info.price,
		prevClose = previous,
		changePct = ((info.price - previous) / previous) * 100,
		dailyHigh = info.price * 1.006,
		dailyLow = info.price * 0.991,
		volume = 48219300 + seed * 1000,
		open = previous * 1.001,
		marketCap = symbol == "^IXIC" and nil or info.price * 15200000000,
		fiftyTwoWeekHigh = info.price * 1.18,
		fiftyTwoWeekLow = info.price * 0.71,
		chartData = chartData,
	}
end

-- The first number of a series, which has gaps where nothing traded.
local function first(series, count)
	for index = 1, count do
		if series[index] ~= nil then return series[index] end
	end
end

-- The day of the quoted session where the exchange is, when it is not today:
-- at a weekend the last change is Friday's.
local function pastSession(meta, now)
	if not meta.regularMarketTime then return nil end
	local offset = meta.gmtoffset or 0
	local session = meta.regularMarketTime + offset
	if os.date("!%Y%m%d", session) == os.date("!%Y%m%d", now + offset) then return nil end
	return (os.date("!%b %d", session):gsub(" 0", " "))
end

-- A stock from a one-day chart answer, or nil. Its `chartPreviousClose` is the
-- close before the charted range, so only a one-day chart gives the day's change.
function Model.readStock(symbol, data, now)
	local results = data.chart and data.chart.result
	if not results or #results == 0 then
		return nil
	end

	local entry = results[1]
	local meta = entry.meta
	if not meta then
		return nil
	end

	local price = meta.regularMarketPrice
	local prev = meta.previousClose or meta.chartPreviousClose
	local name = meta.shortName or meta.longName or symbol

	if not price or not prev or prev == 0 then
		return nil
	end

	local change = ((price - prev) / prev) * 100

	local chartData, open = nil, meta.regularMarketOpen
	if entry.indicators then
		local quote = entry.indicators.quote
		if quote and #quote > 0 and quote[1].close then
			local raw = quote[1].close
			chartData = {}
			local count = entry.timestamp and #entry.timestamp or 0
			if count == 0 then
				for key in pairs(raw) do
					if type(key) == "number" and key > count then count = key end
				end
			end
			open = open or first(quote[1].open or {}, count)
			for index = 1, count do
				local v = raw[index]
				if v ~= nil then
					table.insert(chartData, v)
				end
			end
		end
	end

	return {
		symbol = symbol,
		name = name,
		price = price,
		prevClose = prev,
		changePct = change,
		dailyHigh = meta.regularMarketDayHigh,
		dailyLow = meta.regularMarketDayLow,
		volume = meta.regularMarketVolume,
		session = pastSession(meta, now or os.time()),
		open = open,
		marketCap = meta.marketCap,
		fiftyTwoWeekHigh = meta.fiftyTwoWeekHigh,
		fiftyTwoWeekLow = meta.fiftyTwoWeekLow,
		chartData = chartData,
	}
end

return Model
