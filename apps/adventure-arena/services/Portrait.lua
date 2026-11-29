local Portrait = {}

local PREFIX = "apps/adventure-arena/zilscript/"

-- Books can choose a card picture by ID, but cannot ask the reader to open
-- arbitrary files.
local function reference(root, slug, directory)
	if type(root) ~= "string" or not root:match("^books/[a-z0-9][a-z0-9-]*$") then return nil end
	if type(slug) ~= "string" or #slug > 64 or not slug:match("^[a-z0-9][a-z0-9-]*$") then return nil end
	return PREFIX .. root .. "/" .. directory .. "/" .. slug .. ".png"
end

local function available(path)
	local file = path and io.open(path, "rb")
	if not file then return nil end
	file:close()
	return path
end

function Portrait.cardReference(root, slug)
	return available(reference(root, slug, "portraits-color")) or available(reference(root, slug, "portraits"))
end

return Portrait
