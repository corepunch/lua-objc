local xml = require("ui.xml")
local cache = {}

local Words = {}

-- Match the app's supported languages in preference order. The bundle's
-- selection respects the per-app language setting; a development host with
-- no localized bundle uses the system's preferred languages instead.
function Words.language(languages)
	if type(languages) == "string" then languages = { languages } end
	if languages == nil then
		if rawget(_G, "__headless") then return "en" end
		local native
		for _, name in ipairs({ "UIKitNative", "AppKitNative" }) do
			local ok, module = pcall(require, name)
			if ok and module.preferredLanguages then native = module; break end
		end
		languages = native and native.bundlePreferredLanguages and native.bundlePreferredLanguages() or nil
		if not languages or #languages == 0 then
			languages = native and native.preferredLanguages and native.preferredLanguages() or {}
		end
	end
	for _, language in ipairs(languages) do
		local code = type(language) == "string" and language:lower():match("^([a-z]+)")
		if code == "de" or code == "en" then return code end
	end
	return "en"
end

function Words.load(language)
	language = Words.language(language)
	if not cache[language] then
		cache[language] = xml.loadResources("apps/adventure-arena/resources.xml", language)
	end
	return cache[language]
end

return Words
