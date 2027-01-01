-- Loads every row the signed-in person owns of the given remote models into
-- the store (lua/data/backend.lua). Appwrite answers a window of rows at a
-- time, so each table is asked again while a window comes back full.
local AccountRows = {}

local WINDOW = 100

-- `done(message)`: nil once every table is in, or what the first failure said.
function AccountRows.load(backend, store, models, done, available)
	local remaining, cancelled, failure = #models, false, nil
	local function finished(model, message)
		failure = failure or message
		remaining = remaining - 1
		if not message and available then available(model, remaining == 0) end
		if remaining == 0 and not cancelled then done(failure) end
	end
	for _, model in ipairs(models) do
		local function window(after)
			backend:load(model:query(nil, {limit = WINDOW, after = after}), store, function(err, records)
				if cancelled then return end
				if err then return finished(model, err.message) end
				if #records == WINDOW then return window(records[#records].id) end
				finished(model)
			end)
		end
		window()
	end
	return function() cancelled = true end
end

return AccountRows
