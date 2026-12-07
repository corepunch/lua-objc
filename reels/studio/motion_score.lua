local Reel = require("Reel")
local T = require("reels.studio.motion_timeline")
local Voice, Audio = Reel.instruments, Reel.audio
local Score = {duration = T.duration, sampleRate = 44100}

function Score.render(renameAt)
	local mix = Audio.new(Score.duration, Score.sampleRate)
	local hz, kicks = Audio.midiHz, {}
	local chords = {{48, 60, 67, 74}, {45, 60, 64, 71}, {41, 57, 64, 69}, {43, 62, 67, 71}}
	for bar = 0, math.floor(Score.duration / 2) do
		local at = bar * 2
		local chord = chords[bar % #chords + 1]
		Voice.bass(mix, at, hz(chord[1]), 0.72, 0.17)
		Voice.bass(mix, at + 1.26, hz(chord[1] + 12), 0.38, 0.09)
		for i, note in ipairs({chord[2], chord[3], chord[4], chord[3], chord[2], chord[4]}) do
			Voice.pluck(mix, at + ({0, .25, .75, 1, 1.25, 1.75})[i], hz(note), {
				level = i == 1 and .088 or .058, pan = i % 2 == 0 and .36 or .64, send = .17,
			})
		end
		if bar >= 1 and bar * 2 < T.close then
			for _, beat in ipairs({0, 1}) do
				table.insert(kicks, at + beat)
				Voice.kick(mix, at + beat)
			end
			Voice.hat(mix, at + .5, false, .032, .65)
			Voice.hat(mix, at + 1.5, false, .026, .32)
		end
	end
	for _, hit in ipairs({2.95, T.openChat, T.dismiss, T.followup, T.edit, T.tilt, T.dive, T.gameChat, T.racing, T.gameDismiss, T.close}) do
		Voice.whoosh(mix, hit - .20, hit + .26)
	end
	for i, hit in ipairs({.41, .67, .93, T.send, T.reply, renameAt or T.changed, T.tested, T.followup + .40,
		T.updated, T.gameChange, T.racingChange, T.close + .19, T.close + .39, T.close + .62}) do
		Voice.bell(mix, hit, hz(73 + (i % 5) * 2), .36 + (i % 3) * .14)
	end
	return mix:master({kicks = kicks, gain = function(t)
		return .81 * math.min(1, t / .035) * Audio.fadeOut(t, Score.duration - .8, Score.duration)
	end})
end

return Score
