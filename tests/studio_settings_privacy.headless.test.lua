local t = require("TestKit")
local xml = require("ui.xml")
local settings = xml.describeFile("apps/studio/views/sheets/Settings.etlua", {
	keyDraft = "", hasKey = false, modelIdDraft = "openrouter/free", message = "",
	appwriteEndpoint = "https://fra.cloud.appwrite.io/v1", appwriteProject = "",
	appwriteKeyDraft = "", hasAppwrite = false,
}).source
t.expect(settings:find("selected text attachments", 1, true), "Settings discloses attachments sent to the model provider")
t.expect(settings:find("after you press Send", 1, true), "Settings explains that sending is user-initiated")
t.expect(settings:find("Keychain", 1, true), "Settings explains where the credential stays")
os.exit(t.summary() and 0 or 1)
