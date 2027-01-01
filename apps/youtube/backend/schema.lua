-- Generate a project-specific Appwrite CLI configuration from the models.
-- Project ID and endpoint are public; the deployer's API key is never written.
_G.__headless = true
local Json = require("data.appwrite.json")
local Schema = require("data.appwrite.schema")
local Subscriptions = require("apps.youtube.models.Subscriptions")
local Ratings = require("apps.youtube.models.VideoRatings")

local args = {...}
if #args == 0 and arg then args = {table.unpack(arg)} end
local project, endpoint, output = args[1], args[2], args[3]
assert(project and endpoint and output, "usage: schema.lua <project ID> <endpoint> <output>")
local config = Schema.config({project = project, endpoint = endpoint,
	database = "video-browser", models = {Subscriptions, Ratings,
		require("apps.youtube.models.Playlists"), require("apps.youtube.models.PlaylistItems"),
		require("apps.youtube.models.SubscriptionGroups"), require("apps.youtube.models.Preferences"),
		require("apps.youtube.models.Dismissals"), require("apps.youtube.models.RemoteHistory"),
		require("apps.youtube.models.CatalogChannels"), (require("apps.youtube.models.CatalogVideos"))}})
config.tablesDB[1].name = "Video Browser"
table.insert(config.tables, Json.object({
	["$id"] = "apple-sign-in-challenges", name = "Apple sign-in challenges", databaseId = "video-browser",
	["$permissions"] = {}, enabled = true, rowSecurity = true,
	columns = {Json.object({key = "sessionId", type = "varchar", size = 36, required = true})},
	indexes = {},
}))
table.insert(config.tables, Json.object({
	["$id"] = "apple-links", name = "Apple account links", databaseId = "video-browser",
	["$permissions"] = {}, enabled = true, rowSecurity = true,
	columns = {
		Json.object({key = "userId", type = "varchar", size = 36, required = true}),
		Json.object({key = "userCreatedAt", type = "varchar", size = 36, required = true}),
	},
	indexes = {Json.object({key = "linked_user", type = "unique", columns = {"userId"}})},
}))
config.functions = {Json.object({
	["$id"] = "video-browser-data", name = "Video Browser data", runtime = "node-22",
	enabled = true, execute = {"users"}, scopes = {"rows.read", "rows.write", "users.read", "users.write"},
	timeout = 180, logging = false,
	entrypoint = "main.js", commands = "", path = "../apps/youtube/backend",
	ignore = "test.mjs\ncatalog.test.mjs\napple-sign-in.test.mjs\nschema.lua",
}), Json.object({
	["$id"] = "video-browser-catalog", name = "Video Browser catalog", runtime = "node-22",
	enabled = true, execute = {}, scopes = {"rows.read", "rows.write"},
	interval = 86400,
	timeout = 180, logging = false,
	entrypoint = "refresh.js", commands = "", path = "../apps/youtube/backend",
	ignore = "test.mjs\ncatalog.test.mjs\napple-sign-in.test.mjs\nschema.lua",
})}
local file <close> = assert(io.open(output, "w"))
file:write(Schema.encode(config), "\n")
