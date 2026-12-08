-- Inventory source text before a book is translated. Run from this app's root:
-- lua tools/story-localization-inventory.lua
local appRoot = debug.getinfo(1, "S").source:match("^@(.*)tools/[^/]+$") or ""
package.path = appRoot .. "zilscript/?.lua;" .. appRoot .. "../../?.lua;" .. package.path
local parser = require("zilscript.parser")

local function inspect(node, context, counts)
	if node.type == "string" and context ~= "INSERT-FILE" and context ~= "INTERACTIONS" then
		counts.strings = counts.strings + 1
		counts.bytes = counts.bytes + #node.value
		for _ in node.value:gmatch("%S+") do counts.words = counts.words + 1 end
	elseif node.type == "ident" and (context == "SYNONYM" or context == "ADJECTIVE") then
		counts.vocabulary = counts.vocabulary + 1
	end
	local kind = node.name or (node.type == "list" and node[1] and node[1].value)
	for i, child in ipairs(node) do
		if node.type ~= "list" or i ~= 1 then inspect(child, kind or context, counts) end
	end
end

local function measure(files)
	local counts = { strings = 0, bytes = 0, words = 0, vocabulary = 0 }
	for _, path in ipairs(files) do
		for _, form in ipairs(parser.parse_file(path)) do inspect(form, nil, counts) end
	end
	return counts
end

if ... == "story-localization-inventory" then return { measure = measure } end

local catalog = dofile(appRoot .. "OriginalCatalog.lua")
print("Book\tFiles\tStrings\tBytes\tWords\tVocabulary")
for _, game in ipairs(catalog) do
	local slug = assert(game.id:match("^books%.([a-z0-9-]+)$"))
	local directory = appRoot .. "zilscript/books/" .. slug
	local quoted = "'" .. directory:gsub("'", "'\\''") .. "'"
	local paths = assert(io.popen("find " .. quoted .. " -maxdepth 1 -name '*.zil' -type f | sort"))
	local files = {}
	for path in paths:lines() do table.insert(files, path) end
	assert(paths:close())
	local counts = measure(files)
	print(string.format("%s\t%d\t%d\t%d\t%d\t%d", slug, #files, counts.strings,
		counts.bytes, counts.words, counts.vocabulary))
end
