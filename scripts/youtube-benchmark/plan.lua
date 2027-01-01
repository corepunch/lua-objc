local native = require("AppKitNative")
local ns = require("AppKit")
local Fixture = require("scripts.youtube-benchmark.fixture")
local YouTube = require("apps.youtube.services.YouTube")

local queries = {
	"YouTube Classics", "Film and animation", "Music videos", "Early YouTube",
	"Popular channels", "From the archives", "Music and culture", "Behind the scenes",
	"Video production", "A longer search query to check text layout at narrow window widths",
}

local function submit(tab, query)
	tab.actions.searchPage()
	local field = tab.toolbarRefs.query
	native._textFieldTestInput(field, query)
	assert(native._textFieldTestCommand(field, "submit"))
end

local function stage(capture, name)
	print("YOUTUBE_MEMORY " .. name)
	io.stdout:flush()
	capture.wait(5)
end

local function playbackTime(capture, page)
	local ready, result
	-- A function, so that asking again does not declare `video` twice.
	page:evaluateJavaScript([[
		(() => {
			const video = document.querySelector("video");
			return video && !video.paused && !video.ended ? video.currentTime : -1;
		})()
	]], function(value)
		result, ready = tonumber(value), true
	end)
	for _ = 1, 10 do
		if ready then break end
		capture.wait(0.1)
	end
	return result or -1
end

local function countThumbnails(view)
	local count = view.className == "LuaAsyncImageView" and view.image and 1 or 0
	for _, child in ipairs(view.subviews) do
		count = count + countThumbnails(child)
	end
	return count
end

local function findCard(view, name)
	if view.className == "LuaContentButton" and view.accessibilityLabel == name then return view end
	for _, child in ipairs(view.subviews) do
		local button = findCard(child, name)
		if button then return button end
	end
end

local function waitForThumbnails(capture, tab)
	-- Search results are a grid; Home is its first shelf.
	local refs = tab.page.refs
	if refs.videos then assert(native._lazyCollectionStats(refs.videos) == 25) end
	local grid = assert(refs.videos or refs.shelf1)
	for _ = 1, 40 do
		if countThumbnails(grid) >= 4 then return end
		capture.wait(0.25)
	end
	error("Fewer than four YouTube thumbnails loaded")
end

return function(capture, app)
	local output = os.getenv("YOUTUBE_BENCHMARK_CAPTURES")
	local function shot(name, window, chrome)
		if not output then return end
		local target = window or capture.window
		capture.wait(0.6)
		target:capture(output .. "/" .. name)
		if chrome then
			assert(os.execute(string.format("/usr/sbin/screencapture -x -o -l %d %q",
				target.windowNumber, output .. "/" .. name .. "-window.png")))
		end
	end

	local tab = app.tabs[1]
	if output then
		capture.appearance("light")
		waitForThumbnails(capture, tab)
		shot("browse-light", nil, true)
		app.api = {search = function() end}
		submit(tab, "Loading")
		shot("loading-light")
		app.api = {search = function(_, _, done) done({}) end}
		submit(tab, "Empty")
		shot("empty-light")
		app.api = YouTube.new(ns.http, ns.json_parse)
		submit(tab, "Missing key")
		shot("error-light")
	end
	app.api = {videoDetails = function(_, _, done) done({description = ""}) end,
		comments = function(_, _, _, _, done) done({}) end,
		search = function(_, query, done)
		local videos = Fixture.videos()
		-- Exercise duration overlays with fixture data while using a real embed.
		for index, video in ipairs(videos) do
			video.duration = string.format("%d:%02d", index % 8 + 1, index * 7 % 60)
		end
		-- Change the visible rows across tabs while using actual thumbnails.
		for index, name in ipairs(queries) do
			if name == query then
				for _ = 1, index - 1 do table.insert(videos, (table.remove(videos, 1))) end
				break
			end
		end
		if query == queries[#queries] then
			for index, video in ipairs(videos) do
				if video.id == "M7lc1UVf-VE" then
					table.insert(videos, 5, (table.remove(videos, index)))
					break
				end
			end
		end
		done(videos)
	end}
	submit(tab, queries[1])
	waitForThumbnails(capture, tab)
	assert(not tab.player)
	stage(capture, "one-tab")

	for index = 2, #queries do
		tab = app:newTab(tab, queries[index])
	end
	assert(#app.tabs == 10 and not tab.player)
	assert(#tab.window.tabbedWindows == 10, "AppKit has ten document tabs")
	waitForThumbnails(capture, tab)
	stage(capture, "ten-tabs")
	shot("ten-tabs", tab.window, true)

	local demo = tab.page.request:data({}).rows[5]
	assert(demo.id == "M7lc1UVf-VE")
	local card = assert(findCard(tab.page.refs.videos, "Play " .. demo.title .. ", " .. demo.channel))
	native._invokeAction(card)
	local player = assert(tab.player)
	assert(#player.window.tabbedWindows == 10 and player.window == tab.window, "video opens in the current tab")
	local previous = -1
	local verified = false
	for _ = 1, 48 do
		capture.wait(0.5)
		local current = playbackTime(capture, player.page)
		if previous >= 0 and current > previous + 0.1 then
			verified = true
			break
		end
		previous = current
	end
	stage(capture, verified and "playing" or "player-loaded-unverified")
	shot("player", player.window, true)
	if verified then
		assert(not player.content.refs.web.mediaSuspended)
		tab:back()
		capture.wait(1)
		assert(player.content.refs.web.mediaSuspended, "WebKit has not suspended the background tab")
		assert(playbackTime(capture, player.page) < 0, "hidden video tab is still playing")
	end
	if output then
		tab:forward()
		player.window.appearanceStyle = "dark"
		player.window.size = ns.Size(440, 320)
		shot("player-dark-small", player.window, true)
	end
	player.window:close()
	assert(tab.player == nil and player.content:isDisposed())
	if output then
		tab = app.tabs[#app.tabs]
		tab.window.tabGroup.selectedWindow = tab.window
		tab.window.appearanceStyle = "dark"
		local size = tab.window.size
		tab.window.size = ns.Size(440, 320)
		shot("results-dark-small", tab.window, true)
		tab.window.size = ns.Size(math.max(size.width, 1100), math.max(size.height, 720))
		shot("results-dark-large", tab.window, true)
	end
	if not verified then
		io.stderr:write("Playback was not verified. Player title: " .. player.page.title .. "\n")
	end
end
