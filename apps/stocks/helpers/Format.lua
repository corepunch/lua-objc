-- Turns stocks and articles into what the templates show.
local Format = {}

local GAIN, LOSS, UNKNOWN = "systemGreen", "systemRed", "secondary"

-- The day's change and its color; no text when there is no quote.
local function changeOf(stock, suffix)
	local change = stock.changePct
	if not change then return "", UNKNOWN end
	return string.format("%+.2f%%", change) .. (suffix or ""), change >= 0 and GAIN or LOSS
end

function Format.money(value)
	if value == nil then return "--" end
	return string.format("$%.2f", value)
end

function Format.compact(value)
	if value == nil then return "--" end
	if value >= 1e12 then return string.format("%.2fT", value / 1e12) end
	if value >= 1e9 then return string.format("%.2fB", value / 1e9) end
	if value >= 1e6 then return string.format("%.2fM", value / 1e6) end
	return string.format("%.0f", value)
end

-- A watchlist row.
function Format.row(symbol, stock)
	local change, color = changeOf(stock)
	return {
		id = symbol, symbol = symbol, name = stock.name,
		price = Format.money(stock.price), change = change,
		changeColor = color, chartData = stock.chartData or {},
	}
end

-- Articles dealt into two columns, which a narrow page stacks. Nil is news
-- still on its way; an empty list is no news.
function Format.news(articles)
	local columns = {{}, {}}
	for index, article in ipairs(articles or {}) do
		table.insert(columns[(index - 1) % 2 + 1], article)
	end
	return {loading = articles == nil, empty = articles ~= nil and #articles == 0, columns = columns}
end

-- What the stock page shows. Figures come in two halves of two columns, so a
-- narrow page can put one half under the other.
function Format.stock(stock, articles)
	local money, compact = Format.money, Format.compact
	local change, color = changeOf(stock, " " .. (stock.session or "Today"))
	local series = {}
	for _, value in ipairs(stock.chartData or {}) do table.insert(series, string.format("%.4f", value)) end
	return {
		symbol = stock.symbol, name = stock.name, price = money(stock.price),
		change = change, changeColor = color,
		loading = stock.loading == true,
		series = table.concat(series, " "),
		metrics = {
			{
				{{"Open", money(stock.open)}, {"High", money(stock.dailyHigh)}, {"Low", money(stock.dailyLow)}},
				{{"Vol", compact(stock.volume)}, {"P/E", "--"}, {"Mkt Cap", compact(stock.marketCap)}},
			},
			{
				{{"52W H", money(stock.fiftyTwoWeekHigh)}, {"52W L", money(stock.fiftyTwoWeekLow)}, {"Avg Vol", "--"}},
				{{"Yield", "--"}, {"Beta", "--"}, {"EPS", "--"}},
			},
		},
		news = Format.news(articles),
	}
end

return Format
