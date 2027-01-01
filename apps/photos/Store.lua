local Library = require("apps.photos.models.Library")

-- What Diskmap knows while it runs. Everything lasting is in Photos, the
-- similar shots review and the conversion journal.
--
--   session    one row: photo access, the scanned library and what the
--              person has done since launch (models/Session.lua)
return function()
	return {session = {{id = "session", saved = 0, opening = false, library = Library.new()}}}
end
