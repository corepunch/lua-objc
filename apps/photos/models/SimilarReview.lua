local Library = require("apps.photos.models.Library")
local Review = {}
Review.__index = Review

function Review.new(store)
	local self = store:load() or {groups = {}, picked = {}, skipped = 0}
	self.store = store
	-- Counts the edits of groups and picks: a page shows the ones it has seen.
	self.changes = 0
	-- Counts the series added by `found`, which change nothing above them.
	self.batches = 0
	return setmetatable(self, Review)
end

-- Compares everything again. `before` is set until all shots are compared:
-- those taken earlier are still to do, newest first.
function Review:start()
	self.groups, self.skipped, self.picked, self.anchor = {}, 0, {}, nil
	self.before = math.huge
	self.changes = self.changes + 1
	self.store:save(self)
end

-- Adds series after the ones already there. Picks and order stay.
function Review:found(groups, skipped, before)
	local all = table.move(self.groups, 1, #self.groups, 1, {})
	self.groups = table.move(groups, 1, #groups, #all + 1, all)
	self.skipped, self.before = self.skipped + skipped, before
	if #groups > 0 then self.batches = self.batches + 1 end
	self.store:save(self)
end

-- The shot to keep when the person does not choose: the largest file.
local function keeper(group)
	local best = group[1]
	for _, m in ipairs(group) do if (m.bytes or -1) > (best.bytes or -1) then best = m end end
	return best
end

-- `spare` is the most that deleting similar shots can free: every series
-- keeps one.
function Review:summary()
	local stats = Library.summary(self.groups[1] or {})
	for i = 2, #self.groups do Library.summary(self.groups[i], stats) end
	stats.cover, stats.skipped = self.groups[1] and self.groups[1][1], self.skipped
	stats.spare = stats.bytes
	for _, group in ipairs(self.groups) do stats.spare = stats.spare - (keeper(group).bytes or 0) end
	return stats
end

-- Size measurements arrive separately from the inventory. They don't
-- change group membership or require a new checkpoint.
function Review:measure(library)
	local changed = false
	for _, group in ipairs(self.groups) do
		for i, m in ipairs(group) do
			if not m.bytes then
				local fresh = library:similarShot(m)
				if fresh and fresh.bytes then group[i], changed = fresh, true end
			end
		end
	end
	return changed
end

function Review:scroll(section, item, offset)
	if not section then return end
	local old = self.anchor
	if old and old[1] == section and old[2] == item and old[3] == offset then return end
	self.anchor = {section, item, offset}
	self.store:scroll(self.anchor)
end

function Review:toggle(item)
	self.picked[item.id] = not self.picked[item.id] or nil
	self.changes = self.changes + 1
	self.store:pick(item, self.picked[item.id])
end

-- Picks every shot but one in each series. Favorites are never picked.
function Review:pickExtras()
	self.picked = {}
	for _, group in ipairs(self.groups) do
		local keep, favorite = keeper(group), false
		for _, m in ipairs(group) do favorite = favorite or m.favorite end
		for _, m in ipairs(group) do
			if not m.favorite and (favorite or m ~= keep) then self.picked[m.id] = true end
		end
	end
	self.changes = self.changes + 1
	self.store:save(self)
end

function Review:deselect()
	self.picked = {}
	self.changes = self.changes + 1
	self.store:save(self)
end

-- Resolve the ordered snapshot against the complete PhotoKit inventory.
-- Count surviving members before the visible one, so even deletion of its
-- entire section advances to the next group without skipping any of it.
function Review:reconcile(library, removed)
	local groups, picked, changed = {}, {}, false
	local anchor, section, index = self.anchor
	local offset = anchor and anchor[3]
	for i, group in ipairs(self.groups) do
		local row = {}
		local visible = anchor and i == anchor[1]
		if visible then section, index = #groups + 1, 1 end
		for j, old in ipairs(group) do
			local m = library:similarShot(old)
			if m and not (removed and removed[m.id]) then
				if visible and j < anchor[2] then index = index + 1 end
				table.insert(row, m)
				if (m.favorite or false) ~= (old.favorite or false) then
					self.picked[m.id], changed = nil, true
				end
			end
		end
		if #row ~= #group then changed = true end
		if #row > 1 then
			table.insert(groups, row)
			for _, m in ipairs(row) do
				if self.picked[m.id] then picked[m.id] = true end
			end
			if visible then index = math.min(index, #row) end
		elseif visible then
			index, offset = 1, math.max(0, offset)
		end
	end
	if section then
		if #groups == 0 then self.anchor = nil
		else self.anchor = {math.min(section, #groups), index, offset} end
	end
	self.groups, self.picked = groups, picked
	if changed then self.store:save(self) end
end

return Review
