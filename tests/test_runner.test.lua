local t = require("TestKit")
local ok = os.execute("python3 scripts/test_runner_test.py")
t.expect(ok == true or ok == 0, "the bounded test runner preserves failures and cleans up jobs")
os.exit(t.summary() and 0 or 1)
