local xml = require("ui.xml")
local Manifest = require("data.manifest")
local Model = require("data.model")
local PageStack = require("data.pagestack")
local Controller = {}
Controller.__index = Controller

function Controller.new(platform)
	return setmetatable({ns = platform or require("ns")}, Controller)
end

function Controller:createWindow()
	local ns = self.ns
	local config, refs = xml.renderFile("demo/page-stack/views/layouts/Window.etlua", {}, ns)
	self.pages = PageStack.new({ns = ns, navigation = refs.navigation, host = refs.root,
		manifest = Manifest.load("demo/page-stack/app.xml"), routes = require("demo.page-stack.routes"),
		module = "demo.page-stack", viewsDir = "demo/page-stack/views/",
		store = Model.bind(require("demo.page-stack.Store")())})
	return ns.Window(config)
end

return Controller
