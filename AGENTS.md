# lua-objc

Keep app changes in Lua and etlua. Fix framework gaps in the owning bridge.
Use native controls and keep idle CPU at zero. Change callers together without
compatibility shims. Ask before adding expensive machinery and explain the cost.

## Work by scope

- For docs or comments, check just the affected links, constraints and diff.
- For code changes, include a fast headless regression. During iteration use
  `make test TEST_FILES=tests/example.test.lua` with the actual test path.
  Run `make test` once for full coverage. It builds its prerequisites.
- Build UIKit for UIKit or shared native changes. Reuse the host and capture
  only the affected UI states. Batch requested comparisons in one launch.
  Skip unrelated simulator, deployment and screenshot workflows.

## On-demand guides

Open only relevant sections. Use the [task map](README.md) or
[reference index](docs/agents/reference-index.md) if the owner is unclear.

- [App structure, MVC, models and etlua](docs/agents/app-rules.md)
- [Coding conventions and native bridge](docs/agents/implementation.md)
- [Runtime, scrolling and animation](docs/agents/runtime.md)
- [Native UI and layout](docs/agents/native-ui.md) and [design skill](skills/lua-objc-hig/SKILL.md) for screen design and review
- [Tests and command examples](docs/agents/testing.md)
- [AppKit layout and captures](docs/agents/appkit-review.md)
- [Simulator](docs/agents/simulator.md) or [physical deployment](docs/agents/device.md)
- [App Store Connect and Apple Developer](docs/agents/apple-distribution.md)
