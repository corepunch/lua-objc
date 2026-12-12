-- The development library includes archival and fan adventures.
local games = {}
for _, game in ipairs(require("apps.adventure-arena.OriginalCatalog")) do
	table.insert(games, game)
end

table.insert(games, 1, {
	id = "infocom.planetfall",
	roomCount = 105,
	collection = "Infocom Classics",
	difficulty = "Standard",
	statusLine = "time",
	title = "Planetfall",
	shortDescription = "Survive a crash landing on an alien world.",
	description = "Your shift as a junior ensign aboard the Stellar Patrol Ship Feinstein begins with a deck to scrub. A shipboard emergency sends you scrambling for an escape pod. You land on an apparently deserted planet, where a little robot named Floyd helps you explore an abandoned research complex and piece together what happened to its inhabitants.",
	author = "Infocom",
	year = 1983,
	rating = 0,
	reviewCount = 0,
	startFile = "planetfall.zil",
	reviews = {},
	genre = "Sci-Fi Adventure",
	categories = { "Sci-Fi" },
	cover = "apps/adventure-arena/assets/planetfall.jpg",
})

table.insert(games, 3, {
	id = "infocom.spellbreaker",
	roomCount = 79,
	collection = "Infocom Classics",
	difficulty = "Expert",
	title = "Spellbreaker",
	shortDescription = "Magic itself is failing — save it.",
	description = "Spells that once made everyday life possible are starting to fail. At a guild meeting in Borphee, the other guildmasters are suddenly turned into amphibians, and a figure in a dark cloak slips out of the hall. Follow the figure and work out how a set of strange cubes fits into the unraveling of magic. This is the final adventure in the Enchanter trilogy.",
	author = "Infocom",
	year = 1985,
	rating = 0,
	reviewCount = 0,
	startFile = "z6.zil",
	reviews = {},
	genre = "Fantasy Adventure",
	cover = "apps/adventure-arena/assets/spellbreaker.jpg",
})

table.insert(games, 6, {
	id = "infocom.lurkinghorror",
	roomCount = 71,
	collection = "Infocom Classics",
	difficulty = "Standard",
	title = "The Lurking Horror",
	shortDescription = "Something ancient stirs beneath the campus.",
	description = "A blizzard rages outside G.U.E. Tech. You brave the storm to reach the computer lab and finish your term paper, but your file has been corrupted — partially overwritten by the Department of Alchemy's files. As you investigate, you descend into steam tunnels and ancient chambers where something ancient and malevolent stirs. Infocom's only horror game, inspired by the works of H.P. Lovecraft.",
	author = "Infocom",
	year = 1987,
	rating = 0,
	reviewCount = 0,
	startFile = "h1.zil",
	reviews = {},
	genre = "Psychological Horror",
	categories = { "Horror" },
	cover = "apps/adventure-arena/assets/lurkinghorror.jpg",
})

table.insert(games, 7, {
	id = "infocom.zork1",
	roomCount = 110,
	collection = "The Zork Trilogy",
	difficulty = "Standard",
	title = "Zork I: The Great Underground Empire",
	shortDescription = "Explore the Great Underground Empire.",
	description = "You are standing in an open field west of a white house, with a boarded front door. You are about to begin a legendary adventure that started it all — a journey into the Great Underground Empire. Navigate treacherous mazes, collect treasures, and outwit the fearsome Grues that lurk in the dark.\n\nOriginally created at MIT in the late 1970s, Zork pioneered the text adventure genre and established many of the conventions still used in interactive fiction today.",
	author = "Infocom",
	year = 1980,
	rating = 0,
	reviewCount = 0,
	startFile = "zork1.zil",
	reviews = {},
	genre = "Classic Adventure",
	cover = "apps/adventure-arena/assets/zork1.jpg",
})

table.insert(games, 8, {
	id = "infocom.zork2",
	roomCount = 86,
	collection = "The Zork Trilogy",
	difficulty = "Advanced",
	title = "Zork II: The Wizard of Frobozz",
	shortDescription = "Confront the capricious Wizard of Frobozz.",
	description = "At the far end of an ancient barrow, a faint light leads deeper underground. Your lantern and sword are close at hand. Beyond the tunnel lie the Wizard of Frobozz and the troublesome spells he casts on passing adventurers. Explore his domain and find a way past the obstacles his magic leaves in your path.",
	author = "Infocom",
	year = 1981,
	rating = 0,
	reviewCount = 0,
	startFile = "zork2.zil",
	reviews = {},
	genre = "Classic Adventure",
	cover = "apps/adventure-arena/assets/zork2.jpg",
})

table.insert(games, 9, {
	id = "infocom.zork3",
	roomCount = 89,
	collection = "The Zork Trilogy",
	difficulty = "Advanced",
	title = "Zork III: The Dungeon Master",
	shortDescription = "The final chapter of the Zork trilogy.",
	description = "A dream of your past adventures ends with a summons from a silver-haired man. You wake at the foot of an endless stair with your old brass lantern nearby. Follow the passages into the lowest reaches of the Great Underground Empire and discover what the Dungeon Master expects of you in his final test.",
	author = "Infocom",
	year = 1982,
	rating = 0,
	reviewCount = 0,
	startFile = "zork3.zil",
	reviews = {},
	genre = "Classic Adventure",
	cover = "apps/adventure-arena/assets/zork3.jpg",
})

table.insert(games, 20, {
	id = "books.last-door-of-battleworld",
	roomCount = 25,
	title = "The Last Door of Battleworld",
	shortDescription = "Stop Doom from sealing the way home.",
	description = "Stranded on a planet made from pieces of other worlds, Spider-Man, Storm or Iron Man must find a way home. Face Kang at the ridge, meet the healer Zsaji and discover what Doom wants aboard Galactus’s ship.",
	author = "Unofficial fan adventure",
	year = 2026,
	rating = 0,
	reviewCount = 0,
	reviews = {},
	startFile = "last-door-of-battleworld.zil",
	genre = "Superhero RPG",
	ruleset = "superhero-percentile",
	statusLine = "moves",
	collection = "Fan Adventures",
	difficulty = "Introductory",
	categories = { "Read with Kids", "Superheroes" },
	cover = "apps/adventure-arena/zilscript/books/last-door-of-battleworld/cover.jpg",
})

return games
