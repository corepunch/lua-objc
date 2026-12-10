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
	database = "video-browser", models = {Subscriptions, Ratings}})
config.functions = {Json.object({
	["$id"] = "video-browser-data", name = "Video Browser data", runtime = "node-22",
	enabled = true, execute = {"users"}, scopes = {"rows.read", "rows.write"},
	entrypoint = "main.js", commands = "", path = "../apps/youtube/backend",
	ignore = "test.mjs\nschema.lua",
})}
local file <close> = assert(io.open(output, "w"))
file:write(Schema.encode(config), "\n")
