_G.__headless = true

local t = require("TestKit")
local Localization = require("apps.clipjoin.helpers.Localization")
local Catalogs = require("apps.clipjoin.helpers.Translations")
local xml = require("ui.xml")

local locales = {
	["en-US"] = "en", ["de-DE"] = "de", ["es-ES"] = "es", ["fr-FR"] = "fr", ["it-IT"] = "it",
	["pt_BR"] = "pt-BR", ["ru-RU"] = "ru", ["ja-JP"] = "ja", ["ko-KR"] = "ko", ["zh-Hans-CN"] = "zh-Hans",
}
local path = "apps/clipjoin/"
local function placeholders(phrase)
	local indexes = {}
	for index in phrase:gmatch("{(%d+)}") do indexes[#indexes + 1] = index end
	table.sort(indexes)
	return table.concat(indexes, ",")
end
local function read(file)
	local f = assert(io.open(path .. file, "r"))
	local contents = f:read("*a")
	f:close()
	return contents
end
local function nativeKeys(contents)
	local keys = {}
	for key in contents:gmatch('"([^"]+)"%s*=') do keys[key] = true end
	return keys
end
local nativeCatalog = nativeKeys(read("en.lproj/ClipJoinVideo.strings"))
local resources = xml.loadResources(path .. "resources.xml")
for tag, locale in pairs(locales) do
	local tr = Localization.new({tag})
	t.assertEqual(tr.locale, locale, "Resolve native " .. tag)
	for key, phrase in pairs(Catalogs.en) do
		local localized = Catalogs[locale][key]
		t.expect(type(localized) == "string" and localized ~= "", locale .. " provides " .. key)
		t.assertEqual(placeholders(localized), placeholders(phrase), locale .. " preserves " .. key .. " placeholders")
	end
	local localizedNative = nativeKeys(read(locale .. ".lproj/ClipJoinVideo.strings"))
	for key in pairs(nativeCatalog) do
		t.expect(localizedNative[key], locale .. " provides the native string " .. key)
	end
	t.expect(read(locale .. ".lproj/InfoPlist.strings"):find("NSPhotoLibraryAddUsageDescription", 1, true),
		locale .. " has a native Photos purpose string")
	local source = xml.describeFile(path .. "views/pages/Editor.etlua", {
		available = true, rows = {}, t = tr, resources = resources,
	}).source
	t.expect(source:find(tr("welcome"), 1, true), locale .. " renders the translated welcome text")
	t.expect(source:find(tr("choose"), 1, true), locale .. " forwards its locale to the import partial")
end

t.assertEqual(Localization.resolve({"zh-Hant-TW", "fr-CA"}), "fr", "Unsupported Traditional Chinese falls through")
t.assertEqual(Localization.resolve({"nl-NL", "zh-CN"}), "zh-Hans", "Region-only Simplified Chinese")
t.assertEqual(Localization.resolve({"ar-SA"}), "en", "Unsupported preference defaults to English")
local german = Localization.new({"de-DE"})
local userText = [[100% {2} "$1" < & >]]
t.assertEqual(german("editTextNamed", userText), "Text bearbeiten: " .. userText,
	"Interpolation treats user text and percent signs literally")
t.assertEqual(german.a11y("9:16", false), "9:16", "Unselected label is unchanged")
t.assertEqual(german.a11y("9:16", true), "9:16, ausgewählt", "Selected accessibility label is translated")
os.exit(t.summary() and 0 or 1)
