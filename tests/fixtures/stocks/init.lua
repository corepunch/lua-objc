-- The Stocks app over the fixture market, filled before its window is measured.
local Controller = require("apps.stocks.Controller")
local Market = require("tests.fixtures.stocks.market")

local App = {}
App.__index = App
function App.new() return setmetatable({controller = Controller.new(Market.new())}, App) end
function App:createWindow()
	local window = self.controller:createWindow()
	self.controller:load()
	return window
end
return App
