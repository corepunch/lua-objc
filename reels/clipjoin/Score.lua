local Reel = require("Reel")
local T = require("Timeline")
local I, Audio = Reel.instruments, Reel.audio

local Score = { sampleRate = 44100 }
function Score.render()
	local mix = Audio.new(T.duration, Score.sampleRate)
	local hz = Audio.midiHz
	local phrases = {
		{ 48, 60, 67, 72 }, { 45, 60, 64, 69 },
		{ 41, 57, 60, 65 }, { 43, 59, 62, 67 },
	}
	local kicks = {}
	for bar = 0, 7 do
		local at = bar * 2
		local phrase = phrases[bar % #phrases + 1]
		I.bass(mix, at + 0.015, hz(phrase[1]), 0.43, 0.15)
		I.bass(mix, at + 1.01, hz(phrase[1]), 0.38, 0.10)
		for i, note in ipairs({ phrase[2], phrase[3], phrase[4], phrase[3], phrase[2], phrase[4] }) do
			I.pluck(mix, at + ({ 0, 0.25, 0.75, 1, 1.25, 1.75 })[i], hz(note), {
				level = i == 1 and 0.083 or 0.052, pan = i % 2 == 0 and 0.4 or 0.6, send = 0.18,
			})
		end
		if bar >= 1 then
			for _, beat in ipairs({ 0, 1 }) do
				table.insert(kicks, at + beat)
				I.kick(mix, at + beat)
			end
			I.hat(mix, at + 0.75, false, 0.025, 0.66)
			I.hat(mix, at + 1.75, false, 0.022, 0.35)
		end
	end
	for i, at in ipairs(T.taps) do I.blip(mix, at, hz(79 + 2 * i), 0.36 + i * 0.09) end
	for _, at in ipairs({ T.picker, T.assembly, T.filterPanel, T.share }) do
		I.whoosh(mix, at - 0.11, at + 0.23)
	end
	I.blip(mix, T.filter, hz(88), 0.6)
	I.blip(mix, T.export, hz(84), 0.55)
	for i, note in ipairs({ 72, 76, 79, 84 }) do
		I.bell(mix, T.closing + (i - 1) * 0.095, hz(note), 0.26 + 0.15 * i)
	end
	return mix:master({ kicks = kicks, gain = function(t)
		return 0.78 * math.min(1, t / 0.03) * Audio.fadeOut(t, T.duration - 1.15, T.duration)
	end })
end

return Score
