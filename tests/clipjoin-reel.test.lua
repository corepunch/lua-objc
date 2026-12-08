_G.__headless = true
package.path = "modules/reel/?.lua;reels/clipjoin/?.lua;" .. package.path

local t = require("TestKit")
local Reel = require("Reel")
local shots = require("Shots")
local reel = Reel.load("reels/clipjoin/views/Reel.etlua", {
	root = "reels/clipjoin/", T = require("Timeline"), shots = shots, samples = 1,
})
local canvas = reel:canvas()
reel:draw(canvas, 0)

local function hasWhitePixels(left, right, top, bottom)
	for x = left, right, 2 do
		for y = top, bottom, 2 do
			local red, green, blue = canvas:pixel(x, y)
			if red > 0.8 and green > 0.8 and blue > 0.8 then return true end
		end
	end
	return false
end

t.expect(hasWhitePixels(85, 154, 135, 175), "the first frame shows the app icon")
t.expect(hasWhitePixels(178, 355, 135, 175), "the first frame shows the Clip Join wordmark")
t.expect(not hasWhitePixels(156, 177, 135, 175), "the opener keeps the gap after the app icon clear")
t.expect(hasWhitePixels(82, 650, 310, 410), "the headline is visible from the first frame")

local _, greenInShadow = canvas:pixel(540, 1289)
local _, greenBelowShadow = canvas:pixel(540, 1328)
t.expect(greenBelowShadow - greenInShadow > 0.035, "the front card casts a shadow below its lower edge")

local cards = {}
shots.opener.draw({ place = function(_, card) table.insert(cards, card) end }, 0, { assets = {} })
t.assertEqual(#cards, 3, "the opening composition has three cards")
for _, card in ipairs(cards) do
	t.assertEqual(card.alpha, 1, "each card is fully visible on the first frame")
	t.assertEqual(card.anchor[1], cards[1].anchor[1], "the opening cards have the same width")
	t.assertEqual(card.anchor[2], cards[1].anchor[2], "the opening cards have the same height")
end

os.exit(t.summary() and 0 or 1)
