_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local bridge = require("AppKitNative")
local xml = require("ui.xml")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Store = require("apps.adventure-arena.Store")
local SessionController = require("apps.adventure-arena.controllers.SessionController")
local Template = require("ui.template")
local Words = require("apps.adventure-arena.services.Words")
local function resources() return Words.load() end

-- Dictation is the Speech plugin, injected as `speech`: the composer offers
-- a microphone only when it is there, and the recognizer's events fill the
-- command field.
local commands = {}
local function engine()
	return {
		start = function()
			return {
				resume = function(_, command)
					table.insert(commands, command)
					return "Nothing happens."
				end,
				exits = function() return {} end,
				roomName = function() return "West of House" end,
			}, "West of House"
		end,
	}
end

local function open(speech, game)
	local refs
	local phone = setmetatable({ idiom = "phone" }, { __index = ns })
	function phone.Page(props)
		for _, item in ipairs(props.toolbar) do
			t.expect(item.placement ~= "keyboard", "the phone page supplies no keyboard toolbar")
		end
		return ns.Page(props)
	end
	game = game or { id = "zork", title = "Zork", description = "A story." }
	Store.new { games = { game } }
	local controller = SessionController.new { resources = resources,
		model = Session.new { engineFactory = function() return engine() end },
		push = function(_, data)
			local view
			view, refs = xml.renderFile("apps/adventure-arena/views/pages/Session.etlua", data, phone)
			return view, refs
		end,
		back = function() end,
		ns = phone,
		renderTemplate = function() end,
		mountTemplate = function(host, template)
			return Template.new(host, "apps/adventure-arena/views/" .. template .. ".etlua", ns, resources)
		end,
		presentSheet = function() end,
		dismissSheet = function() end,
		haptics = { impact = function() end, notification = function() end },
		after = function() end,
		reduceMotion = function() return true end,
		speech = speech,
	}
	t.expect(controller:show(game.id), "the story opens")
	return controller, controller.refs
end

local function nativeButton(view)
	if view.className:find("Button", 1, true) then return view end
	for _, child in ipairs(view.subviews) do
		local button = nativeButton(child)
		if button then return button end
	end
end

local function tap(view)
	bridge._invokeAction(assert(nativeButton(view), "expected a native button"))
end

local _, quiet = open(nil)
t.expect(quiet.dictate == nil, "without the Speech plugin the composer has no microphone")

local events, calls = nil, {}
local Speech = {
	recognizer = function(onEvent, locale)
		t.assertEqual(locale, "en-US", "dictation follows the parser vocabulary")
		events = onEvent
		return {
			start = function() table.insert(calls, "start") end,
			stop = function() table.insert(calls, "stop") end,
			cancel = function() table.insert(calls, "cancel") end,
		}
	end,
}
local controller, refs = open(Speech)
local input = refs.input
t.expect(refs.dictate ~= nil, "with it the composer offers the microphone")
tap(refs.dictate)
t.assertEqual(calls[1], "start", "the microphone starts the recognizer")
t.assertEqual(controller.refs.dictate.accessibilityLabel, "Stop dictation", "recording has an explicit Stop button")
events("listening", "", "")
events("partial", "open the", "")
t.assertEqual(controller.refs.input.text, "open the", "partial text fills the command field")
t.expect(controller.refs.send == nil, "partial text waits for the final transcription")
t.expect(controller.refs.input == input, "dictation updates the same input without replacing it")
tap(controller.refs.dictate)
t.assertEqual(calls[2], "stop", "tapping again finishes")
t.expect(not nativeButton(controller.refs.dictate).enabled, "Stop is disabled during transcription")
controller:toggleDictation()
t.assertEqual(#calls, 2, "another tap while processing does not restart speech")
events("finished", "open the mailbox", "")
t.assertEqual(controller.refs.input.text, "open the mailbox", "the final text replaces it")
t.assertEqual(#commands, 0, "recognizing speech does not play a turn")
tap(controller.refs.send)
t.assertEqual(commands[1], "open the mailbox", "Send plays the dictated command")
t.assertEqual(controller.refs.input.text, "", "Send clears the input")
t.expect(controller.refs.dictate ~= nil, "Send restores the microphone")

tap(controller.refs.dictate)
events("error", "", "")
t.expect(controller.refs.dictationStatus.text:find("unavailable", 1, true) ~= nil, "a recognition failure is visible")
t.expect(nativeButton(controller.refs.dictate).enabled, "permission errors allow retry")
tap(controller.refs.dictate)
events("partial", "inven", "")
controller.actions.inputFocused()
events("finished", "inventory", "")
t.assertEqual(controller.refs.input.text, "inven", "tapping the field cancels speech and keeps text so far")
t.assertEqual(calls[#calls], "cancel", "choosing to type stops the microphone")
controller.actions.inputChanged("look")
controller.actions.inputCommand("submit")
t.assertEqual(commands[2], "look", "the text field still sends on Return")

tap(controller.refs.dictate)
controller:onDisappear()
events("finished", "north", "")
t.assertEqual(calls[#calls], "cancel", "closing stops pending speech")
t.assertEqual(#commands, 2, "late speech cannot play another turn")

os.exit(t.summary() and 0 or 1)
