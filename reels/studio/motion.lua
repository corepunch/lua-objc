-- Render the portrait Luapp promo from the repository root.
package.path = "modules/reel/?.lua;" .. package.path
local Reel = require("Reel")
local Shots = require("reels.studio.motion_shots")
local Score = require("reels.studio.motion_score")
local Timeline = require("reels.studio.motion_timeline")
local renameAt = os.getenv("LUAPP_RENAME_AFTER_CLOSE") == "1" and Timeline.lateChange or Timeline.changed

local data = {
	shots = Shots,
	stills = "build/luapp-native/iphone/",
	media = "build/luapp-motion/",
	duration = Score.duration,
	T = Timeline,
	renameAt = renameAt,
	samples = tonumber(os.getenv("REEL_SUBFRAMES")) or
		"1 + step(t - .3) * step(1.7 - t) + step(t - T.tilt) * step(T.dive + .23 - t)",
}
local reel = Reel.load("reels/studio/views/Motion.etlua", data)
local mode, output = arg[1], assert(arg[2], "Provide an output path")
if mode == "stills" then
	for value in assert(arg[3], "Provide comma-separated times"):gmatch("[^,]+") do
		local time = assert(tonumber(value), "Invalid time " .. value)
		reel:still(time, ("%s/frame-%05.2f.png"):format(output, time))
	end
elseif mode == "render" or mode == "clip" then
	local from = mode == "clip" and assert(tonumber(arg[3]), "Provide the start time") or 0
	local to = mode == "clip" and assert(tonumber(arg[4]), "Provide the end time") or Score.duration
	local wav = output .. ".wav"
	local left, right = Score.render(renameAt)
	if mode == "clip" then
		local first = math.floor(from * 30 + .5) / 30
		local last = math.floor(to * 30 + .5) / 30
		local startSample, endSample = math.floor(first * Score.sampleRate), math.floor(last * Score.sampleRate)
		local clippedLeft, clippedRight = {}, {}
		for i = startSample + 1, endSample do
			table.insert(clippedLeft, left[i])
			table.insert(clippedRight, right[i])
		end
		left, right = clippedLeft, clippedRight
	end
	Reel.writeWav(wav, Score.sampleRate, left, right)
	local frames = reel:movie(output, {from = from, to = to, audio = wav, bitrate = 9000000, progress = function(frame, total)
		if frame == 1 or frame % 90 == 0 or frame == total then
			print(("Luapp  %d/%d frames"):format(frame, total))
			io.flush()
		end
	end})
	os.remove(wav)
	print(("Rendered %d frames to %s"):format(frames, output))
else
	error("Expected stills, render, or clip")
end
os.exit(0)
