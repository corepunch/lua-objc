local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local Videos = require("apps.youtube.pages.VideoRoute")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")

-- The account's playlists, and the videos of one.

-- <Page playlist="watch-later">, and /playlist/<id>. The saved items are the
-- model's; YouTube is asked for the videos they name that the page has not
-- seen, so removing one, or putting it back, asks nothing.
local Playlist = Routes.extend(Videos, {})
function Playlist:init()
	Videos.init(self)
	self.videos, self.known = {}, {}
end
function Playlist:focus(params, restoring)
	Videos.focus(self, params, restoring)
	if not restoring then self.videos, self.known, self.undo = {}, {}, nil end
end
function Playlist:listId()
	return self.params.playlist or self.args.playlist
end
function Playlist:playlist()
	return not self.params.playlist and Playlists:find(self.args.playlist) or nil
end
function Playlist:missing()
	local missing = {}
	for _, id in ipairs(Items:videoIds(self:listId())) do
		if not self.known[id] then table.insert(missing, id) end
	end
	return missing
end
function Playlist:wanted()
	if not self.params.playlist and self:library(Playlists) and not self:playlist() then
		return nil, "error", "This playlist no longer exists."
	end
	return self:libraryKey(self:listId() .. ":" .. table.concat(self:missing(), ","), Items, not self.params.playlist and Playlists)
end
function Playlist:fetch(done, early)
	local ids = self:missing()
	return self.app.api:videos(ids, function(rows, message)
		if rows then
			for _, id in ipairs(ids) do self.known[id] = true end
		end
		done(rows, message)
	end, early)
end
function Playlist:loaded(rows, message)
	for _, row in ipairs(rows or {}) do self.videos[row.id] = row end
	self.message = message
	self.state = message and "error" or "results"
end
function Playlist:list()
	local rows = {}
	if self.state == "error" or not self:library(Items) then return rows end
	for _, id in ipairs(Items:videoIds(self:listId())) do
		if self.videos[id] then table.insert(rows, self.videos[id]) end
	end
	return rows
end
function Playlist:title()
	local playlist = self:playlist()
	return playlist and playlist.name or nil
end
function Playlist:data(state)
	local data = Videos.data(self, state)
	local list, playlist = self:listId(), self:playlist()
	local unavailable = 0
	if data.state ~= "loading" and data.state ~= "error" then
		for _, id in ipairs(Items:videoIds(list)) do
			if self.known[id] and not self.videos[id] then unavailable = unavailable + 1 end
		end
	end
	if unavailable > 0 then data.notice = unavailable .. " saved videos are unavailable on YouTube." end
	if self.undo and self.undo.list ~= list then self.undo = nil end
	data.canUndoRemoval = self.undo ~= nil
	data.videoAction, data.videoActionTitle = "remove", "Remove from " .. (data.title or self.params.title or "Playlist")
	for _, row in ipairs(data.rows) do
		data.handlers["remove-" .. row.id] = function()
			Items:set(list, row.id, false)
			self.undo = {list = list, videoId = row.id}
		end
		data.handlers["context-" .. row.id] = self:menu(data.videoActionTitle, "remove-" .. row.id)
	end
	if playlist then data.toolbar = {view = "pages/playlists/PlaylistToolbar"} end
	return data
end
function Playlist:undoVideoRemoval()
	local undo = Routes.assert(self.undo, "There is nothing to undo.")
	self.undo = nil
	Items:set(undo.list, undo.videoId, true)
end
function Playlist:renamePlaylist()
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	self.app.askName({title = "Rename Playlist", name = playlist.name, confirm = "Save"}, "savePlaylistName")
end
function Playlist:savePlaylistName(name)
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	Routes.assert(playlist:update({name = name}))
end
function Playlist:deletePlaylist()
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	local confirmed = self.app.confirm({title = "Delete Playlist?", confirm = "Delete",
		message = "Its saved videos are removed from this playlist only."})
	if not confirmed then return end
	playlist:remove()
	self.app.show("playlists")
end

-- The account's playlists, by name. Nothing is fetched.
local PlaylistList = Routes.extend(Route, {view = "pages/shared/Library", queries = {canEditLibrary = true}})
function PlaylistList:data(state)
	local ready, waiting, message = self:library(Playlists)
	local playlists, handlers = {}, {}
	for _, playlist in ipairs(ready and Playlists:named() or {}) do
		table.insert(playlists, {id = playlist.id, name = playlist.name})
		handlers["playlist-" .. playlist.id] = function() self.app.show("playlist", {playlist = playlist.id}) end
	end
	return {
		state = waiting or (#playlists > 0 and "results" or "empty"), message = message, failure = state.error,
		playlists = playlists, groups = {}, rows = {}, toolbar = {view = "pages/playlists/ListToolbar"}, handlers = handlers,
	}
end
function PlaylistList:newPlaylist()
	self.app.askName({title = "New Playlist", name = "", confirm = "Create"}, "createPlaylist")
end
function PlaylistList:createPlaylist(name)
	Routes.assert(Playlists:create({name = name}))
end

return {playlist = Playlist, playlists = PlaylistList}
