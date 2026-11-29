local t = require("TestKit")
local xml = require("ui.xml")
local catalog = require("apps.adventure-arena.Catalog")
local words = require("apps.adventure-arena.services.Words").load()
local views = "apps/adventure-arena/views/"

local games = {}
for _, game in ipairs(catalog) do
	games[game.id] = game
	t.expect(not game.developmentStage or game.developmentStage == "alpha" or game.developmentStage == "beta",
		"catalog development stage is valid for " .. game.id)
end
local stable = assert(games["infocom.zork1"])
local alpha = assert(games["books.last-door-of-battleworld"])
local beta = assert(games["books.blackout-at-meridian"])
t.assertEqual(stable.developmentStage, nil, "a published classic has no badge")
t.assertEqual(alpha.developmentStage, "alpha")
for _, id in ipairs({ "blackout-at-meridian", "pocket-weather", "station-minus-one", "last-broadcast" }) do
	t.assertEqual(games["books." .. id].developmentStage, "beta", id .. " is an active preview")
end

local function noop() end
local function render(name, data)
	data.resources = words
	local view = xml.describeFile(views .. name .. ".etlua", data)
	xml.validateActions(view)
	return view.source
end
local function has(source, value)
	return source:find(value, 1, true) ~= nil
end
for _, case in ipairs({ { alpha, "Alpha" }, { beta, "Beta" }, { stable } }) do
	local game, stage = table.unpack(case)
	local expected = stage and ('text="' .. stage .. '"')
	for _, view in ipairs({
		render("pages/Collection", { title = "Collection", games = { game }, actions = { [game.id] = noop } }),
		render("sections/SearchResults", { query = game.title, results = { game }, actions = { result_1 = noop } }),
		render("sections/ContinueReading", { sideInset = 16, entries = { { game = game, place = "Beginning", status = "Reading" } },
			actions = { ["continueStory_" .. game.id] = noop } }),
	}) do
		if expected then
			t.expect(has(view, expected), stage .. " is shown for " .. game.id)
			t.expect(view:match('accessibilityLabel="[^"]-' .. stage .. '"') ~= nil, stage .. " is announced for " .. game.id)
		else
			t.expect(not has(view, 'text="Alpha"') and not has(view, 'text="Beta"'), "released title has no pre-release badge")
		end
	end

	local discover = render("pages/Adventures", {
		games = { game }, inProgress = {}, shelves = { { games = { game }, title = "Shelf" } },
		topRated = { { game = game, rank = 1 } }, actions = { [game.id] = noop, shelf_1 = noop, chart_1 = noop },
	})
	if expected then
		local _, occurrences = discover:gsub(expected, "")
		t.assertEqual(occurrences, 2, "Discover shows the badge on both the shelf and chart")
	else
		t.expect(not has(discover, 'text="Alpha"') and not has(discover, 'text="Beta"'), "Discover does not mark a released title")
	end

	local detail = render("pages/Detail", { game = game, related = {}, actions = { play = noop } })
	if expected then
		t.expect(has(detail, expected), "detail shows " .. stage)
		t.expect(has(detail, words["developmentNote_" .. game.developmentStage]), "detail explains the preview")
		t.expect(not has(detail, 'text="Released"'), "an in-development title does not claim a release year")
	else
		t.expect(has(detail, 'text="Released"'), "released title keeps the release fact")
		t.expect(not has(detail, 'text="Alpha"') and not has(detail, 'text="Beta"'), "released detail has no badge")
	end
end

os.exit(t.summary() and 0 or 1)
