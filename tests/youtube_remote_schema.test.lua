local t = require("TestKit")
local Schema = require("data.appwrite.schema")
local subscriptions = require("apps.youtube.models.Subscriptions")
local ratings = require("apps.youtube.models.VideoRatings")
local catalog = require("apps.youtube.models.CatalogVideos")
local channels = require("apps.youtube.models.CatalogChannels")

local function column(table, key)
	for _, value in ipairs(table.columns) do if value.key == key then return value end end
end

local subscribed = Schema.table(subscriptions, "octopus-db")
local rated = Schema.table(ratings, "octopus-db")
t.assertEqual(subscribed["$permissions"][1], 'create("users")', "a signed-in person creates their own subscriptions")
t.assertEqual(rated["$permissions"][1], 'create("users")', "and their own ratings")
t.expect(subscribed.rowSecurity and rated.rowSecurity, "each person's rows are permission controlled")
t.expect(not column(subscribed, "userId") and not column(rated, "userId"),
	"row permissions say whose a row is; no column repeats it")
t.assertEqual(column(subscribed, "channelId").size, 128)
t.assertEqual(column(rated, "videoId").size, 11)
local rating = column(rated, "rating")
t.assertEqual(rating.elements[1], "like")
t.assertEqual(rating.elements[2], "dislike")
t.assertEqual(Schema.table(catalog, "octopus-db")["$permissions"][1], 'read("any")',
	"the shared catalog is public to read and written only by the server")
local videoTable, channelTable = Schema.table(catalog, "octopus-db"), Schema.table(channels, "octopus-db")
for _, key in ipairs({"videoId", "thumbnail", "channel", "refreshedAt"}) do
	t.expect(not column(videoTable, key), "video rows do not store derivable " .. key)
end
t.assertEqual(column(videoTable, "channelId").size, 24, "a channel ID is UC plus 22 characters")
t.expect(not column(channelTable, "uploads"), "the uploads playlist is derived from the channel ID")
t.expect(column(channelTable, "thumbnail"), "channel avatar URLs remain stored")
os.exit(t.summary() and 0 or 1)
