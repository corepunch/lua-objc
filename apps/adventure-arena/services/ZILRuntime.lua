local Portrait = require("apps.adventure-arena.services.Portrait")

local ZILRuntime = {}

local function remoteOpen(readFile, fallback)
	if not readFile then return fallback end
	local remoteIO = {}
	function remoteIO.open(path, mode)
		if type(path) ~= "string" then
			error("zilscript requested a non-string file path")
		end
		if path:sub(1, 1) == "/" or (mode and mode:find("[wa+]")) then
			return fallback(path, mode)
		end
		local body, err = readFile(path)
		if not body then return nil, err end
		local closed = false
		return {
			read = function(_, mode)
				if closed then return nil end
				if mode == "*a" or mode == "*all" or mode == nil then return body end
				return body
			end,
			close = function() closed = true end,
		}
	end
	return remoteIO.open
end

-- zilscript's compiler resolves imports through the host globals. Scope that
-- context to one synchronous load/resume, and restore it even after failures.
local function withContext(readFile, paths, operation)
	local originalOpen, originalPath, originalZilPath = io.open, package.path, package.zilpath
	io.open = remoteOpen(readFile, originalOpen)
	package.path, package.zilpath = paths.lua, paths.zil
	local result = table.pack(pcall(operation))
	io.open, package.path, package.zilpath = originalOpen, originalPath, originalZilPath
	if not result[1] then error(result[2], 0) end
	return table.unpack(result, 2, result.n)
end

-- A private Park–Miller generator: an autosave replays its commands against
-- the same sequence, and nothing else in the app can advance it between turns
-- the way the shared math.random could.
function ZILRuntime.random(seed)
	local state = math.floor(tonumber(seed) or 1) % 2147483647
	if state <= 0 then state = state + 2147483646 end
	return function(m, n)
		state = state * 48271 % 2147483647
		local unit = (state - 1) / 2147483646
		if m == nil then return unit end
		if n == nil then m, n = 1, m end
		return m + math.floor(unit * (n - m + 1))
	end
end

-- A string property of the player's room, or nil when it has none. Strings
-- compiled into the story live in its memory; others are Lua strings.
local function roomString(env, propertyId)
	local here, id = env.HERE, env[propertyId]
	if not here or not id or type(env.GETP) ~= "function" then return nil end
	local ok, value = pcall(env.GETP, here, id)
	if ok and type(value) == "number" and value ~= 0 and env.mem then
		local readOK, text = pcall(function() return env.mem:string(value) end)
		if readOK and text then return tostring(text) end
	elseif ok and type(value) == "string" then
		return value
	end
	return nil
end

-- An invalid optional extension cannot block the rest of the sheet.
local function portraitReference(env, assetRoot)
	if type(env.RPG_PORTRAIT) ~= "function" then return nil end
	local ok, slug = pcall(env.RPG_PORTRAIT)
	if ok then return Portrait.reference(assetRoot, slug) end
end

function ZILRuntime.new(game, readFile, seed)
	local sourceBase = game.id:gsub("%.", "/")
	local paths = {
		lua = "apps/adventure-arena/zilscript/?.lua;apps/adventure-arena/zilscript/?/init.lua;" .. package.path,
		zil = "apps/adventure-arena/zilscript/" .. sourceBase .. "/?.zil;"
			.. "apps/adventure-arena/zilscript/?.zil;apps/adventure-arena/zilscript/?/?.zil",
	}
	return withContext(readFile, paths, function()

		local runtime = require("zilscript.runtime")
		local env = runtime.create_game_env()
		env.END_WITHOUT_PROMPT = true
		env.rawget, env.rawset, env.rawequal = rawget, rawset, rawequal
		env.math = setmetatable({ random = ZILRuntime.random(seed or os.time()),
			randomseed = function() end }, { __index = math })
		local bootstrapPath = "apps/adventure-arena/zilscript/zilscript/bootstrap.lua"
		local bootstrap = readFile and readFile(bootstrapPath)
		if bootstrap then
			assert(runtime.execute(bootstrap, bootstrapPath, env, true),
				"failed to initialize zilscript")
		else
			assert(runtime.init(env), "failed to initialize zilscript")
		end
		-- The bootstrap derives its own default search path from package.path;
		-- restore the game's directory afterward so INSERT-FILE resolves relative
		-- to the selected catalog entry on both disk and streamed iOS files.
		package.zilpath = paths.zil

		local root = "apps/adventure-arena/zilscript/" .. sourceBase
		local start = root .. "/" .. game.startFile
		assert(runtime.load_zil_files({ start }, env, { silent = true }),
			"failed to load " .. game.title)

		local Setup = require("zilscript.rpg_setup")
		local assetRoot = game.portraitRoot or sourceBase
		local profiles
		local function setupProfiles()
			if not profiles then
				profiles = withContext(readFile, paths, function()
					local list = Setup.profiles(env)
					for _, profile in ipairs(list) do
						profile.portrait = Portrait.cardReference(assetRoot, profile.id)
					end
					return list
				end)
			end
			return profiles
		end
		return {
			setupProfiles = setupProfiles,
			defaultSetup = function()
				-- A story can opt fresh readers into a fixed hero without
				-- changing the roster or the identity used by older saves.
				local id = env.RPG_DEFAULT_PROFILE
				if type(id) ~= "string" then return nil end
				for _, profile in ipairs(setupProfiles()) do
					if profile.id == id then return { id = id, name = profile.title } end
				end
				return nil
			end,
			start = function(_, selection, restoreLegacy)
				return withContext(readFile, paths, function()
					if restoreLegacy and type(env.RPG_RESTORE_LEGACY) == "function" then
						env.RPG_RESTORE_LEGACY()
					end
					if selection then
						local ok, reason = Setup.select(env, selection)
						if not ok then error(reason, 0) end
					end
					local engine = runtime.create_game(env, true)
					local opening = engine:start()
					return {
						isRunning = function() return engine:is_running() end,
						requiresSetup = function()
							return type(env.RPG_PRESET_COUNT) == "function" and env.RPG_PRESET_COUNT() > 0
								and not env.ZIL_TRUE(env.RPG_STARTED)
						end,
						resume = function(_, command)
							return withContext(readFile, paths, function() return engine:resume(command) end)
						end,
						canExportSheet = function()
							return type(env.RPG_EXPORT_SHEET) == "function" and env.ZIL_TRUE(env.RPG_STARTED)
						end,
						characterSheet = function()
							if type(env.RPG_EXPORT_SHEET) ~= "function" then return nil end
							return withContext(readFile, paths, function()
								local sheet = { rows = {}, title = game.title }
								env.SHEET_IDENTITY = function(name, profile)
									sheet.name, sheet.profile = name, profile
								end
								env.SHEET_ROW = function(label, value, maximum, group, rankLabel)
									table.insert(sheet.rows, {
										label = label, value = value, maximum = maximum > 0 and maximum or nil,
										group = type(group) == "string" and group or nil,
										rankLabel = type(rankLabel) == "string" and rankLabel or nil,
									})
								end
								local ok, result = pcall(env.RPG_EXPORT_SHEET)
								env.SHEET_IDENTITY, env.SHEET_ROW = nil, nil
								if not ok then error(result, 0) end
								if result then
									sheet.portrait = portraitReference(env, assetRoot)
									if not sheet.portrait and env.RPG_PRESET_INDEX then
										local preset = setupProfiles()[env.RPG_PRESET_INDEX]
										sheet.portrait = preset and Portrait.reference(assetRoot, preset.id)
									end
									return sheet
								end
							end)
						end,
						progress = function()
							return {
								score = tonumber(env.SCORE) or 0,
								moves = tonumber(env.MOVES) or 0,
								maxScore = tonumber(env.SCORE_MAX) or 0,
							}
						end,
						roomName = function()
							return withContext(readFile, paths, function()
								return roomString(env, "PQDESC") or ""
							end)
						end,
						-- Visible objects with the verbs the story accepts for
						-- them; nested entries are the contents of open things.
						items = function()
							return withContext(readFile, paths, function()
								local ok, items = pcall(function() return engine:resume("room-items") end)
								if not ok or type(items) ~= "table" then return {} end
								local heldOK, held = pcall(function() return engine:resume("inventory-items") end)
								if heldOK and type(held) == "table" then
									for _, item in ipairs(held) do table.insert(items, item) end
								end
								return items
							end)
						end,
						exits = function()
							return withContext(readFile, paths, function()
								local ok, exits = pcall(function() return engine:resume("room-exits") end)
								local directions = {}
								if ok and type(exits) == "table" then
									for _, exit in ipairs(exits) do
										if type(exit) == "table" and exit[1] then
											table.insert(directions, tostring(exit[1]):lower())
										end
									end
								end
								return directions
							end)
						end,
					}, opening
				end)
			end,
		}
	end)
end

return ZILRuntime
