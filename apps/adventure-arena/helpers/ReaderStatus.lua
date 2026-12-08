local Plurals = require("apps.adventure-arena.helpers.Plurals")

-- The reader's own lines that are made of numbers: the running head's second
-- line and the score toast.
local ReaderStatus = {}

-- The running head's second line: moves for a story that counts them,
-- otherwise the score.
function ReaderStatus.progress(strings, statusLine, score, maxScore, moves)
	if statusLine == "moves" then
		return Plurals.format(strings, "moveCount", moves or 0)
	end
	return maxScore > 0 and string.format(strings.scoreOf, score, maxScore) or string.format(strings.scoreOnly, score)
end

function ReaderStatus.saved(strings, statusLine, score, maxScore, moves)
	local status = ReaderStatus.progress(strings, statusLine, score, maxScore, moves)
	if statusLine == "moves" then return status end
	local count = statusLine == "time" and string.format(strings.timeCount, moves)
		or Plurals.format(strings, "moveCount", moves)
	return status .. " · " .. count
end

function ReaderStatus.toast(strings, change)
	return (change > 0 and "+" or "−") .. Plurals.format(strings, "pointCount", math.abs(change))
end

return ReaderStatus
