local Controller = require("apps.youtube.Controller")

local catalog = {
	{"aqz-KE-bpKQ", "Big Buck Bunny", "Blender"},
	{"9bZkp7q19f0", "Gangnam Style", "officialpsy"},
	{"fJ9rUzIMcZQ", "Bohemian Rhapsody", "Queen Official"},
	{"M7lc1UVf-VE", "Embedded Web Player Customization", "Google for Developers"},
	{"hT_nvWreIhg", "Counting Stars", "OneRepublicVEVO"},
	{"60ItHLz5WEA", "Faded", "Alan Walker"},
	{"YQHsXMglC9A", "Hello", "Adele"},
	{"0eKVizvYSUQ", "How Google Search Works", "Google"},
	{"hLQl3WQQoQ0", "Someone Like You", "Adele"},
	{"CevxZvSJLk8", "Roar", "KatyPerryVEVO"},
	{"OPf0YbXqDm0", "Uptown Funk", "MarkRonsonVEVO"},
	{"FTQbiNvZqaY", "Africa", "TotoVEVO"},
	{"y6120QOlsfU", "Sandstorm", "Darude"},
	{"ZZ5LpwO-An4", "HEYYEYAAEYAAAEYAEYAA", "ProtoOfSnagem"},
	{"LDU_Txk06tM", "Crab Rave", "Monstercat Instinct"},
	{"4JkIs37a2JE", "Virtual Insanity", "JamiroquaiVEVO"},
	{"aJOTlE1K90k", "Girls Like You", "Maroon5VEVO"},
	{"wrvN87l3s08", "Dark Knight Dummo", "Trippie Redd"},
	{"rYEDA3JcQqw", "Rolling in the Deep", "Adele"},
	{"kXYiU_JCYtU", "Numb", "Linkin Park"},
	{"6Ejga4kJUts", "Zombie", "TheCranberriesVEVO"},
	{"dQw4w9WgXcQ", "Never Gonna Give You Up", "Rick Astley"},
	{"kJQP7kiw5Fk", "Despacito", "Luis Fonsi"},
	{"G7KNmW9a75Y", "Flowers", "Miley Cyrus"},
	{"L_jWHffIx5E", "All Star", "Smash Mouth"},
}

local Fixture = {}

function Fixture.videos()
	local rows = {}
	for _, entry in ipairs(catalog) do
		table.insert(rows, {
			id = entry[1], title = entry[2], channel = entry[3],
			thumbnail = "https://i.ytimg.com/vi/" .. entry[1] .. "/mqdefault.jpg",
		})
	end
	return rows
end

function Fixture.new()
	return Controller.new({
		popular = function(_, done) done(Fixture.videos()) end,
	}, {}, {
		load = function() return {} end,
		loadHistory = function() return {} end,
		saveHistory = function() return true end,
	})
end

return Fixture
