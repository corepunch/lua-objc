# Reference index

Read only the material needed for the current task:

- [README.md](../../README.md) — commands and task-to-file map
- [ARCHITECTURE.md](../../ARCHITECTURE.md) — runtime layers, state lifetime, layout,
  plugins, and previews
- [docs/agents/application-architecture.md](application-architecture.md) — how an app is
  built: what goes where, with examples; folder structure; sidebar and
  tab-bar shapes
- [docs/agents/layout.md](layout.md) — page width (fill or
  readable), chart sizing, chart colors, how to verify a layout
- [src/README.md](../../src/README.md) — native bridge subsystem and symbol map
- [docs/PROJECT_REFERENCE.md](../PROJECT_REFERENCE.md) — detailed API and
  implementation reference; consult the relevant heading, not the whole file
- [docs/tableview_swiftui.md](../tableview_swiftui.md) — table behavior
- [docs/retained-templates.md](../retained-templates.md) — motion, retained
  template reconciliation and steady live updates
- [docs/reels.md](../reels.md) — making 3-D promo reels with Reel and
  SceneKit: captures, component motion, camera, traps, performance
- [docs/backend.md](../backend.md) — online data in Appwrite (design
  proposal): remote models, the two kinds of account, provisioning
- [docs/assistant.md](../assistant.md) — plain-words requests over typed
  intents: Help search, command palette, on-device model (design proposal)
- [docs/data-driven.md](../data-driven.md) — manifests, pages as requests over
  models, `@name` resources, the model graph
- [docs/components.md](../components.md) — components: new XML tags
  written as etlua templates, the bundled set, resolution
- [docs/scenekit.md](../scenekit.md) — `<SceneView>` 3-D scenes: scene
  records, reconciliation by id, per-frame poses, game architecture
- [lua/game/README.md](../../lua/game/README.md) — the shared game layer (session,
  world, input, stage, loop) that games and Lua Studio's game templates extend
- [assets/kenney/README.md](../../assets/kenney/README.md) — shared 3-D asset kits
  (glTF) and their generated manifests
- [docs/ios.md](../ios.md) — iPhone Simulator host, streamed Lua/assets,
  in-process reload (the host does not quit)
- [docs/research/XCODE_UI_ARCHITECTURE.md](../research/XCODE_UI_ARCHITECTURE.md)
  — research notes; only relevant to Xcode/IDE parity work
- [skills/lua-objc-hig/SKILL.md](../../skills/lua-objc-hig/SKILL.md) — Apple HIG adapted for lua-objc declarative UIs (use for design and review of screens)

Use `rg` before reading a large file. Typical entry points:

```sh
rg -n 'function_name|LuaClassName' src lua tests
rg -n '^### `Widget|WidgetName' docs/PROJECT_REFERENCE.md
```
