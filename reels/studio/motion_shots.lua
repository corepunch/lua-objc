local Reel = require("Reel")
local T = require("reels.studio.motion_timeline")
local Shape, C, Pen = Reel.Shape, Reel.curves, Reel.Pen
local ease, mix = C.ease, C.mix
local Shots = {}

local INK, PAPER = "#151328", "#FFFBF7"
local PROMPT_FIRST = "Rename Today to My Habits."
local PROMPT_SECOND = "Keep my checklist and progress."
local SCREEN = {w = 402, h = 874}
local TRACKER_HEIGHT = 402
local CLIPS = {platformer = 108, ["platformer-edited"] = 108, racing = 108, ["racing-edited"] = 108}
local CARD = {
	{scene = "platformer", x = 225, y = 1165, angle = -.20, w = 301, rim = "#A5EDFF"},
	{scene = "racing", x = 853, y = 1230, angle = .18, w = 308, rim = "#CCF2AB"},
	{scene = "habit", x = 540, y = 1130, angle = -.025, w = 365, rim = "#FFD3B9"},
}

local function media(node, context)
	node.data = context.data
	node.native = context.native
	local cache = node.data.motionImages
	if not cache then
		local function load(name) return node.native.image(node.data.stills .. name .. ".png") end
		local renamed = load("chat-full-reply")
		cache = {
			habit = load("habit"), platformer = load("platformer"), racing = load("racing"),
			trackerRenamed = renamed, trackerTested = load("chat-full-tested"),
			followup = load("chat-followup"), stats = load("stats"),
			trackerBackdrop = node.native.image(node.data.media .. "habit-chat-backdrop.png"),
			edited = renamed,
		}
		local source = load("source")
		cache.code = source:crop(24, 1440, 1272, 1250)
		cache.followupCloseup = cache.followup:crop(36, 447, 1248, 1031)
		node.data.motionImages = cache
	end
	node.images = cache
end

local function clipFrame(node, name, fraction)
	local index = 1 + math.floor(C.progress(fraction, 0, 1) * (CLIPS[name] - 1))
	local file = ("%s%s/%03d.jpg"):format(node.data.media, name, index)
	if node.frameFile ~= file then
		node.frame, node.frameFile = node.native.image(file), file
	end
	return node.frame
end

local function card(pen, asset, x, y, w, h, angle, alpha, color)
	pen:place({x = x, y = y, anchor = {w / 2, h / 2}, rotation = angle, alpha = alpha}, function()
		local edge = Shape.roundedRect(-5, -5, w + 10, h + 10, 39)
		pen:shadow({dy = 28, blur = 58, color = "#090817AA"})
		pen:fill(edge, INK)
		pen:shadow()
		pen:save()
		pen:clip(Shape.roundedRect(0, 0, w, h, 35))
		pen.canvas:image(asset, 0, 0, w, h)
		pen:restore()
		pen:stroke(edge, color, 3, .66)
	end)
end

Shots.open = {setup = media}
function Shots.open.draw(pen, t, node)
	local depart = ease(t, 2.45, 3.08, "inOutCubic")
	for i, item in ipairs(CARD) do
		local time = .16 + .14 * i
		local arrive = C.spring(t - time, .77, .70)
		local drift = math.sin(t * 2.1 + i) * 8
		local x = 540 + (item.x - 540) * arrive + (item.x - 540) * depart * .78
		local y = item.y + (1 - arrive) * (330 + 115 * i) + depart * (370 + 90 * i) + drift
		card(pen, node.images[item.scene], x, y, item.w, item.w * 2.173, item.angle * arrive + depart * .12,
			ease(t, time, time + .18, "outQuart") * (1 - depart), item.rim)
	end
end

local function tapRing(pen, t, at, x, y)
	local phase = C.progress(t, at - .09, at + .46)
	if phase > 0 and phase < 1 then
		pen:stroke(Shape.circle(x, y, mix(10, 31, phase)), "#6040C8", 2.5, (1 - phase) ^ 1.4)
	end
end

local function trackerChat(pen, t, backdrop)
	local shown = ease(t, T.openChat, T.openChat + .36, "outQuart")
		* (1 - ease(t, T.dismiss, T.dismiss + .37, "inOutCubic"))
	if shown <= 0 then return end
	local height = SCREEN.h - TRACKER_HEIGHT
	local sent = ease(t, T.send, T.send + .17, "outQuart")
	local length = #PROMPT_FIRST + #PROMPT_SECOND
	local typed = math.floor(length * C.progress(t, T.draft, T.send - .08))
	pen:rect(0, 0, SCREEN.w, SCREEN.h, "#19162D", .05 * shown)
	pen:place({y = SCREEN.h - height * shown}, function()
		local sheet = Shape.roundedRect(0, 0, SCREEN.w, height + 26, 26)
		pen:clip(sheet)
		pen.canvas:image(backdrop, 0, 0, SCREEN.w, height)
		pen:fill(sheet, "#30234C", .43)
		pen:stroke(sheet, "#EBE2FA", 2, .92)
		pen:fill(Shape.roundedRect(183, 12, 36, 4, 2), "#5C4E74", .70)

		local arrive = ease(t, T.draft - .06, T.draft + .09, "outQuart")
		pen:place({x = 62, y = 52 + 6 * (1 - arrive) - 8 * sent, alpha = arrive}, function()
			local bubble = Shape.roundedRect(0, 0, 314, 77, 23)
			local isSent = t >= T.send
			pen:fill(bubble, isSent and "#3755DC" or "#F6F0FF")
			if not isSent then pen:stroke(bubble, "#7562A9", 1.25) end
			local style = Pen.style(19, "semibold", isSent and PAPER or "#22163A")
			local first = PROMPT_FIRST:sub(1, typed)
			local second = PROMPT_SECOND:sub(1, math.max(0, typed - #PROMPT_FIRST))
			pen:text(first, style, 18, 30, "leading")
			pen:text(second, style, 18, 54, "leading")
			if typed < length then
				local nextLine = typed >= #PROMPT_FIRST
				local advance = pen:width(nextLine and second or first, style)
				pen:rect(20 + advance, nextLine and 39 or 15, 1.8, 18, "#5141AC", .90)
			end
		end)

		local answered = ease(t, T.reply, T.reply + .23, "outQuart")
		pen:place({x = 23, y = 149 + 10 * (1 - answered), alpha = answered}, function()
			pen:fill(Shape.roundedRect(0, 0, 338, 85, 23), "#FAF6FF", .94)
			pen:fill(Shape.circle(23, 24, 13), "#704ED3")
			pen:symbol("sparkles", 23, 24, 15, PAPER)
			pen:text("Luapp", Pen.style(13, "bold", "#513294"), 45, 28, "leading")
			pen:text("Done. Check the heading above.", Pen.style(17, "medium", INK), 17, 61, "leading")
		end)
	end)
end

local function liveTracker(pen, t, images, renameAt)
	local key = t < renameAt and "habit" or t < T.tested and "trackerRenamed" or "trackerTested"
	pen.canvas:image(images[key], 0, 0, SCREEN.w, SCREEN.h)
	trackerChat(pen, t, images.trackerBackdrop)
	tapRing(pen, t, T.openChat - .06, 199, 768)
	tapRing(pen, t, T.tested, 343, 322)

	local glow = ease(t, renameAt - .04, renameAt + .13, "outQuart")
		* (1 - ease(t, renameAt + .38, renameAt + .99, "inOutCubic"))
	if glow > 0 then
		local focus = Shape.roundedRect(13, 86, 150, 43, 12)
		pen:fill(focus, "#FFE892", .25 * glow)
		pen:stroke(focus, "#7652DE", 2.4, glow)
		pen:symbol("sparkle", 161, 87, 17, "#7652DE", glow)
	end
end

Shots.screen = {setup = media}
function Shots.screen.draw(pen, t, node)
	if t < T.followup then
		liveTracker(pen, t, node.images, node.data.renameAt)
		return
	end
	local key = t < T.edit and "followup" or t < T.updated and "stats" or "edited"
	local image = t >= T.tilt and clipFrame(node, "platformer", (t - T.tilt) * .29) or node.images[key]
	pen.canvas:image(image, 0, 0, SCREEN.w, SCREEN.h)
	local shine = 1 - C.progress(t, T.updated, T.updated + .22)
	if t >= T.updated and shine > 0 then pen:rect(0, 0, SCREEN.w, SCREEN.h, PAPER, .44 * shine ^ 2) end
end

Shots.chat = {setup = media}
function Shots.chat.draw(pen, t, node)
	local asset = node.images.followupCloseup
	local enter = C.spring(t - T.followup, .69, .69)
	local leave = ease(t, T.edit - .27, T.edit + .04, "inOutCubic")
	local width = mix(764, 916, enter) + 52 * leave
	local rawWidth, rawHeight = asset:size()
	card(pen, asset, 540 + 114 * (1 - enter),
		1090 + 168 * (1 - enter) - 130 * leave, width, width * rawHeight / rawWidth,
		.06 * (1 - enter), ease(t, T.followup, T.followup + .20, "outQuart") * (1 - leave), "#B5A4FF")
end

Shots.editor = {setup = media}
function Shots.editor.draw(pen, t, node)
	local arrive = C.spring(t - T.edit - .28, .66, .72)
	local depart = ease(t, T.tilt - .40, T.tilt - .04, "inOutCubic")
	local y = 1125 + 330 * (1 - arrive) + 455 * depart
	card(pen, node.images.code, 332 - depart * 245, y, 522, 516, -.14 + depart * .13,
		ease(t, T.edit + .28, T.edit + .52, "outQuart") * (1 - depart), "#DBB9FF")
	local chipIn = ease(t, T.updated, T.updated + .3, "outQuart") * (1 - depart)
	pen:place({x = 369, y = 1240 - 36 * chipIn, alpha = chipIn}, function()
		pen:fill(Shape.roundedRect(0, 0, 445, 104, 32), "#CEEFC8")
		pen:symbol("checkmark", 59, 52, 30, "#203928")
		pen:text("My Habits", Pen.style(45, "bold", "#203928"), 104, 67, "leading")
	end)
end

Shots.game = {setup = media}
function Shots.game.draw(pen, t, node)
	local racing = t >= T.racing
	local key = racing and (t < T.racingChange and "racing" or "racing-edited")
		or (t < T.gameChange and "platformer" or "platformer-edited")
	local start, finish = racing and T.racing or T.tilt, racing and T.close or T.racing
	local frame = clipFrame(node, key, (t - start) / (finish - start))
	local glide = ease(t, T.gameChat, T.gameChat + .42, "outQuart")
		* (1 - ease(t, T.gameDismiss, T.gameDismiss + .43, "inOutCubic"))
	local exit = ease(t, T.close - .30, T.close + .20, "inOutCubic")
	local scale = 1.13 - .13 * ease(t, T.dive, T.dive + .52, "outQuart") + .16 * exit
	pen:save()
	pen:clip(Shape.rect(0, 0, 1080, mix(1920, 1030, glide)))
	pen:place({x = 540, y = 960 - 240 * exit, anchor = {540, 960}, scale = scale,
		alpha = ease(t, T.dive - .07, T.dive + .09, "outQuart") * (1 - exit)}, function()
		local width, height = frame:size()
		local projectedHeight = height * 1080 / width
		pen.canvas:image(frame, 0, (1920 - projectedHeight) * .43 - 660 * glide, 1080, projectedHeight)
	end)
	pen:restore()
end

return Shots
