_G.__headless = true
package.path = "modules/reel/?.lua;" .. package.path

local t = require("TestKit")
local xml = require("ui.xml")
local Reel = require("Reel")
local Score = require("reels.studio.motion_score")
local T = require("reels.studio.motion_timeline")
local source = xml.describeFile("reels/studio/views/Motion.etlua", {duration = Score.duration, samples = 1, T = T}).source
local pen = Reel.Pen.new(nil, Reel.native())
local root = assert(xml.parse(source)[1])
local styles, titles = {}, {}

local function measure(node, parentX)
	if node.kind ~= "element" then return end
	local attr = node.attrs
	local x = parentX + (tonumber(attr.x) or 0)
	if node.tag == "Style" then
		styles[attr.name] = Reel.Pen.style(tonumber(attr.size), attr.weight, nil, tonumber(attr.tracking))
	elseif node.tag == "Text" then
		local style = assert(styles[attr.style])
		local width, words = 0, 0
		for word in attr.text:gmatch("%S+") do
			width, words = width + pen:width(word, style), words + 1
		end
		width = width + math.max(0, words - 1) * style.size * .26
		local left = attr.align == "leading" and x or x - width / 2
		if attr.align == "trailing" then left = x - width end
		t.expect(left >= 0 and left + width <= tonumber(root.attrs.width), attr.text .. " stays in the portrait frame")
		titles[attr.text] = tonumber(attr.at)
	end
	for _, child in ipairs(node.children) do measure(child, x) end
end

measure(root, 0)
t.assertEqual(tonumber(root.attrs.duration), Score.duration, "the story and score have the same duration")
t.expect(titles["Build and run"] < 1 and titles["on your iPhone."] < 1,
	"the opening promises building and running on iPhone")
t.expect(titles["Run it live"] >= T.edit and titles["on iPhone."] < T.tilt,
	"the live iPhone preview is called out during the demo")
t.expect(titles["Build with AI. Run on iPhone."] >= T.close, "the end card repeats the promise")
t.expect(titles["Git and GitHub out of the box."] >= T.close, "the end card mentions built-in source control")
t.expect(T.dive < T.gameChat and T.gameChat < titles["Give this platformer"]
	and titles["Give this platformer"] < titles["Sunset is live."]
	and titles["Sunset is live."] < T.gameChange and T.gameChange < T.racing,
	"platformer gameplay precedes the chat and the sunset reveal")
t.expect(T.racing < titles["Paint my race car white."]
	and titles["Paint my race car white."] < titles["Your car is white now."]
	and titles["Your car is white now."] < T.racingChange and T.racingChange < T.gameDismiss
	and T.gameDismiss < T.close, "the racer opens with chat and ends on gameplay")
t.expect(titles["changed."] and titles["follow-up."], "the live change and follow-up have distinct titles")
t.expect(T.openChat < T.draft and T.draft < T.send and T.send < T.reply and T.reply < T.changed
	and T.changed < T.dismiss and T.dismiss + .37 < T.lateChange,
	"the two tracker options put the rename on opposite sides of dismissal")
t.expect(T.lateChange < T.tested and T.tested < T.followup and T.followup < T.edit,
	"both tracker options leave time to test the full running app")
os.exit(t.summary() and 0 or 1)
