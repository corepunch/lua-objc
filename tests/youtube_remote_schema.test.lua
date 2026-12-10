local t = require("TestKit")
local Schema = require("data.appwrite.schema")
local subscriptions = require("apps.youtube.models.Subscriptions")
local ratings = require("apps.youtube.models.VideoRatings")

local function column(table, key)
	for _, value in ipairs(table.columns) do if value.key == key then return value end end
end

local subscribed = Schema.table(subscriptions, "octopus-db")
local rated = Schema.table(ratings, "octopus-db")
t.assertEqual(#subscribed["$permissions"], 0, "only the server function writes subscriptions")
t.assertEqual(#rated["$permissions"], 0, "only the server function writes ratings")
t.expect(subscribed.rowSecurity and rated.rowSecurity, "each person's rows are permission controlled")
t.assertEqual(column(subscribed, "channelId").size, 128)
t.assertEqual(column(rated, "videoId").size, 11)
local rating = column(rated, "rating")
t.assertEqual(rating.elements[1], "like")
t.assertEqual(rating.elements[2], "dislike")
