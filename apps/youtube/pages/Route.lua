local Model = require("data.model")
local Routes = require("data.routes")
local Categories = require("apps.youtube.helpers.Categories")
local Preferences = require("apps.youtube.models.Preferences")

-- What every page of Video Browser answers. The attribution badge goes
-- Home, Retry asks again, and a page of what an account keeps online waits
-- until those rows are in the store.
local Route = {}

-- Whether the account is a person's own. Everyone else has a guest account.
function Route:signedIn()
	local user = Model.backend.account.user
	return user ~= nil and not user.anonymous
end

function Route:browse()
	self.app.show("home")
end

-- Return in a search field opens the results; an empty field goes Home.
-- Other key commands stay the field's.
function Route:search(command, field)
	if command ~= "submit" then return false end
	local query = field.stringValue:match("^%s*(.-)%s*$")
	if query == "" then self.app.show("home") else self.app.show("search", {query = query}) end
	return true
end

-- Asks again: the account's rows when they did not load, then the page's own.
function Route:retry()
	self.app.reloadAccount()
	self.asked, self.restoring = nil, nil
end

-- The generation of the account's rows once they are in the store. While
-- they are not, nil and what the page shows meanwhile: loading, or the
-- message of the load that failed.
function Route:library(first, second)
	local account = self.app.account()
	if account.ready then return account.generation end
	-- A list can read its own complete tables while the rest are syncing.
	if first and account.loaded then
		local missing = first
		if account.loaded[first] then missing = second end
		if not missing or account.loaded[missing] then return account.generation end
		if not account.error then self.app.waiting[missing] = true end
	end
	return nil, account.error and "error" or "loading", account.error
end

-- The key of a page that waits for the account's rows: nil and the state to
-- show until they are in.
function Route:libraryKey(rest, first, second)
	local generation, state, message = self:library(first, second)
	if not generation then return nil, state, message end
	return generation .. ":" .. rest
end

-- A row's "More" menu with one item, which runs the page's action `name`.
function Route:menu(title, name)
	return function() return {{title = title, action = function() self.app.perform(name) end}} end
end

-- Follows the topic `slug`, or stops: its videos join or leave Home.
function Route:followTopic(slug)
	if not self.app.account().ready then return end
	local category = Categories.find(slug)
	Routes.assert(Preferences:follow(category.title, not Preferences:follows(category.title)))
end

function Route:canEditLibrary()
	return self.app.account().ready
end

return Route
