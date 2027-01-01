-- The topics of the Categories page, in its order: the slug of the topic's
-- location, its name, and the YouTube channels whose newest
-- uploads are its videos (services/ChannelFeeds). YouTube's API has no
-- feed for most topics, and a search spends a hundred times the quota.
-- `chart` is the YouTube category whose popular videos are also a shelf on
-- the Home page of someone who is not signed in.
local Categories = {
	{slug = "news", title = "News", chart = "25", channels = {
		"UC16niRr50-MSBwiO3YDb3RA", -- BBC News
		"UC52X5wxOL_s5yw0dQk7NtgA", -- Associated Press
		"UCknLrEdhRCp1aegoMqRaCZg", -- DW News
		"UChqUTb7kYRX8-EiaN3XFrSQ", -- Reuters
	}},
	{slug = "music", title = "Music", chart = "10", channels = {
		"UC4eYXhJI4-7wSWc8UNRwD4A", -- NPR Music
		"UC2Qw1dzXDBAZPwS7zm37g8g", -- COLORS
		"UC3I2GFN_F8WudD_2jUZbojA", -- KEXP
		"UC-FQUIVQ-bZiefzBiQAa8Fw", -- BBC Radio 1
	}},
	{slug = "gaming", title = "Gaming", chart = "20", channels = {
		"UCKy1dAqELo0zrOtPkf0eTMw", -- IGN
		"UCNvzD7Z-g64bPXxGzaQaa4g", -- gameranx
		"UC9PBzalIcEQCsiIkq36PyUA", -- Digital Foundry
		"UC-2Y8dQb0S6DtpxNgAKoJKA", -- PlayStation
	}},
	{slug = "film", title = "Film", channels = {
		"UCWOA1ZGywLbqmigxE4Qlvuw", -- Netflix
		"UCuPivVjnfNo4mb3Oog_frZg", -- A24
		"UCSpFnDQr88xCZ80N-X7t0nQ", -- Corridor Crew
		"UCjFqcJQXGZ6T6sxyFB-5i6A", -- Every Frame a Painting
	}},
	{slug = "animation", title = "Animation", channels = {
		"UC_IRYSp4auq7hKLvziWVH6w", -- Pixar
		"UC_976xMxPgzIa290Hqtk-9g", -- Walt Disney Animation Studios
		"UCMsgXPD3wzzt8RxHJmXH7hQ", -- Cartoon Network
	}},
	{slug = "comedy", title = "Comedy", channels = {
		"UCwWhs_6x42TyRM4Wstoq8HA", -- The Daily Show
		"UCo3nWXH_6vVJ5-xbF3bKb3Q", -- Conan O'Brien
		"UCi7GJNg51C3jgmYTUwqoUXA", -- Team Coco
	}},
	{slug = "sports", title = "Sports", channels = {
		"UCiWLfSweyRNmLpgEHekhoAg", -- ESPN
		"UCTl3QQTvqHFjurroKxexy2Q", -- Olympic Games
		"UCblfuW_4rakIf2h6aqANefA", -- Red Bull
		"UCTU_wC79Dgi9rh4e9-baTqA", -- Sky Sports
	}},
	{slug = "science", title = "Science", channels = {
		"UCHnyfMqiRRG1u-2MsSQLbXA", -- Veritasium
		"UCsXVk37bltHxD1rDPwtNM8Q", -- Kurzgesagt – In a Nutshell
		"UC6107grRI4m0o2-emgoDnAA", -- SmarterEveryDay
		"UCZYTClx2T1of7BRZ86-8fow", -- SciShow
	}},
	{slug = "space", title = "Space", channels = {
		"UCLA_DiR1FfKNvjuUpBHmylQ", -- NASA
		"UCtI0Hodo5o5dUb67FeUjDeA", -- SpaceX
		"UC6uKrU_WqJ1R2HMTY3LIx5Q", -- Everyday Astronaut
		"UC7_gcs09iThXybpVgjHZ_7g", -- PBS Space Time
	}},
	{slug = "technology", title = "Technology", channels = {
		"UCBJycsmduvYEL83R_U4JriQ", -- Marques Brownlee
		"UCXuqSBlHAE6Xw-yeJA0Tunw", -- Linus Tech Tips
		"UCddiUEpeqJcYeBxX1IVBKvQ", -- The Verge
		"UCMiJRAwDNSNzuYeN2uWa0pA", -- Mrwhosetheboss
	}},
	{slug = "programming", title = "Programming", channels = {
		"UCsBjURrPoezykLs9EqgamOA", -- Fireship
		"UC8butISFwT-Wl7EV0hUK0BQ", -- freeCodeCamp.org
		"UC9-y-6csu5WGm29I7JiwpnA", -- Computerphile
		"UC_x5XG1OV2P6uZZ5FSM9Ttw", -- Google for Developers
	}},
	{slug = "mathematics", title = "Mathematics", channels = {
		"UCYO_jab_esuFRV4b17AJtAw", -- 3Blue1Brown
		"UCoxcjq-8xIDTYp3uz647V5A", -- Numberphile
		"UCSju5G2aFaWMqn-_0YBtq5A", -- Stand-up Maths
		"UC1_uAIS3r8Vu6JjXWvastJg", -- Mathologer
	}},
	{slug = "animals", title = "Animals", channels = {
		"UCwmZiChSryoWQCZMIQezgTg", -- BBC Earth
		"UCDPk9MG2RexnOMGTD-YnSnA", -- Nat Geo Animals
		"UCINb0wqPz-A0dV9nARjJlOQ", -- The Dodo
		"UC6E2mP01ZLH_kbAyeazCNdg", -- Brave Wilderness
	}},
	{slug = "nature", title = "Nature", channels = {
		"UCpVm7bg6pXKo1Pr6k5kxG9A", -- National Geographic
		"UCcBp_9YPyma4c3HTadmRJ3Q", -- Nature on PBS
		"UCdsOTr6SmDrxuWE7sJFrkhQ", -- BBC Earth Science
		"UCqOoboPm3uhY_YXhvhmL-WA", -- Discovery
	}},
	{slug = "history", title = "History", channels = {
		"UC9MAhZQQd9egwWCxrwSIsJQ", -- HISTORY
		"UCZwU2G-KVl-P-O-B35chZOQ", -- History Hit
		"UCNIuvl7V8zACPpTmmNIqP2A", -- OverSimplified
	}},
	{slug = "education", title = "Education", channels = {
		"UC4a-Gbdw7vOaccHmFo40b9g", -- Khan Academy
		"UCX6b17PVsYBQ0ip5gyeme-Q", -- CrashCourse
		"UCAuUUnT6oDeKwE6v1NGQxug", -- TED
		"UCsooa4yRKGN_zEE8iknghZA", -- TED-Ed
	}},
	{slug = "art", title = "Art & Design", channels = {
		"UCrPOgNsUldOtQsTf9Kjlm_A", -- The National Gallery
		"UCsWG9ANbrmgR0z-eFk_A3YQ", -- Dezeen
		"UCIPfjC8FVLdul4-35JekB1g", -- ABSTRACT
	}},
	{slug = "photography", title = "Photography", channels = {
		"UC3DkFux8Iv-aYnTRWzwaiBA", -- Peter McKinnon
		"UC5bp5_6h-ZxkBz6S_33ZUVg", -- Mango Street
		"UC_43mQmHwHPTBBqImFrWU3Q", -- Sean Tucker
	}},
	{slug = "food", title = "Food", channels = {
		"UCbpMy0Fg74eXXkvxJrtEn3w", -- Bon Appétit
		"UChBEbMKI1eCcejTtmI32UEw", -- Joshua Weissman
	}},
	{slug = "travel", title = "Travel", channels = {
		"UC4ijq8Cg-8zQKx8OH12dUSw", -- Kara and Nate
		"UC0Ize0RLIbGdH5x4wI45G-A", -- Drew Binsky
		"UCvK4bOhULCpmLabd2pDMtnA", -- Yes Theory
	}},
	{slug = "cars", title = "Cars", channels = {
		"UCjOl2AUblVmg2rA_cRgZkFg", -- Top Gear
		"UCL6JmiMXKoXS6bpP1D3bk8g", -- Donut
		"UCUhFaUpnq31m6TNX2VKVSVA", -- carwow
		"UCLgEVx4mzk3T3mzgbKG54Eg", -- Hagerty
	}},
	{slug = "diy", title = "DIY", channels = {
		"UCUtWNBWbFL9We-cdXkiAuJA", -- This Old House
		"UCY1kMZp36IQSyNx_9h4mpCg", -- Mark Rober
	}},
	{slug = "health", title = "Health & Fitness", channels = {
		"UCFKE7WVJfvaHW5q283SxchA", -- Yoga With Adriene
		"UC8fQzKHIhSoZeSq3bwQx4mw", -- Mayo Clinic
		"UCe0TLA0EsQbE-MjuHXevj2A", -- ATHLEAN-X™
		"UCIJwWYOfsCfz6PjxbONYXSg", -- blogilates
	}},
	{slug = "business", title = "Business", channels = {
		"UCvJJ_dzjViJCoLf5uKUTwoA", -- CNBC
		"UCEAZeUIeJs0IjQiqTCdVSIg", -- Yahoo Finance
		"UCK7tptUDHh-RYDsdxO1-5QQ", -- The Wall Street Journal
	}},
}

function Categories.find(slug)
	for _, category in ipairs(Categories) do
		if category.slug == slug then return category end
	end
end

-- The categories with a chart, in shelf order.
function Categories.charts()
	local charts = {}
	for _, category in ipairs(Categories) do
		if category.chart then table.insert(charts, category) end
	end
	return charts
end

return Categories
