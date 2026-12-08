local Reel = require("Reel")
local T = require("Timeline")
local Shape, C = Reel.Shape, Reel.curves
local mix, ease = C.mix, C.ease
local shots = {}

local palette = { ink = "#080D1C", ice = "#9BEDFF", blue = "#55A9FF", paper = "#F5FCFF" }
local phone = { x = 186, y = 326, scale = 708 / 660 }
local picker = { x = 89, y = 568, scale = 902 / 660, top = 72 }
local openingCard = { width = 282, height = 512, radius = 34 }
local openingCardShadow = { dy = 16, blur = 25, color = { 0, 0, 0, 0.64 } }
local choices = {
	{ name = "waterfall", x = 550, y = 510, target = 328, width = 105 },
	{ name = "forest", x = 110, y = 731, target = 453, width = 130 },
	{ name = "mountains", x = 331, y = 510, target = 589, width = 136 },
}

local function sprite(image)
	local w, h = image:size()
	return { image = image, w = w, h = h }
end

local function cover(pen, asset, x, y, w, h, radius, rotation, alpha, border, shadow)
	pen:place({ x = x, y = y, rotation = rotation, alpha = alpha, anchor = {w / 2, h / 2} }, function()
		local frame = Shape.roundedRect(0, 0, w, h, radius)
		local zoom = math.max(w / asset.w, h / asset.h)
		if shadow then pen:shadow(shadow) end
		pen:fill(frame, palette.ink)
		if shadow then pen:shadow() end
		pen:save()
		pen:clip(frame)
		pen.canvas:image(asset.image, (w - asset.w * zoom) / 2, (h - asset.h * zoom) / 2,
			asset.w * zoom, asset.h * zoom)
		pen:restore()
		if border then pen:stroke(frame, border, 3) end
	end)
end

local function setup(node, context)
	local N = context.native
	local root = context.data.root
	node.assets = {}
	for _, entry in ipairs(choices) do
		node.assets[entry.name] = sprite(N.image("References/DemoMedia/" .. entry.name .. ".jpg"))
	end
	local function capture(name) return N.image(root .. "assets/" .. name .. ".jpg") end
	node.assets.picker = sprite(capture("picker"):crop(0, picker.top, 660, 822))
	local editor, filters, share = capture("editor"), capture("filters"), capture("share")
	node.assets.editor, node.assets.share = sprite(editor), sprite(share)
	node.assets.grade = sprite(filters:crop(0, 84, 660, 1127))
	node.assets.filterControls = sprite(filters:crop(0, 1211, 660, 223))
	node.assets.shareTop = sprite(share:crop(0, 0, 660, 842))
	node.assets.shareSheet = sprite(share:crop(0, 842, 660, 592))
end

shots.opener = { setup = setup }
function shots.opener.draw(pen, t, node)
	local marks = {
		{ 270, 1104, -0.15, "mountains" },
		{ 814, 1108, 0.13, "forest" },
		{ 540, 1024, -0.015, "waterfall", shadow = openingCardShadow },
	}
	local out = ease(t, T.picker - 0.38, T.picker + 0.16, "inOutCubic")
	for _, mark in ipairs(marks) do
		cover(pen, node.assets[mark[4]], mark[1] + (mark[1] - 540) * 0.31 * out,
			mark[2] + 240 * out, openingCard.width, openingCard.height,
			openingCard.radius, mark[3] + 0.12 * out, 1 - out, "#A9E9FF", mark.shadow)
	end
end

local function pickerPoint(x, y)
	return picker.x + x * picker.scale, picker.y + (y - picker.top) * picker.scale
end

local function tap(pen, t, at, x, y, radius)
	local age = C.progress(t, at, at + 0.43)
	if t < at or age >= 1 then return end
	local bounds = Shape.circle(x, y, radius + 31 * C.easing.outQuart(age))
	pen:stroke(bounds, palette.ice, 5 * (1 - age), (1 - age) ^ 1.1)
	pen:fill(Shape.circle(x, y, radius * (1 - age)), palette.paper, 0.48 * (1 - age))
end

shots.picker = { setup = setup }
function shots.picker.draw(pen, t, node)
	local arrival = ease(t, T.picker, T.picker + 0.55, "outQuart")
	local departure = ease(t, T.assembly, T.assembly + 0.43, "inOutCubic")
	pen:place({ x = picker.x, y = picker.y + 110 * (1 - arrival) - 48 * departure,
		scale = picker.scale, alpha = arrival * (1 - departure) }, function()
		pen:sprite(node.assets.picker, { radius = 27, shadow = 0.9 })
	end)
	for i, entry in ipairs(choices) do
		local x, y = pickerPoint(entry.x, entry.y)
		tap(pen, t, T.taps[i], x, y, 22)
		local selected = ease(t, T.taps[i], T.taps[i] + 0.25, "outQuart") * (1 - departure)
		if selected > 0 then
			pen:stroke(Shape.roundedRect(x - 137, y - 138, 274, 276, 11), palette.ice, 4, selected)
			pen:fill(Shape.circle(x + 102, y + 100, 25), palette.ice, selected)
			pen:symbol("checkmark", x + 102, y + 100, 23, palette.ink, selected)
		end
	end
end

shots.editor = { setup = setup }
function shots.editor.draw(pen, t, node)
	local arrival = ease(t, T.assembly, T.assembly + 0.44, "outQuart")
	local departure = ease(t, T.closing - 0.32, T.closing + 0.34, "inOutCubic")
	local offset = 230 * (1 - arrival) + 280 * departure
	local grade = ease(t, T.filter, T.filter + 0.64, "inOutCubic")
	local filterIn = ease(t, T.filterPanel, T.filterPanel + 0.4, "outQuart")
	local filterOut = ease(t, 12.62, 13.04, "inOutCubic")
	local controls = filterIn * (1 - filterOut)
	local shareIn = ease(t, T.share, T.share + 0.67, "outQuart")
	pen:place({ x = phone.x, y = phone.y + offset, scale = phone.scale,
		alpha = arrival * (1 - departure) }, function()
		local mask = Shape.roundedRect(0, 0, 660, 1434, 45)
		pen:save()
		pen:clip(mask)
		pen:sprite(node.assets.editor)
		if grade > 0 then
			pen:place({ y = 84 }, function()
				pen:sprite(node.assets.grade, {clip = Shape.rect(0, 0, 660 * grade, 1127)})
			end)
			local beam = 4 * grade * (1 - grade)
			pen:rect(660 * grade - 2, 84, 4, 1127, palette.ice, beam * 0.8)
		end
		local assembling = 1 - ease(t, T.assembly + 0.84, T.assembly + 1.23, "outQuart")
		if assembling > 0 then pen:rect(0, 1211, 660, 97, palette.ink, assembling) end
		if controls > 0 then
			pen:save()
			pen:clip(Shape.rect(0, 1211, 660, 223))
			pen:place({ y = 1211 + (1 - controls) * 116, alpha = controls }, function()
				pen:sprite(node.assets.filterControls)
			end)
			pen:restore()
		end
		tap(pen, t, T.filter, 310, 1260, 18)
		tap(pen, t, T.export, 614, 1351, 21)
		if shareIn > 0 then
			local blend = ease(t, T.share, T.share + 0.34, "outQuart")
			pen:place({ alpha = blend }, function()
				if shareIn >= 1 then
					pen:sprite(node.assets.share)
				else
					cover(pen, node.assets.forest, 330, 717, 660, 1434, 0, 0, 1)
					pen:sprite(node.assets.shareTop)
					pen:place({ y = 842 + (1 - shareIn) * 620 }, function()
						pen:sprite(node.assets.shareSheet, { clip = Shape.roundedRect(14, 8, 632, 583, 52) })
					end)
				end
			end)
		end
		pen:restore()
		pen:stroke(mask, "#6A84A5", 2)
	end)
end

shots.assembly = { setup = setup }
function shots.assembly.draw(pen, t, node)
	for i, entry in ipairs(choices) do
		local at = T.assembly + (i - 1) * 0.105
		local p = ease(t, at, at + 0.75, "inOutCubic")
		local x, y = pickerPoint(entry.x, entry.y)
		local arc = 4 * p * (1 - p)
		local xEnd = phone.x + entry.target * phone.scale
		local yEnd = phone.y + 1262 * phone.scale
		cover(pen, node.assets[entry.name], mix(x, xEnd, p), mix(y, yEnd, p) - 155 * arc,
			mix(285, entry.width * phone.scale, p), mix(285, 78 * phone.scale, p),
			mix(22, 9, p), (i - 2) * 0.16 * arc,
			ease(t, T.assembly, T.assembly + 0.21, "outQuart") *
			(1 - ease(t, at + 0.70, at + 0.94, "outQuart")), palette.ice)
	end
end

return shots
