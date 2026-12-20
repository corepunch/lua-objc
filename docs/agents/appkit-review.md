# AppKit review

Choose one capture method for the question. Use an existing baseline for comparisons. The commands below are examples.

### Inspect computed AppKit layout

Use the native layout dump whenever a macOS view is clipped, misplaced, or
unexpectedly sized. It launches the app headlessly, forces AppKit and the
lua-objc layout engine to finish layout, writes the hierarchy, and exits:

```sh
make
./lua-objc --dump-layout=/tmp/layout.xml apps/stocks/init.lua
rg -n 'cropped="true"|outsideParent="true"|contentClipped="true"' /tmp/layout.xml

# Repeat at the app's minimum supported content size.
./lua-objc --dump-layout=/tmp/layout-small.xml --width=760 --height=468 \
  apps/stocks/init.lua
```

The XML is generated automatically by Objective-C; application code must not
manually construct a diagnostic tree. Each native view records its class,
`frame` and `window` rectangles (`"x y width height"`; `window` is in
top-left window points), `intrinsic` and `fitting` sizes (`"width height"`),
clipping state, and relevant text. Treemaps list their cells as
`TreemapCell` records.
`NSTableView` nodes additionally record computed column widths and visible cell
text geometry with an explicit `cropped` flag. Inspect the dump before changing
layout values and again afterward so the diagnosis and fix are both evidenced.

### Screenshot verification

Use `--screenshot=<path>` to launch the app, let it settle, capture the window
content, and quit automatically:

```sh
make
./lua-objc --screenshot=/tmp/before.png apps/stocks/init.lua
# make your change
make
./lua-objc --screenshot=/tmp/after.png apps/stocks/init.lua
```

Or with the Makefile shortcut:

```sh
make screenshot ARGS="apps/stocks/init.lua" OUT=/tmp/screenshot.png
```

The flag runs the full app event loop, waits 1.5 s for layout and rendering to
finish, captures the `contentView` of the first window as PNG, and exits with
code 0 on success or 1 on failure. Unlike `--preview`, this exercises the real
window geometry, split-view proportions, toolbar, and all live state. Use it to:

- Verify a UI change before and after without keeping the app open.
- Confirm a specific example renders without visual regressions.
- Capture both light and dark appearances:
  ```sh
  ./lua-objc --screenshot=/tmp/light.png --appearance=light apps/stocks/init.lua
  ./lua-objc --screenshot=/tmp/dark.png  --appearance=dark  apps/stocks/init.lua
  ```
- Capture at a custom content size:
  ```sh
  ./lua-objc --screenshot=/tmp/small.png --width=760 --height=468 apps/stocks/init.lua
  ```

### Window captures for tools

`--capture=<prefix>` writes `<prefix>.png` and `<prefix>.layout.xml` from one
settled moment of the window: the content view at backing scale without the
window shadow, and its layout dump, whose `<Layout scale="2">` gives the
image's pixels per point. A dump rect times `scale` is a pixel rect.

`--capture-plan=<plan.lua>` captures several states in one launch. The plan
returns `function(capture, app)`; `app` is the instance the framework created,
so the plan navigates with the app's own methods, then calls
`capture.appearance("dark")` and `capture.shot(prefix)`. See
`lua/ui/capture.lua`:

```sh
./lua-objc --capture=/tmp/xcode --width=1280 --height=800 apps/diskmap/init.lua --showcase --page=xcode
./lua-objc --capture-plan=plan.lua --width=1280 --height=800 apps/diskmap/init.lua --showcase
```

For UI changes, completion requires actual visual QA:

1. Launch every affected example and inspect a screenshot.
2. Resize substantially smaller and larger.
3. Exercise supported loading, loaded, empty, selected, disabled, error, and
   long-text states.
4. Check native selection, focus, keyboard access, alignment, and truncation.
5. Check light and dark appearances.

Headless tests set `_G.__headless = true`. Add new example entry points to
`tests/examples.test.lua`.
