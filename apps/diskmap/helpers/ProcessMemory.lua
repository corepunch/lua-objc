local ProcessMemory = {}

local GROUPS = {
	Safari = {icon = "safari", color = "systemBlue"},
	Codex = {icon = "terminal.fill", color = "systemTeal"},
	Claude = {icon = "sparkles", color = "systemOrange"},
	Grok = {icon = "sparkles", color = "systemPink"},
	OpenCode = {icon = "chevron.left.forwardslash.chevron.right", color = "systemGreen"},
	Simulators = {icon = "iphone", color = "systemIndigo"},
	["Other processes"] = {icon = "gearshape", color = "systemGray"},
}
local TOOLS = {safari = "Safari", codex = "Codex", claude = "Claude", grok = "Grok", opencode = "OpenCode"}

local function owner(executable)
	local path = executable:lower()
	local binary = path:match("([^/]+)$")
	if binary == "launchd_sim" or path:find("/coresimulator/", 1, true)
		or path:find("/coresimulator.framework/", 1, true) or path:find("/simulator.app/", 1, true) then
		return "Simulators"
	end
	if path:find("/codex framework.framework/", 1, true)
		or path:find("/codex-cli/", 1, true)
		or path:find("/application support/codex/", 1, true)
		or path:find("/.codex/", 1, true) then
		return "Codex"
	end
	if path:find("com.apple.safari", 1, true) or binary == "safarinotificationagent" then
		return "Safari"
	end
	local bundle = executable:match("([^/]+)%.app/")
	return TOOLS[bundle and bundle:lower() or binary] or bundle
end

-- Each process contributes once. Helpers with no owner in their executable
-- can inherit an identifiable parent. Unattributed helpers stay in Other.
function ProcessMemory.groups(processes)
	local byPID, owners, groups = {}, {}, {}
	for _, process in ipairs(processes) do byPID[process.pid] = process end
	local function groupOf(process)
		if owners[process.pid] ~= nil then return owners[process.pid] end
		owners[process.pid] = false -- guard against a cyclic process snapshot
		local parent = byPID[process.parent]
		local parentGroup = parent and groupOf(parent)
		local name = parentGroup == "Simulators" and parentGroup or owner(process.executable) or parentGroup
		owners[process.pid] = name or false
		return name
	end
	for _, process in ipairs(processes) do
		if process.bytes > 0 then
			local name = groupOf(process) or "Other processes"
			local group = groups[name]
			if not group then
				local style = GROUPS[name] or {}
				group = {id = name, name = name, icon = style.icon or "app", color = style.color, bytes = 0, count = 0}
				groups[name] = group
			end
			group.bytes, group.count = group.bytes + process.bytes, group.count + 1
		end
	end
	local rows = {}
	for _, group in pairs(groups) do table.insert(rows, group) end
	table.sort(rows, function(a, b)
		if a.bytes ~= b.bytes then return a.bytes > b.bytes end
		return a.name < b.name
	end)
	return rows
end

return ProcessMemory
