_G.__headless = true

local t = require("TestKit")
local BookScores = require("apps.adventure-arena.models.BookScores")
local Controller = require("apps.adventure-arena.Controller")
local GameCenter = require("apps.adventure-arena.services.GameCenter")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local Store = require("apps.adventure-arena.Store")
local AppKit = require("AppKit")

local function save(id, score, commands)
	return {gameId = id, score = score, maxScore = 100, commands = commands or {"look"}}
end

local data = {games = {save("books.silent-vector", 4), save("books-de.silent-vector", 7)}}
local document = {
	load = function() return data end,
	save = function(value) data = value end,
}
local function loadLibrary()
	Store.new {games = {}, documents = {saves = document}}
end

loadLibrary()
t.assertEqual(BookScores:total(), 7, "the best existing score counts once across editions")
SavedGames:record(save("books.silent-vector", 10))
SavedGames:record(save("books.silent-vector", 2))
SavedGames:record(save("books.pocket-weather", 5))
SavedGames:record(save("books.other", -1))
SavedGames:record(save("books.invalid", 1.5))
SavedGames:record(save("books.unstarted", 99, {}))
t.assertEqual(BookScores:total(), 15, "the total adds each book's best earned score")
SavedGames:remove("books.silent-vector")
SavedGames:remove("books-de.silent-vector")
loadLibrary()
t.assertEqual(BookScores:total(), 15, "removing autosaves preserves the all-time score")
t.assertEqual(SavedGames:find("books.pocket-weather").score, 5, "an unrelated save survives")

local auth, opened, signIns, failed
local submissions = {}
local native = {
	authenticate = function(callback) auth = callback end,
	signIn = function() signIns = (signIns or 0) + 1; return true end,
	show = function(id) opened = id; return true end,
	submit = function(id, total, completed)
		table.insert(submissions, {id = id, total = total, complete = completed})
	end,
}
local service = GameCenter.new(native, "all-books")
service:start()
service:open(15, function() failed = true end)
t.assertEqual(#submissions, 0, "offline progress waits for authentication")
auth("signIn")
t.assertEqual(signIns, 1, "the toolbar request opens system sign-in")
auth("authenticated", "player-a")
t.assertEqual(opened, "all-books", "the request continues to the global board after sign-in")
t.expect(not failed, "successful sign-in keeps the native flow")
t.assertEqual(submissions[1].id, "all-books", "updates target the same global leaderboard")
t.assertEqual(submissions[1].total, 15, "initial authentication submits saved progress")
service:update(18)
service:update(21)
t.assertEqual(#submissions, 1, "only one score per player is in flight")
submissions[1].complete(true)
t.assertEqual(submissions[2].total, 21, "the highest pending total is submitted next")
submissions[2].complete(false)
t.assertEqual(#submissions, 2, "a failed request does not retry in a loop")
service:open(21, function() failed = true end)
t.assertEqual(submissions[3].total, 21, "reopening the board retries a failed upload")
submissions[3].complete(true)
service:update(21)
t.assertEqual(#submissions, 3, "an acknowledged score is not resubmitted")
auth("authenticated", "player-b")
t.assertEqual(submissions[4].total, 21, "a new account can claim its local library total")

local toolbar
local ns = setmetatable({
	Window = function(config) return config end,
	NavigationStack = function(props)
		toolbar = props.toolbar
		return AppKit.NavigationStack(props)
	end,
}, {__index = AppKit})
local controller = Controller.new {
	ns = ns, documents = {saves = document}, gameCenter = native,
	engineFactory = function()
		local score = 0
		return {start = function()
			return {
				resume = function(_, command)
					if command == "take coin" then score = 8 end
					return "A coin."
				end,
				progress = function() return {score = score, maxScore = 100, moves = 1} end,
			}, "An empty room."
		end}
	end,
}
controller:createWindow()
local trophy
for _, item in ipairs(toolbar) do
	if item.id == "globalLeaderboard" then trophy = item end
end
t.expect(trophy ~= nil, "the Discover toolbar includes the global leaderboard")
t.assertEqual(trophy.label, "Leaderboard", "the icon has a screen-reader label")
t.assertEqual(trophy.icon, "trophy", "the toolbar uses a system trophy")
auth("authenticated", "player-a")
t.assertEqual(submissions[5].total, 15, "the app submits the total at startup")
submissions[5].complete(true)
trophy.action()
t.assertEqual(opened, "org.luaobjc.elsewhere.total_score", "the toolbar opens the configured board")
controller.sessionController:show("books.pocket-weather", true)
controller.sessionController:submitCommand("take coin")
t.assertEqual(submissions[6].total, 18, "playing a book submits the aggregate through the normal reader flow")
controller.sessionController:close()
auth("unavailable")
trophy.action()
t.assertEqual(controller.navigation.depth, 2, "the unavailable state remains accessible from Discover")
local _, refs = controller:render("pages/LeaderboardUnavailable", {score = "Your score across all books: 18"})
t.assertEqual(refs.localTotal.text, "Your score across all books: 18", "the fallback can show local progress")

os.exit(t.summary() and 0 or 1)
