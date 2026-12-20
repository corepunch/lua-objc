## Code conventions

- Append to Lua sequences with `table.insert(items, value)`, never
  `items[#items + 1] = value`. Preserve single-value semantics when the value
  is a call that can return multiple results: `table.insert(items, (fn()))`.
- New public Lua APIs and properties use camelCase. Preserve documented legacy
  names such as `fetch_json` and `Toggle.is_on` until an intentional migration.
- Repeated template siblings use etlua loops; reusable view structure uses
  etlua partials. Framework-level Lua composition uses `ForEach` and `Group`.
- Use tabs for leading indentation in `.m` and `.lua`.
- Project-owned native folders use at most one shared `.h` for their `.m`
  implementations, not one header per class. Keep implementation-only details
  in `.m`; included bridge fragments need no header unless sharing declarations
  across compilation units. Vendored and generated headers are excluded.
- Visual/layout numeric values must be named constants in the platform root:
  `src/main.m` for AppKit and `src/uikit/bridge.m` for UIKit.
- Group related layout constants into a local table (e.g. `local SEARCH = {
  width = 520, rowHeight = 28 }`) rather than separate `local SCREAMING_SNAKE`
  variables. Prefer flat camelCase keys.
- Comments explain design reasons, edge cases, and existing prior art.
- Keep each app's `init.lua` thin — entry point only. Put UI bricks in
  `views/`, state in `Model.lua`, and wiring in `Controller.lua`.
- Native `.m` sources expose existing Cocoa classes to Lua. New classes are
  implemented in Lua whenever possible; a new visual element composed from
  existing tags is an etlua component (`lua/components/` when the framework
  bundles it). Only reach for `.m` when the
  feature cannot be built in pure Lua (e.g. Canvas requires offscreen
  rendering via `CGImage`).
- Preserve one runtime image per platform. AppKit and UIKit fragments are
  intentionally included by their platform roots to share static bridge state;
  platform-neutral services belong in `src/shared/`.

## Native bridge surfaces

AppKit and UIKit have no XML schemas. Their Lua metatables read and write
Objective-C properties through KVC. Put semantic aliases and framework-owned
state on the exported classes themselves:

- ordinary Cocoa property: no bridge declaration;
- semantic alias: accessor on an exported subclass such as `LuaTextField`;
- property shared by every view: accessor on the `NSView` base extension;
- non-property operation: explicit entry in `src/appkit/bindings.m`;
- module constructor/service: `src/appkit/constructors.m` or its owning native
  subsystem;
- native value structs: explicit userdata in the platform runtime.

Do not add getter/setter wrappers, generated bridge artifacts, or platform XML
metadata layers.
