-- What every page of Video Browser answers. The attribution badge goes
-- Home, Retry asks again, and a page of what an account keeps online waits
-- until those rows are in the store.
local Route = {}

function Route:browse()
	self.app.show("home")
end

-- Asks again: the account's rows when they did not load, then the page's own.
function Route:retry()
	self.app.reloadAccount()
	self.asked, self.restoring = nil, nil
end

-- The generation of the account's rows once they are in the store. While
-- they are not, nil and what the page shows meanwhile: loading, or the
-- message of the load that failed.
function Route:library()
	local account = self.app.account()
	if account.ready then return account.generation end
	return nil, account.error and "error" or "loading", account.error
end

function Route:canEditLibrary()
	return self.app.account().ready
end

return Route
