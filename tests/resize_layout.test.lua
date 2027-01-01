-- Dragging a sidebar lays the page out at every step, often at half points.
_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local bridge = require("AppKitNative")
local xml = require("ui.xml")
local WebPage = require("ui.webpage")

local function measurements(view, width)
	view.frameSize = ns.Size(width, 400)
	local before = bridge._nativeMeasurementCount()
	view:layout(width)
	return bridge._nativeMeasurementCount() - before
end

local nested = "<Label id='title' text='Title' />"
for _ = 1, 6 do nested = "<HStack>" .. nested .. "</HStack>" end
local labels, refs = xml.render("<VStack>" .. nested .. "</VStack>", {}, ns)
measurements(labels, 300)
t.expect(measurements(labels, 320) <= 4, "nested stacks measure a label once per line mode in one pass")
local narrow = refs.title.size.width
refs.title.text = "A considerably longer title"
labels:layout(320)
t.expect(refs.title.size.width > narrow, "a changed label is measured again")

local function buttons()
	return (xml.render("<VStack><Button title='One' /><Button title='Two' /></VStack>", {}, ns))
end
local plain = measurements(buttons(), 300)
local tabs = ns.TabView { tabs = { { __tab = true, title = "Page", content = buttons() } } }
local host = ns.VStack { tabs }
measurements(host, 300)
t.assertEqual(measurements(host, 320), plain + 1, "a tab measures itself and lays its page out once")

local page = WebPage.new()
local player, p = xml.render([[
<VStack clipsToBounds="true">
	<WebView id="web" page="page" maxWidth="infinity" maxHeight="infinity" />
</VStack>]], { page = page }, ns)
player.frameSize = ns.Size(802.5, 451.5)
player:layout(802.5)
t.assertSize(p.web, 803, 452, "a web page covers the fraction of a point WebKit leaves blank")
player.frameSize = ns.Size(803, 452)
player:layout(803)
t.assertSize(p.web, 803, 452, "a whole-point web page keeps its size")

os.exit(t.summary() and 0 or 1)
