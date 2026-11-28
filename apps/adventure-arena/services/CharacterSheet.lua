local etlua = require("etlua")
local Portrait = require("apps.adventure-arena.services.Portrait")
local CharacterSheet = {}

local TEMPLATE = "apps/adventure-arena/views/exports/CharacterSheet.etlua"

local text = {
	sheet = "Character sheet", adventure = "Adventure", profile = "Profile",
	abilities = "Core abilities", powers = "Powers", resources = "Current status", stats = "Statistics",
	attribute = "Attribute", rank = "Rank", value = "Value", portrait = "Portrait",
	notes = "Field notes", handwritten = "For handwritten notes. Not read from the game.",
	powerNotes = "Power uses & limits", talents = "Talents & gear", contacts = "Contacts", history = "History",
}

local function loadTemplate(readFile)
	if readFile then
		return assert(readFile(TEMPLATE))
	end
	local file = assert(io.open(TEMPLATE, "rb"))
	local source = assert(file:read("a"))
	file:close()
	return source
end

function CharacterSheet.presentation(sheet)
	local groups = { abilities = {}, powers = {}, resources = {}, stats = {} }
	for _, row in ipairs(sheet.rows) do
		local group = groups[row.group] or groups.stats
		local value = row.maximum and tostring(row.value) .. " / " .. tostring(row.maximum) or tostring(row.value)
		group[#group + 1] = { label = row.label, rank = row.rankLabel, value = value }
	end
	local tables = {}
	for _, key in ipairs({ "abilities", "powers", "stats" }) do
		local rows, hasRanks = groups[key], false
		for _, row in ipairs(rows) do
			if type(row.rank) == "string" and row.rank ~= "" then hasRanks = true end
		end
		if #rows > 0 then
			tables[#tables + 1] = { id = key, title = text[key], rows = rows, hasRanks = hasRanks }
		end
	end

	local notes = { text.notes }
	if #groups.abilities > 0 and #groups.powers > 0 then
		notes = { text.powerNotes, text.talents, text.contacts, text.history }
	end
	return { text = text, sheet = sheet, vitals = groups.resources, tables = tables, notes = notes }
end

function CharacterSheet.document(sheet, readFile)
	local data = CharacterSheet.presentation(sheet)
	data.portrait = Portrait.dataURI(sheet.portrait, readFile)
	return assert(etlua.render(loadTemplate(readFile), data))
end

function CharacterSheet.print(ns, sheet)
	if type(ns.printHTML) ~= "function" then return false end
	local document = CharacterSheet.document(sheet, ns._readFile)
	return ns.printHTML(document, text.sheet .. ": " .. sheet.name) == true
end

return CharacterSheet
