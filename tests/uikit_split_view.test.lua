_G.__headless = true

-- A window with a sidebar on UIKit: UISplitViewController, chart rows and the
-- Curve they share. macOS cannot load UIKit, so this checks the contract the
-- iOS host compiles; `Curve` itself runs here on AppKit.
local t = require("TestKit")
local ns = require("AppKit")
local xml = require("ui.xml")

local function source(path)
	local file = assert(io.open(path))
	local text = file:read("*a")
	file:close()
	return text
end

local lua = source("lua/embedded/UIKit.lua")
local window = lua:match("function UIKit.Window(.-)\nend\n")
t.expect(window:find("bridge._splitView", 1, true) and window:find("props.sidebarWidth", 1, true),
	"a UIKit window with a sidebar is a split view")
t.expect(window:find('item.id ~= "toggleSidebar"', 1, true), "the system supplies the sidebar button")
t.expect(lua:find("function UIKit.showContent", 1, true) and type(ns.showContent) == "function",
	"both platforms bring the chosen content forward")

local split = source("src/uikit/split_view.m")
t.expect(split:find("UISplitViewControllerColumnSecondary : UISplitViewControllerColumnPrimary", 1, true),
	"a phone starts on the sidebar until something is chosen")
t.expect(split:find("if (split.collapsed) [split showColumn", 1, true), "choosing pushes the content only on a phone")

local hosting = source("src/uikit/hosting.m")
t.expect(hosting:find("self.splitViewController%s*%? %(id<LuaHorizontalEdges>%)self.view.safeAreaLayoutGuide"),
	"content beside a floating sidebar starts after it")

-- Curve from a template, as both platforms read it.
local curve = xml.render('<Curve data="1 3 2.5" strokeColor="systemGreen" width="100" height="40" />', {}, ns)
t.assertEqual(curve.className, "LuaPathView", "a series draws one path")
t.expect(not curve.closed, "the line is open")
local missing = xml.render('<Curve data="1" strokeColor="systemGreen" height="40" />', {}, ns)
t.expect(missing.className ~= "LuaPathView", "one value says the chart is unavailable")
t.expect(not pcall(xml.render, '<Curve data="1 x" />', {}, ns), "a word in the series is an error")

os.exit(t.summary() and 0 or 1)
