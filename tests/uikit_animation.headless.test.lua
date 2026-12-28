local t = require("TestKit")
local xml = require("ui.xml")
local layer, progress, appearance, gradient, labelStyle
package.loaded.UIKitNative = {
	_idiom = function() return "phone" end,
	_label = function(text) return {text = text, sizeToFit = function() end} end,
	_font = function(size) return {size = size} end,
	_scaleLabel = function(...) labelStyle = table.pack(...) end,
	_linearGradient = function() return {} end,
	_linearGradientColors = function(...) gradient = table.pack(...) end,
	_animatedLayer = function(...) layer = table.pack(...); return {} end,
	_strokeProgress = function(...) progress = table.pack(...); return {} end,
	_animateLayer = function(...) appearance = table.pack(...) end,
}
local ns = assert(loadfile("lua/embedded/UIKit.lua"))()
local view = xml.render([[
<AnimatedLayer property="translationY" fromValue="0" toValue="-4" duration="2.15"
	curve="easeInOut" autoreverses="true" running="false" contentRotation="0.13" settleDuration="0.32" />
]], {}, ns)
t.assertEqual(layer[1], "translationY")
t.assertEqual(layer[3], -4)
t.assertEqual(layer[4], 2.15)
t.expect(layer[6], "repeat reverses")
t.assertEqual(layer[8], 0.32)
t.assertEqual(layer[9], false, "an inactive effect stays at rest")
t.assertEqual(layer[10], 0.13)
ns.animateLayer(view, "scale", {fromValue = 0.5, duration = 0.48, delay = 0.08, damping = 0.72})
t.assertEqual(appearance[1], view)
t.assertEqual(appearance[2], "scale")
t.assertEqual(appearance[5], 0.08)
t.assertEqual(appearance[7], 0.72)
xml.render('<ProgressView value="0.32" style="circular" thickness="5" duration="0.22" />', {}, ns)
t.assertEqual(progress[1], 0.32)
t.expect(progress[2])
t.assertEqual(progress[3], 5)
t.assertEqual(progress[4], 0.22)
local bar = xml.render('<ProgressView value="0" thickness="10" />', {}, ns)
t.expect(bar.fillWidth and not progress[2])
t.assertEqual(progress[4], 0, "progress is immediate unless explicitly animated")
xml.render('<LinearGradient colors="red,green,blue" locations="0,0.35,1" />', {}, ns)
t.assertEqual(gradient[7][2], 0.35)
xml.render('<RadialGradient colors="systemBlue,clear" center="topTrailing" centerOffsetX="-54" centerOffsetY="58" endRadius="160" />', {}, ns)
t.assertEqual(gradient[3], 1)
t.assertEqual(gradient[4], 0)
t.assertEqual(gradient[5], -54)
t.assertEqual(gradient[6], 58)
t.assertEqual(gradient[8], 160)
xml.render('<Label text="Heading" textStyle="largeTitle" isHeader="true" size="33" />', {}, ns)
t.assertEqual(labelStyle[1].font.size, 33)
t.assertEqual(labelStyle[2], "largeTitle")
t.expect(labelStyle[3] and labelStyle[4])
xml.render('<Label text="Body" textStyle="body" />', {}, ns)
t.assertEqual(labelStyle[2], "body")
t.assertEqual(labelStyle[4], false, "use the preferred font unless a custom size was supplied")
os.exit(t.summary() and 0 or 1)
