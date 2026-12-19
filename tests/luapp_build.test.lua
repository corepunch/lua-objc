_G.__headless = true
local t = require("TestKit")

local ok, kind, code = os.execute("python3 -B scripts/ipad/test_luapp_build.py")
t.expect(ok == true and kind == "exit" and code == 0,
	"the Luapp build helper validates ZIP and checked-out project inputs")

os.exit(t.summary() and 0 or 1)
