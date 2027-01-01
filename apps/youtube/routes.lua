-- Every page of Video Browser by route name (lua/data/routes.lua). app.xml
-- names the pages; each window's controllers/Tab draws the one it shows.
local Routes = require("data.routes")

return Routes.include(
	"apps.youtube.pages.home.Home",
	"apps.youtube.pages.categories.Categories",
	"apps.youtube.pages.shorts.Shorts",
	"apps.youtube.pages.search.Search",
	"apps.youtube.pages.subscriptions.Subscriptions",
	"apps.youtube.pages.channels.Channels",
	"apps.youtube.pages.playlists.Playlists",
	"apps.youtube.pages.history.History",
	"apps.youtube.pages.watch.Suggested",
	"apps.youtube.pages.interests.Interests",
	"apps.youtube.pages.account.Account"
)
