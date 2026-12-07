local translations = require("apps.clipjoin.helpers.Translations")
local Localization = {}

function Localization.resolve(languages)
	for _, raw in ipairs(languages or {}) do
		local tag = raw:lower():gsub("_", "-")
		local base = tag:match("^([a-z]+)")
		if base == "zh" then
			if tag:find("hans", 1, true) or tag == "zh" or tag == "zh-cn" or tag == "zh-sg" then
				return "zh-Hans"
			end
		elseif base == "pt" then
			return "pt-BR"
		elseif translations[base] then
			return base
		end
	end
	return "en"
end

local function preferredLanguages()
	local override = os.getenv("CLIPJOIN_LOCALE")
	if override and override ~= "" then return {override} end
	for _, module in ipairs({"UIKitNative", "AppKitNative"}) do
		local ok, native = pcall(require, module)
		if ok and native.preferredLanguages then
			-- A bundled iOS app follows its own language in Settings. A fixture
			-- whose localized resources aren't packaged can use AppleLanguages.
			local bundled = native.bundlePreferredLanguages and native.bundlePreferredLanguages()
			if bundled and #bundled > 0 then return bundled end
			return native.preferredLanguages()
		end
	end
	return {"en"}
end

function Localization.new(languages)
	local locale = Localization.resolve(languages or preferredLanguages())
	local catalog = translations[locale]
	local function lookup(key, ...)
		local args = table.pack(...)
		local phrase = assert(catalog[key] or translations.en[key], "Unknown Clip Join string: " .. key)
		return (phrase:gsub("{(%d+)}", function(index)
			local value = args[tonumber(index)]
			return value == nil and "" or tostring(value)
		end))
	end
	return setmetatable({
		locale = locale,
		a11y = function(label, selected) return selected and lookup("selected", label) or label end,
	}, {__call = function(_, ...) return lookup(...) end})
end

return Localization
