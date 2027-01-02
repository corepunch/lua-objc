-- A market that answers at once with invented quotes and no news, for tests
-- that need a filled watchlist without the network.
local Model = require("apps.stocks.Model")

local Market = {}
Market.__index = Market

function Market.new() return setmetatable({}, Market) end

function Market:news() return {} end

function Market:stock(symbol)
	local stock = Model.unquoted(symbol)
	stock.price, stock.changePct, stock.open = 24493.17, symbol == "AAPL" and 0.5 or -0.96, 24701.25
	stock.chartData = {}
	for point = 1, 79 do stock.chartData[point] = stock.price + math.sin(point * 0.31) * 40 end
	return stock
end

return Market
