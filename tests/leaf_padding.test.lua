_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local xml = require("ui.xml")

-- SwiftUI's .padding applies to any view, including leaves that draw edge
-- to edge in their frames. The renderer wraps a padded leaf in a stack.
local root, refs = xml.render([[
<VStack id="root" spacing="0" alignment="leading">
	<Label id="heading" text="Continue Reading" size="22" paddingHorizontal="16" paddingTop="10" />
	<Label id="plain" text="Unpadded" />
	<Label id="hiddenStatus" text="Listening…" paddingHorizontal="20" paddingTop="6" hidden="true" />
	<Label id="wide" text="Fills" paddingHorizontal="12" maxWidth="infinity" />
	<HStack id="stack" paddingHorizontal="8"><Label text="In a stack" /></HStack>
</VStack>]], {}, ns)
root.size = ns.Size(300, 400); root:layout(300)

t.assertEqual(refs.heading.text, "Continue Reading", "the id still names the leaf, not its wrapper")
t.assertEqual(refs.heading.frame.origin.x, 16, "leading padding insets a leaf")
t.expect(refs.heading.superview ~= root and refs.heading.superview.superview == root,
	"a padded leaf is hosted by one wrapping stack")
t.assertEqual(refs.plain.superview, root, "an unpadded leaf is not wrapped")
t.assertEqual(refs.stack.superview, root, "a stack pads its own children and is not wrapped")
t.assertEqual(refs.stack.subviews[1].frame.origin.x, 8, "stack padding is unchanged")
local status = refs.hiddenStatus
local padding = status.superview
local hiddenY = refs.wide.superview.frame.origin.y
t.expect(status.hidden and padding.hidden, "a hidden leaf collapses its vertical padding")
status.hidden = false
root:layout(300)
t.expect(not padding.hidden, "showing the leaf reveals it inside its padding")
t.assertEqual(padding.frame.size.height, status.frame.size.height + 6, "showing the leaf restores its top padding")
t.expect(refs.wide.superview.frame.origin.y ~= hiddenY, "the next sibling moves to make space")
status.hidden = true
root:layout(300)
t.expect(padding.hidden, "hiding the leaf also hides the wrapper")
t.assertEqual(refs.wide.superview.frame.origin.y, hiddenY, "hiding the leaf restores sibling layout")
t.assertEqual(refs.wide.superview.frame.size.width, 300, "maxWidth expands the padded wrapper")
t.assertEqual(refs.wide.frame.size.width, 300 - 24, "the leaf fills the wrapper inside its padding")

os.exit(t.summary() and 0 or 1)
