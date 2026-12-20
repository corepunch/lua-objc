## A lightweight framework

lua-objc is a thin layer: etlua templates and plain Lua over Apple's own
frameworks. It is not a second UI toolkit. Everything below follows from
that, and outranks any feature request that conflicts with it.

- **Apple's frameworks do the work; we do not invent our own.** Scrolling,
  animation, transitions, text, selection, focus, drag and drop, tables and
  window behavior come from AppKit, UIKit and Core Animation as they ship.
  The bridge exposes what exists; it does not reimplement it. If Apple has
  no API for an effect, the answer is to go without the effect, not to
  build an engine for it.
- **Scrolling is the system's.** `NSScrollView` and `UIScrollView` scroll.
  No custom scroll animation, no Lua or timer-driven offsets, no code that
  runs per scroll frame.
- **No animation is better than a wasteful one.** The project once had its
  own motion engine (`src/shared/motion.m`, removed in 7a909a21): it
  snapshotted and diffed whole layout subtrees and started about 35 Core
  Animation animations on every scan tick, on every page, and it fought
  scrolling. Nothing like it comes back. A view may animate itself with a
  system facility (a tour page slides with `CATransition`); nothing animates the view tree, and frequent updates
  (scan progress, streaming text, per-tick refreshes) are never animated.
- **An idle app uses 0% CPU.** Nothing redraws, lays out, polls or ticks
  unless something asked for it: a user action, a completed async result,
  or a controller setting a value. No display links, repeating timers or
  refresh loops behind a page the user is only looking at. A timer or
  display link exists only while the thing it drives is visibly running
  (a game scene, a playing reel) and stops with it.
- **No bindings, no observation, no notifications between models and
  views.** A value reaches the screen in exactly two ways: etlua writes it
  when the template renders (`<%= %>`, `<% for %>`), or a controller sets
  it on a retained view ref when that is truly necessary (a progress bar's
  value during a scan). There is no `attr="{field}"` or `$field` syntax, no
  observable model, no change subscription, no automatic refresh. A table
  `<Column>` takes no child views: its cell is a native kind chosen by key
  attributes that name row fields (`subtitleKey`, `levelKey`, ...).
- **Less machinery beats more.** Before adding a subsystem, a cache, a
  diffing pass, a registry or an abstraction layer, look for the version
  that is a loop in a template or one call on a native view. Delete
  machinery that a simpler design makes unnecessary.
- **No feature is better than a hack.** Widgets that sit side by side are
  independent unless Apple's own control connects them. Do not wire one
  widget's event into another widget's native state from a controller:
  hovering a chart must not select a list row, selecting a row must not
  highlight a chart sector, scrolling one view must not drive another. Such
  glue needs re-entrancy guards (`self.pointing`), framework helpers that
  exist only for it (`Sectors.highlight`, removed), and tests that pin the
  coupling, and it breaks the moment either widget changes. A shared
  selection lives in data: an action changes it and the page renders again.
  If a feature can only be built by reaching into a sibling widget's ref,
  leave the feature out. Dead handlers for views no page renders are deleted
  with the view.
- **Ask "are you sure?" first.** When the user asks for a feature that could
  slow the application down or add a large amount of machinery, stop and ask
  "are you sure?" before building it, naming the cost.
