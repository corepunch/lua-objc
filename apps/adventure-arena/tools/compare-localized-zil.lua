-- Structural review aid, not a proof of translation quality or playability.
-- Run from the app root: lua tools/compare-localized-zil.lua SOURCE TRANSLATION
local appRoot = debug.getinfo(1, "S").source:match("^@(.*)tools/[^/]+$") or ""
package.path = appRoot .. "zilscript/?.lua;" .. package.path
local parser = require("zilscript.parser")

local function compare(source, translated)
	local issues, strings, unchanged = {}, 0, 0
	local function report(path, message) table.insert(issues, path .. ": " .. message) end
	local function visit(a, b, path, context)
		if not a or not b then report(path, "missing node"); return end
		if a.type ~= b.type then report(path, "node type changed"); return end
		if context == "SYNONYM" or context == "ADJECTIVE" then return end
		local field = a.type == "list" and a[1] and a[1].value
		if field == "SYNONYM" or field == "ADJECTIVE" then
			if not b[1] or b[1].value ~= field then report(path, "vocabulary field changed") end
			return
		end
		if a.name ~= b.name then report(path, "expression changed: " .. tostring(a.name) .. " / " .. tostring(b.name)) end
		if a.type == "string" then
			if context == "INSERT-FILE" then
				local expected = a.value:gsub("^zork%.", "zork-de.")
				if b.value ~= expected then report(path, "import changed unexpectedly") end
			elseif context == "INTERACTIONS" or context == "GLOBAL" then
				if a.value ~= b.value then report(path, "technical string changed") end
			else
				strings = strings + 1
				if a.value == b.value then unchanged = unchanged + 1 end
			end
		elseif a.value ~= b.value then
			report(path, "non-string value changed: " .. tostring(a.value) .. " / " .. tostring(b.value))
		end
		local kind = a.name or (a.type == "list" and a[1] and a[1].value)
		if #a ~= #b then report(path, "child count changed: " .. #a .. " / " .. #b) end
		for i = 1, math.min(#a, #b) do visit(a[i], b[i], path .. "/" .. i, kind or context) end
	end
	if #source ~= #translated then report("root", "top-level form count changed") end
	for i = 1, math.min(#source, #translated) do visit(source[i], translated[i], tostring(i), nil) end
	return { issues = issues, strings = strings, unchanged = unchanged }
end

if ... == "compare-localized-zil" then return { compare = compare } end
local source = assert(arg[1], "usage: lua tools/compare-localized-zil.lua SOURCE TRANSLATION")
local localized = assert(arg[2], "usage: lua tools/compare-localized-zil.lua SOURCE TRANSLATION")
local result = compare(parser.parse_file(source), parser.parse_file(localized))
for _, issue in ipairs(result.issues) do print(issue) end
print(string.format("%d structural differences; %d/%d text strings unchanged (review manually)",
	#result.issues, result.unchanged, result.strings))
if #result.issues > 0 then os.exit(1) end
