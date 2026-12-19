local t = require("TestKit")
package.path = "apps/adventure-arena/zilscript/?.lua;apps/adventure-arena/zilscript/?/init.lua;" .. package.path
local parser = require("zilscript.parser")

-- Exercise the public stream interface independently of the string fast path.
local function stream(text, filename)
	local position, line, column = 1, 1, 0
	return {
		-- A caller's stream may expose unrelated methods with these names.
		skipWhitespace = function() error("custom stream method must not be used") end,
		readAtom = function() error("custom stream method must not be used") end,
		readString = function() error("custom stream method must not be used") end,
		at_end = function() return position > #text end,
		peek = function(offset) return text:sub(position + (offset or 0), position + (offset or 0)) end,
		source = function() return {line = line, col = column, file = filename} end,
		getchar = function()
			if position > #text then return nil end
			local char = text:sub(position, position)
			position, column = position + 1, column + 1
			if char == "\n" then line, column = line + 1, 0 end
			return char
		end,
		ungetchar = function()
			if position <= 1 then return end
			position, column = position - 1, column - 1
			if text:sub(position, position) == "\n" then line = line - 1 end
		end,
	}
end

local function compare(left, right)
	if type(left) ~= type(right) then return false end
	if type(left) ~= "table" then return left == right end
	for key, value in pairs(left) do if not compare(value, right[key]) then return false end end
	for key in pairs(right) do if left[key] == nil then return false end end
	local first, second = getmetatable(left), getmetatable(right)
	if first and first.source then return second and compare(first.source, second.source) end
	return not second or not second.source
end

local examples = {
	"", "  \t\r\n  <ROUTINE FOO () <TELL \"Hello\">>",
	"<SETG X 42>\n\n<SETG Y -12>",
	"<TELL \"one\\\"two\\\\three\nline\">", "<FOO A\\ B !\\X !Z>",
	"; <IGNORED THING> <TELL \"ok\">", "<LIST 'THING ,VALUE ?X .Y>",
	"<A (B C) <D \"unterminated", "<TELL \"ends with slash\\",
	"<A !\\\n B>\n<THING>", "<A FOO\\\nBAR>\n<THING>",
	"<ÉCRIRE \"Grüße\">", "<A>\n)"
}
for index, text in ipairs(examples) do
	local fastOK, fast = pcall(parser.parse, text, "fixture.zil")
	local streamOK, streamed = pcall(parser.parse, stream(text, "fixture.zil"), "fixture.zil")
	t.expect(fastOK == streamOK and (fastOK and compare(fast, streamed) or tostring(fast) == tostring(streamed)),
		"string and stream parsing agree on fixture " .. index)
end

local seed = 41
local function choose(items)
	seed = (seed * 48271) % 2147483647
	return items[(seed % #items) + 1]
end
local atoms = {"FOO", "-12", ",HERE", "!\\X", "ONE\\ TWO", "é", "A!B", "\\;"}
local spaces = {" ", "\n", "\t", " \r\n\t"}
for index = 1, 200 do
	local text = "<EXAMPLE" .. choose(spaces) .. choose(atoms) .. choose(spaces)
		.. "(\"hello\\\"world\" " .. choose(atoms) .. ")" .. choose(spaces) .. choose(atoms) .. ">"
	local fastOK, fast = pcall(parser.parse, text, "generated.zil")
	local streamOK, streamed = pcall(parser.parse, stream(text, "generated.zil"), "generated.zil")
	t.expect(fastOK == streamOK and (fastOK and compare(fast, streamed) or tostring(fast) == tostring(streamed)),
		"string and stream parsing agree on generated case " .. index)
end

local names = require("zilscript.compiler.utils")
local function previousIdentifier(value)
	return names.asciiName(value):gsub(":.*$", ""):gsub("^[,.]+", ""):gsub("[,.]", "")
		:gsub("%-", "_"):gsub("&", "_"):gsub("%?", "Q"):gsub("%$", "_DOLLAR_")
		:gsub("!", "_BANG_"):gsub("/", "_"):gsub("\\", "_")
end
local operators = {["+"]="ADD", ["-"]="SUB", ["/"]="DIV", ["*"]="MULL",
	["=?"]="EQUALQ", ["==?"]="EQUALQ", ["N=?"]="NEQUALQ", ["N==?"]="NEQUALQ",
	["0?"]="ZEROQ", ["1?"]="ONEQ", ["G=?"]="GEQ", ["L=?"]="LEQ"}
local function previousFunction(value)
	return operators[value] or names.asciiName(value):gsub(":.*$", ""):gsub("%-", "_")
		:gsub("&", "_"):gsub("%?", "Q"):gsub("%$", "_DOLLAR_"):gsub("!", "_BANG_")
		:gsub("/", "_"):gsub("\\", "_")
end
for byte = 0, 255 do
	local value = ",." .. string.char(byte) .. "A\\B:TYPE"
	local expected, expectedCount = previousIdentifier(value)
	local actual, actualCount = names.normalizeIdentifier(value)
	t.expect(actual == expected and actualCount == expectedCount, "identifier normalization preserves byte " .. byte)
	t.assertEqual(names.normalizeFunctionName(value), previousFunction(value), "function normalization preserves byte " .. byte)
end
for operator, expected in pairs(operators) do
	t.assertEqual(names.normalizeFunctionName(operator), expected, "operator " .. operator .. " keeps its emitted name")
end

os.exit(t.summary() and 0 or 1)
