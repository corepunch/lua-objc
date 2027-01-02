# Stocks app example

This is the best current example of the lua-objc story: a real AppKit-style app
that renders instantly from Lua and XML, with no compile cycle between edits and
run.

![Stocks app example](stocks-example.png)

## Why this matters

This project started from a very specific frustration: SwiftUI development often
feels like a slow, fragile loop instead of a fast design tool.

> "Literally every time I make a change the SwiftUI previews break, requires me
to restart, and give unexpected errors..." — Reddit, r/iOSProgramming
>
> "The preview canvas crashes more than it works." — Reddit, r/SwiftUI
>
> "Full app builds take 30+ seconds. That latency kills the feedback loop." —
> Reddit, r/SwiftUI
>
> "In reality, the process would take minutes and simulator often stuck in black
> screen... I can go on and on about how slow SwiftUI preview is." — Reddit,
> r/iOSProgramming

The overall pattern is consistent across the ecosystem: Xcode builds are slow,
SwiftUI previews are unreliable, and the embedded simulator stalls or blacks out
often enough to destroy iteration speed. That is the reason lua-objc exists: to
replace a fragile, compile-heavy feedback loop with immediate Lua execution and a
native runtime that stays fast and predictable.

The idea is simple and powerful:

- edit Lua or etlua templates
- rerun the app immediately
- keep the same app logic while the platform remains native and fast
- target macOS now, then extend the same architecture to iPhone, iPad, and other
  devices without forcing a full compile-run loop
- pair this with AI workflows and voice-driven app building as the next step in
  product creation

This is not a mock. It is a native-feeling AppKit workspace with a sidebar, a
search field, list rows, and detail content rendered through the runtime’s
declarative stack.

## App structure

One app for Mac, iPad and iPhone, with no platform branches in its code:

```text
apps/stocks/
  init.lua               -- entry point, returns the controller class
  Model.lua              -- watchlist, sample quotes, readers of the answers
  services/Market.lua    -- quotes and news requests
  helpers/Format.lua     -- stocks and articles as template data
  Controller.lua         -- renders templates, owns actions
  views/layouts/         -- Window.etlua and Sidebar.etlua
  views/pages/           -- Stock.etlua and News.etlua
  views/components/      -- NewsColumns.etlua
```

## Master and detail

The controller gives the window a sidebar and content. The platform lays them
out: `NSSplitViewController` on the Mac, `UISplitViewController` on iPad, and on
iPhone the sidebar alone, with the chosen page pushed over it.

```lua
function Controller:select(symbol)
	self.selectedSymbol = symbol
	self:showSelected()
	ns.showContent(self.window) -- pushes on iPhone; both are visible elsewhere
end
```

A row's chart and quote are columns of the same `<List>` everywhere:

```xml
<List id="stocks" style="sourceList" header="false" rowHeight="58" onSelect="select">
	<Column id="symbol" subtitleKey="name" weight="semibold" />
	<Column id="chartData" width="68" curveKey="chartData" curveColorKey="changeColor" />
	<Column id="price" width="96" subtitleKey="change" subtitleColorKey="changeColor" />
</List>
```

Pages use `stackedWidth` so the figures and news columns fold on a narrow
UIKit screen.

## A future direction

This architecture is a good base for a broader product vision:

- use AI-assisted generation to compose UIs from intent and context
- use voice input to speak commands, filters, and actions directly into the app
- move toward a no-compile, live-app workflow across devices

The point is not just writing a small app faster. The point is making software
creation feel like designing and talking to the runtime instead of waiting for a
full compile cycle.

## Run it

```sh
make
./lua-objc apps/stocks/init.lua
```

On a simulator, or a connected device with a signing profile:

```sh
make ipad-run APP=stocks IPAD_DEVICE="<iPhone or iPad simulator>"
make iphone APP=stocks
```

Or capture a screenshot:

```sh
make screenshot ARGS="apps/stocks/init.lua" OUT=/tmp/stocks.png
```
