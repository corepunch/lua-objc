local t = require("TestKit")
local ns = require("AppKit")
local Mock = require("tests.support.appwrite")
local Account = require("data.appwrite.account")
local Backend = require("data.backend")
local AppleSignIn = require("apps.youtube.services.AppleSignIn")
local mock, secrets = Mock.new(), Mock.secrets()
local account = Account.new(mock.client, secrets)
local backend = Backend.new({client = mock.client, account = account, database = "video-browser"})
backend.started = true
account.user = {id = "guest", anonymous = true}
mock.client.credential = {name = "Cookie", value = "guest-session"}
local function execution(body, status)
	mock.answer({body = {status = "completed", responseStatusCode = status or 200, responseBody = body}})
end
local function challenge()
	execution('{"ok":true,"nonce":"challenge"}')
end
challenge()
AppleSignIn(backend, "terms", function(nonce, done)
	t.assertEqual(nonce, "challenge", "Apple receives the server nonce")
	done(nil, nil)
end)
t.expect(not backend.accountBusy and account.user.anonymous and #mock.sent == 1, "cancel keeps the guest")
local message
backend.changed = function(errorMessage) message = errorMessage end
challenge()
execution('{"error":"An account already uses this email address."}', 409)
AppleSignIn(backend, "terms", function(_, done) done("jwt") end)
t.expect(message and message:find("sign in with your email", 1, true) and account.user.anonymous
	and not backend.accountBusy, "an email conflict explains how to recover and keeps the guest")
challenge()
execution('{"ok":true,"userId":"apple1","secret":"single-use"}')
mock.answer({status = 201, body = {secret = "new-session"}})
mock.answer({body = {["$id"] = "apple1", email = "test@example.org"}})
AppleSignIn(backend, "terms", function(_, done) done("jwt") end)
local payload = ns.json_parse(ns.json_parse(mock.sent[5].body).body)
t.assertEqual(payload.identityToken, "jwt", "the function verifies the Apple identity")
t.assertEqual(payload.agreement, "terms", "the accepted version is sent")
local exchange = mock.sent[6]
t.expect(exchange.url:find("/account/sessions/token$") and not exchange.headers.Cookie, "public token exchange")
t.assertEqual(ns.json_parse(exchange.body).secret, "single-use", "exchange the custom token")
t.assertEqual(secrets.value, "X-Appwrite-Session\nnew-session", "only the session is persisted")
t.expect(not backend.accountBusy and account.user.id == "apple1", "Apple account loaded")

local existing = account.user
local before = secrets.value
local forgotten = false
backend.forgetRows = function() forgotten = true end
challenge()
execution('{"error":"Email mismatch"}', 422)
AppleSignIn(backend, "terms", function(_, done) done("jwt") end, true)
t.expect(message:find("email shown in your profile", 1, true) and not existing.appleLinked and not forgotten,
	"email mismatch keeps the original unlinked account")
challenge()
execution('{"ok":true,"linked":true}')
AppleSignIn(backend, "terms", function(_, done) done("jwt") end, true)
local function action(index) return ns.json_parse(ns.json_parse(mock.sent[index].body).body).action end
t.assertEqual(action(10), "appleLinkChallenge")
t.assertEqual(action(11), "appleLink")
t.expect(account.user == existing and existing.appleLinked and not backend.accountBusy, "link updates the existing account")
t.expect(not forgotten and secrets.value == before and #mock.sent == 11, "no library reset or session exchange")
