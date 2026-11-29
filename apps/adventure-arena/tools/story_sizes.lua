local parser = require("zilscript.parser")

local StorySizes = {}

-- These rooms are character selection screens with no playable exits.
local setupRooms = {
	["books.last-door-of-battleworld"] = "SETUP-DESK",
	["books.the-water-that-answers"] = "PROFILE-DESK",
}

local function read(path)
	local file = assert(io.open(path, "rb"))
	local content = assert(file:read("a"))
	file:close()
	return content
end

local function resolveInsert(root, source, target)
	local name = target:gsub("%.zil$", ""):gsub("%.", "/")
	local parent = assert(source:match("^(.+)/[^/]+$"))
	for _, stem in ipairs({ parent .. "/" .. name, root .. "/" .. name }) do
		local prefix, basename = assert(stem:match("^(.+/)([^/]+)$"))
		for _, path in ipairs({ stem .. ".zil", prefix .. basename:lower() .. ".zil" }) do
			local file = io.open(path, "rb")
			if file then
				file:close()
				return path
			end
		end
	end
	error(string.format("%s inserts missing source %q", source, target))
end

local function hasTakeFlag(form)
	for _, property in ipairs(form) do
		local head = property[1]
		if property.type == "list" and head and head.type == "ident" and head.value:upper() == "FLAGS" then
			for i = 2, #property do
				local flag = property[i]
				if flag.type == "ident" and flag.value:upper() == "TAKEBIT" then
					return true
				end
			end
			return false
		end
	end
end

function StorySizes.measure(root, dir, startFile, id)
	local packagePath = root .. "/" .. dir .. "/"
	local seen, rooms, objects = {}, {}, {}
	local function scan(path)
		if seen[path] or path:sub(1, #packagePath) ~= packagePath then return end
		seen[path] = true
		for _, form in ipairs(parser.parse(read(path), path)) do
			local kind = form.name and form.name:upper()
			local first = form[1]
			if kind == "INSERT-FILE" and first and first.type == "string" then
				scan(resolveInsert(root, path, first.value))
			elseif (kind == "ROOM" or kind == "OBJECT") and first and first.type == "ident" then
				local name = first.value:upper()
				if kind == "ROOM" then
					rooms[name] = true
				else
					local takeable = hasTakeFlag(form)
					-- A description-only redeclaration leaves earlier flags in place.
					if takeable ~= nil or objects[name] == nil then
						objects[name] = takeable == true
					end
				end
			end
		end
	end
	scan(packagePath .. startFile)

	local size = { rooms = 0, setup = 0, objects = 0, takeable = 0 }
	for name in pairs(rooms) do
		local column = name == setupRooms[id] and "setup" or "rooms"
		size[column] = size[column] + 1
	end
	for _, takeable in pairs(objects) do
		size.objects = size.objects + 1
		if takeable then size.takeable = size.takeable + 1 end
	end
	return size
end

function StorySizes.report(root)
	local function quote(path)
		return "'" .. path:gsub("'", "'\\''") .. "'"
	end
	local manifests = assert(io.popen("find " .. quote(root .. "/books") .. " " .. quote(root .. "/infocom")
		.. " -mindepth 2 -maxdepth 2 -name game.json -type f"))
	local games = {}
	for path in manifests:lines() do
		local manifest = read(path)
		local id = assert(manifest:match('"id"%s*:%s*"([^"]+)"'), path .. " has no id")
		local start = assert(manifest:match('"startFile"%s*:%s*"([^"]+)"'), path .. " has no startFile")
		local dir = path:sub(#root + 2):gsub("/game%.json$", "")
		local size = StorySizes.measure(root, dir, start, id)
		size.id = id
		table.insert(games, size)
	end
	assert(manifests:close())
	table.sort(games, function(a, b)
		if a.rooms == b.rooms then return a.id < b.id end
		return a.rooms > b.rooms
	end)

	local lines = {
		"# Adventure sizes",
		"",
		string.format("%d games with a `game.json` manifest under `books/` or `infocom/`.", #games),
		"",
		"From the lua-objc root, run `lua apps/adventure-arena/tools/adventure-sizes.lua` to regenerate this report.",
		"",
		"The script follows each manifest's entry point and its package-local literal ZIL imports.",
		"It counts unique top-level room and object IDs. Setup-only rooms have their own column.",
		"Objects include scenery, characters, and package-local globals. Takeables are objects with",
		"`TAKEBIT`, including starting gear and alternate item states. These source counts measure",
		"authored content. Reachability, puzzle count, ending count, and playtime require separate analysis.",
		"",
		"| Game ID | Authored rooms | Setup rooms | Object IDs | Takeable IDs |",
		"| --- | ---: | ---: | ---: | ---: |",
	}
	for _, game in ipairs(games) do
		table.insert(lines, string.format("| `%s` | %d | %d | %d | %d |",
			game.id, game.rooms, game.setup, game.objects, game.takeable))
	end
	return table.concat(lines, "\n") .. "\n"
end

return StorySizes
