local Paths = require("apps.diskmap.helpers.Paths")
local Plan = {}

-- A read-only adapter for the user's cleanup project. The Makefile owns its
-- path patterns, idle checks and ages. Its delete targets are never invoked.
function Plan.read(service, home, review, done)
	local root = home .. "/Developer/cleanup"
	if not service.exists(root .. "/Makefile") then
		done(nil, "The cleanup Makefile was not found in ~/Developer/cleanup.")
		return
	end
	local path = "/opt/homebrew/bin:/usr/local/bin:" .. home .. "/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
	service.command({"/usr/bin/env", "PATH=" .. path, "/usr/bin/make", "--no-print-directory", "-C", root,
		review and "diskmap-review" or "diskmap-plan"}, function(ok, output)
		local rows, complete = {}, false
		for line in (output or ""):gmatch("[^\n]+") do
			local json = line:match("^DISKMAP (.+)$")
			if json then
				local decoded, record = pcall(service.decode, json)
				if decoded and type(record) == "table" then
					if record.complete then complete = true
					elseif Paths.validateReview(record.path) then table.insert(rows, record) end
				end
			end
		end
		if not ok or not complete then done(nil, "The cleanup Makefile could not finish its read-only plan."); return end
		done(rows)
	end)
end

-- The export provides a tool location and the Makefile setting. These
-- invocations are fixed here so a plan cannot supply arbitrary commands.
function Plan.command(row)
	local tool, option = row.tool, row.option
	if type(tool) ~= "string" or type(option) ~= "string" then return nil end
	local allowed = tool:match("^/opt/homebrew/bin/([^/]+)$") or tool:match("^/usr/local/bin/([^/]+)$")
	if not allowed and row.action == "uvCleanup" then allowed = tool:match("^/Users/[^/]+/%.local/bin/(uv)$") end
	if row.action == "brewCleanup" and allowed == "brew" and (option == "all" or option:match("^%d+$")) then
		return {"/usr/bin/env", "HOMEBREW_NO_AUTO_UPDATE=1", tool, "cleanup", "--prune=" .. option}
	end
	if row.action == "uvCleanup" and allowed == "uv" and option:match("^%d+$") then
		return {"/usr/bin/env", "UV_LOCK_TIMEOUT=" .. option, tool, "cache", "clean", "--cache-dir", row.path}
	end
end

return Plan
