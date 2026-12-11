-- What a Video Browser account keeps online is written by its remote models
-- through the framework's backend (lua/data/backend.lua), not by a server
-- function: the models own the rules the function used to enforce.
_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local Model = require("data.model")
local Fake = require("tests.support.youtube")
local AccountRows = require("apps.youtube.services.AccountRows")
local Recommendations = require("apps.youtube.services.Recommendations")
local Channels = require("apps.youtube.models.Subscriptions")
local Ratings = require("apps.youtube.models.VideoRatings")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")
local Groups = require("apps.youtube.models.SubscriptionGroups")
local Preferences = require("apps.youtube.models.Preferences")
local Dismissals = require("apps.youtube.models.Dismissals")
local History = require("apps.youtube.models.RemoteHistory")

local video = "M7lc1UVf-VE"
local subscribed = {}
for index = 1, 101 do table.insert(subscribed, {id = "row" .. index, channelId = "UC-" .. index}) end
local fake = Fake.new({tables = {subscriptions = subscribed}})
local backend = Model.connect(fake.backend)
local store = Model.bind({})
local refusals = {}
backend.changed = function(message) table.insert(refusals, message) end
backend:start()

-- Every table is loaded whole, a window at a time.
local loaded
AccountRows.load(backend, store, {Channels, Ratings}, function(message) loaded = message or true end)
t.assertEqual(loaded, true)
t.assertEqual(#Channels:all(), 101, "a table larger than one window is loaded whole")
t.expect(fake.sent[2].url:find("cursorAfter", 1, true) and fake.sent[2].url:find("row100", 1, true),
	"the next window starts after the last row of a full one")
fake.refuse = function() return "Offline" end
AccountRows.load(backend, store, {Channels, Ratings}, function(message) loaded = message end)
fake.refuse = nil
t.expect(loaded == "Offline" and #Channels:all() == 101, "a failed load says why and leaves the rows as they were")

-- Subscriptions and their groups.
t.expect(Channels:has("UC-7") and not Channels:has("UC-new"))
t.assertEqual(#Channels:channelIds(), 101)
t.expect(Channels:set("UC-new", true) and Channels:set("UC-new", true))
t.assertEqual(#Fake.rows(fake, "subscriptions", {channelId = "UC-new"}), 1, "subscribing twice keeps one row")
local row = Fake.rows(fake, "subscriptions", {channelId = "UC-new"})[1]
t.assertEqual(table.concat(fake.permissions[row.id], " "),
	'read("user:fixture-user") update("user:fixture-user") delete("user:fixture-user")',
	"a row is readable and writable by its owner alone")
t.expect(row.userId == nil, "no column repeats whose the row is")
local none, refusal = Channels:set("bad/channel", true)
t.expect(none == nil and refusal == "A valid channel ID is required.", "an invalid channel is refused before it is sent")
local group = assert(Groups:create({name = "Learning", channelIds = {"UC-new", "UC-7"}}))
Channels:set("UC-new", false)
t.expect(not Channels:has("UC-new") and #Fake.rows(fake, "subscriptions", {channelId = "UC-new"}) == 0)
t.assertEqual(table.concat(Fake.rows(fake, "subscription-groups")[1].channelIds, ","), "UC-7",
	"an unsubscribed channel leaves its groups")
t.expect(select(2, group:update({name = ""})) ~= nil and group.name == "Learning", "a group keeps a name")

-- Ratings: one per video.
t.assertEqual(Ratings:of(video), nil)
Ratings:rate(video, "like")
Ratings:rate(video, "dislike")
t.expect(Ratings:of(video) == "dislike" and #Fake.rows(fake, "video-ratings") == 1 and Fake.rows(fake, "video-ratings")[1].rating == "dislike",
	"a new rating replaces the old one in the same row")
Ratings:rate(video, nil)
t.expect(Ratings:of(video) == nil and #Fake.rows(fake, "video-ratings") == 0, "clearing a rating deletes its row")
t.expect(not Ratings:rate("bad", "like") and not Ratings:rate(video, "love"), "invalid ratings are refused")

-- Playlists and Watch Later.
t.expect(select(2, Playlists:create({name = ""})) ~= nil and #Fake.rows(fake, "playlists") == 0, "a playlist needs a name")
local lessons, other = assert(Playlists:create({name = "Lessons"})), assert(Playlists:create({name = "Another"}))
t.assertEqual(Playlists:named()[1].name, "Another", "playlists are listed by name")
Items:set(lessons.id, video, true)
Items:set(lessons.id, video, true)
Items:set(lessons.id, "jNQXAC9IVRw", true)
Items:set(other.id, video, true)
Items:set(Items.watchLater, video, true)
t.assertEqual(#Fake.rows(fake, "playlist-items", {playlistId = lessons.id}), 2, "saving twice keeps one item")
t.assertEqual(table.concat(Items:videoIds(lessons.id), ","), video .. ",jNQXAC9IVRw", "saved videos are listed oldest first")
t.expect(Items:has(Items.watchLater, video) and #Fake.rows(fake, "playlists") == 2,
	"Watch Later is a list of items; no playlists row stands for it")
lessons:remove()
t.expect(Playlists:find(lessons.id) == nil and #Fake.rows(fake, "playlist-items", {playlistId = lessons.id}) == 0,
	"a deleted playlist takes its items with it")
t.expect(Items:has(other.id, video) and Items:has(Items.watchLater, video), "and leaves the other lists alone")
Items:set(Items.watchLater, video, false)
t.expect(not Items:has(Items.watchLater, video))

-- Discovery preferences, dismissals and the synced history.
t.expect(Preferences:current().historyEnabled == false and #Preferences:current().interests == 0, "defaults stand for an unsaved row")
Preferences:save({historyEnabled = true, interests = {"Education"}})
Preferences:save({historyEnabled = true, interests = {"Education", "Music"}})
t.expect(#Fake.rows(fake, "preferences") == 1 and #Preferences:current().interests == 2, "an account has one preferences row")
local now = os.time()
History:remember({id = "oldwatch001", channelId = "UC-7"}, now - 31 * 24 * 60 * 60)
History:remember({id = video, channelId = "UC-7"}, now)
History:remember({id = video, channelId = "UC-8"}, now)
local events = Fake.rows(fake, "watch-events")
t.expect(#events == 1 and events[1].videoId == video and events[1].channelId == "UC-8",
	"a video is remembered once, and events older than 30 days leave")
Dismissals:dismiss(video)
Dismissals:dismiss(video)
t.assertEqual(#Fake.rows(fake, "video-dismissals"), 1, "dismissing twice keeps one row")
Preferences:reset()
t.expect(#Fake.rows(fake, "video-dismissals") == 0 and #Fake.rows(fake, "watch-events") == 0
	and Preferences:current().historyEnabled == false and #Preferences:current().interests == 0,
	"Reset Discovery clears interests, dismissals and synced history")
t.expect(Channels:has("UC-7") and Items:has(other.id, video), "and keeps subscriptions and playlists")

-- A write the server refuses is undone in the store and reported.
refusals = {}
fake.refuse = function(request) if request.method ~= "GET" then return "Offline" end end
Dismissals:dismiss(video)
Channels:set("UC-7", false)
fake.refuse = nil
t.expect(Dismissals:find({videoId = video}) == nil and Channels:has("UC-7"), "refused changes are undone")
t.expect(refusals[1] == "Offline" and refusals[2] == "Offline", "and each is reported")

-- For You is the one request to the app's own function.
local recommendations = Recommendations.new(backend, ns.json_parse)
fake.recommend = function() return {{id = video, channelId = "UC-7", title = "A lesson"}} end
local videos, message
recommendations:load(function(rows, failure) videos, message = rows, failure end)
t.expect(videos[1].id == video and message == nil and fake.executions == 1)
t.expect(fake.sent[#fake.sent].url:find("/functions/video-browser-data/executions", 1, true))
fake.recommend = function() return {{id = video}} end
recommendations:load(function(rows, failure) videos, message = rows, failure end)
t.expect(videos == nil and message ~= nil, "an answer without the fields the pages read is refused")
fake.account.user = nil
local asked = fake.executions
recommendations:load(function(rows, failure) videos, message = rows, failure end)
t.expect(videos == nil and message ~= nil and fake.executions == asked, "nothing is asked without an account")
os.exit(t.summary() and 0 or 1)
