-- Run from the repository root. See README.md for movie and still export.
package.path = "modules/reel/?.lua;reels/clipjoin/?.lua;" .. package.path
local Reel = require("Reel")
local T = require("Timeline")
local Score = require("Score")

local root = "reels/clipjoin/"
local reel = Reel.load(root .. "views/Reel.etlua", {
	root = root, T = T, shots = require("Shots"),
	samples = tonumber(os.getenv("REEL_SUBFRAMES")) or
		"2 + step(t - 2.85) * step(3.43 - t) + step(t - 6.35) * step(7.5 - t) + step(t - 14.45) * step(15.15 - t)",
})
local mode, output = arg[1], arg[2]
assert(output, "Specify an existing stills directory or a movie output path")
if mode == "stills" then
	for value in assert(arg[3], "Provide comma-separated times"):gmatch("[^,]+") do
		local time = assert(tonumber(value), "Invalid time " .. value)
		reel:still(time, ("%s/frame-%05.2f.png"):format(output, time))
	end
elseif mode == "steps" then
	for i, time in ipairs(T.stills) do
		reel:still(time, ("%s/%02d.png"):format(output, i))
	end
elseif mode == "render" then
	local temporary = os.tmpname()
	local wav = temporary .. ".wav"
	assert(os.rename(temporary, wav))
	local ok, result = xpcall(function()
		local left, right = Score.render()
		Reel.writeWav(wav, Score.sampleRate, left, right)
		return reel:movie(output, { audio = wav, progress = function(frame, total)
			if frame == 1 or frame % 120 == 0 or frame == total then
				print(("Clip Join  %d/%d frames"):format(frame, total))
				io.flush()
			end
		end })
	end, debug.traceback)
	os.remove(wav)
	if not ok then error(result, 0) end
	print(("Rendered %d frames to %s"):format(result, output))
else
	error("Expected render, steps, or stills", 0)
end
os.exit(0)
