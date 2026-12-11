-- Every page of Video Browser by route name (lua/data/routes.lua). app.xml
-- names the pages; each window's controllers/Tab draws the one it shows.
local Routes = require("data.routes")

return Routes.include(
	"apps.youtube.pages.Browse",
	"apps.youtube.pages.Library",
	"apps.youtube.pages.Collections",
	"apps.youtube.pages.Account"
)
