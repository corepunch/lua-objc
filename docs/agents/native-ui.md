## Non-negotiable product rules

- The goal is complete SwiftUI-style coverage through native AppKit/UIKit
  widgets. Never imitate a native control with text, emoji, hard-coded color,
  or decorative drawing.
- Use system controls, metrics, fonts, semantic colors, SF Symbols, keyboard
  behavior, and accessibility labels.
- The macOS target is macOS 26 and later. Never add legacy, deprecated, or
  compatibility UI implementations, appearance shims, or old-material
  fallbacks. Use current semantic AppKit containers directly. In particular,
  source lists must not insert an `NSVisualEffectMaterialSidebar` wrapper;
  the owning `NSSplitViewItem` sidebar supplies the system appearance.
- Never recreate an existing system control with another control or a custom
  view. Document tabs must use public `NSWindow` tabbing; never imitate them
  with `NSSegmentedControl`, custom drawing, or private Finder classes such as
  `NSTabBar` and `NSTabButton`. AppKit may use private implementation classes
  internally when the public API is invoked.
- Floating panels use an ordinary titled, full-size-content `NSPanel` and let
  AppKit own the frame shape, corners, clipping, and shadow. Do not expose
  per-panel `cornerRadius`, `shadowRadius`, `shadowOpacity`, `shadowOffset`, or
  `shadowInset` APIs in Lua or the native bridge. Do not add custom shadow
  layers or transparent shadow insets unless the user explicitly requests a
  non-native effect.
- **Alignment is exact, never approximate.** In any block of stacked rows
  (a legend, a card's rows, a list of topics, section titles down a page):
  - every leading symbol, dot, spinner and disclosure triangle is centered
    on one vertical line. SF Symbols differ in width, so give the symbol a
    fixed column (`width` on `<SystemImage>`, `indicatorWidth` on
    `<DisclosureGroup>`) taken from one named constant; never rely on
    symbols happening to be the same size;
  - every label starts at one leading edge: the same column and the same
    gap in every row, including rows of a different kind in the same card
    (a warning, a legend row, a summary row);
  - within a row, a symbol, its label, its value and its trailing buttons
    share one center line. Do not top-align siblings of different heights;
    put those that belong on one line in an `alignment="center"` stack;
  - trailing values end at one edge: reserve a fixed column for optional
    trailing buttons so a row without the button does not shift its value.

  Do not use a label's own `systemImage` for rows stacked with other symbol
  rows; its symbol cannot join the column. Verify with `--dump-layout`
  (compare `window` x of symbols and labels) and keep a headless test, as
  `tests/diskmap_alignment.test.lua` does.
- Primary content consumes flexible space. Stacks add sibling spacing, not
  implicit outer margins.
- SwiftUI parity includes implicit sizing: omit dimensions and expansion
  attributes wherever the reference omits them. Fix shared layout defaults
  instead of adding repeated sizing instructions to application templates.
- When XML API design is ambiguous, refer to WPF property and content
  conventions, retaining camelCase names and SwiftUI-style native behavior.
- Let native containers own their geometry. In particular, do not fight
  `NSSplitView` with custom pane frames.
- Use edge-to-edge `plain`/`fullWidth` tables for primary data, `sourceList`
  only for navigation, and `inset` for grouped/settings content.
- A loading table shows its own centered native spinner with `showLoading()`
  and `hideLoading()`; do not simulate latency with sleeps.
- Put window-wide actions in `NSToolbar`; keep row/section actions local.
- New leaf controls fit the eager bridge. State-dependent structural changes
  require retained descriptions/reconciliation, not feature-specific subtree
  mutation hooks. See “Declarative components” in the detailed reference.
