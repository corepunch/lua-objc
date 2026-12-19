#pragma mark - LuaTableViewSource

@interface LuaTableViewSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSMutableArray *rows;
@property (nonatomic, strong) NSMutableArray *columns;
@property (nonatomic, weak) NSTableView *tableView;
@property (nonatomic, weak) LuaStateOwner *owner;
@property (nonatomic, strong) LuaReg *leadingSwipeReg;
@property (nonatomic, strong) LuaReg *trailingSwipeReg;
@property (nonatomic, copy) NSString *leadingSwipeTitle;
@property (nonatomic, copy) NSString *trailingSwipeTitle;
@property (nonatomic) BOOL leadingSwipeDestructive;
@property (nonatomic) BOOL trailingSwipeDestructive;
// Rows drag as the file at row[dragKey], as Finder items (SwiftUI `.draggable`).
@property (nonatomic, copy) NSString *dragKey;
@property (nonatomic) BOOL retiling;
- (void)updateTableFrame;
- (void)replaceRows:(NSArray *)rows;
- (void)activateSelectedRow:(id)sender;
- (BOOL)invokeSwipeAtRow:(NSInteger)row leading:(BOOL)leading;
@end

@interface LuaTableCellView : NSTableCellView
@property (nonatomic, strong) NSTextField *secondaryTextField;
@property (nonatomic, strong) LuaPathView *curveView;
@property (nonatomic, strong) LuaLevelIndicator *levelIndicator;
@property (nonatomic, strong) NSTextField *valueField;
@property (nonatomic) NSInteger lines;
@property (nonatomic) CGFloat imageWidth;
@property (nonatomic, strong) NSProgressIndicator *loadingIndicator;
@property (nonatomic, strong) NSButton *actionButton;
@property (nonatomic, strong) NSTextField *badgeField;
@property (nonatomic) BOOL iconOnly;
@property (nonatomic) BOOL sizesSidebarSymbol;
- (void)updateSidebarSymbol;
@end

@implementation LuaTableCellView

- (CGFloat)sidebarSymbolPointSize {
	CGFloat pointSize;
	switch (self.rowSizeStyle) {
		case NSTableViewRowSizeStyleSmall: pointSize = kSidebarSmallSymbolPointSize; break;
		case NSTableViewRowSizeStyleLarge: pointSize = kSidebarLargeSymbolPointSize; break;
		default: pointSize = kSidebarMediumSymbolPointSize; break;
	}
	return pointSize;
}

- (void)updateSidebarSymbol {
	self.imageView.symbolConfiguration = self.sizesSidebarSymbol
		? [NSImageSymbolConfiguration configurationWithPointSize:self.sidebarSymbolPointSize
			weight:NSFontWeightRegular] : nil;
	[self setNeedsLayout:YES];
}

- (void)setRowSizeStyle:(NSTableViewRowSizeStyle)rowSizeStyle {
	[super setRowSizeStyle:rowSizeStyle];
	if (self.sizesSidebarSymbol) [self updateSidebarSymbol];
}

/* A level cell is one meter, like Spectrum's Meter or SwiftUI's Gauge: a
 * value (a size such as "52.3 GB") leads and the column text (a share such
 * as "36%") trails on one line above a full-width capacity bar, as a title
 * sits over its subtitle in the name column. A value that is a state rather
 * than a number ("Calculating…", "No access") carries a leading accessory:
 * the spinner while measuring, otherwise the row's symbol, drawn in the
 * spinner's square so every state reads the same way. The share keeps its
 * fitting width; the value truncates first. The bar is always drawn, so a
 * value never floats in an empty cell. */
- (void)layoutLevel {
	NSTextField *text = self.textField;
	NSSize bounds = self.bounds.size;
	CGFloat height = ceil(text.intrinsicContentSize.height);
	CGFloat levelHeight = kTableCellLevelThickness;
	CGFloat left = kTableCellTextLeadingInset;
	CGFloat right = bounds.width - kTableCellTextTrailingInset;
	CGFloat total = height + kTableCellLevelStackSpacing + levelHeight;
	CGFloat barY = floor((bounds.height - total) / 2);
	CGFloat textY = barY + levelHeight + kTableCellLevelStackSpacing;
	_levelIndicator.frame = NSMakeRect(left, barY, MAX(0, right - left), levelHeight);
	BOOL labelled = text.stringValue.length > 0;
	CGFloat shareWidth = labelled ? MIN(ceil(text.fittingSize.width), MAX(0, right - left)) : 0;
	text.frame = NSMakeRect(right - shareWidth, textY, shareWidth, height);
	self.imageView.frame = NSZeroRect;
	if (!_valueField) return;
	CGFloat x = left;
	CGFloat maxX = right - shareWidth - (labelled ? kTableCellLevelGap : 0);
	BOOL spinning = _loadingIndicator && !_loadingIndicator.hidden;
	NSView *accessory = spinning ? _loadingIndicator : (self.imageView.image ? self.imageView : nil);
	if (accessory) {
		CGFloat side = kTableCellLevelAccessorySide;
		accessory.frame = NSMakeRect(x, floor(textY + (height - side) / 2), side, side);
		x += side + kTableCellLoadingGap;
	}
	_valueField.frame = NSMakeRect(x, textY, MAX(0, MIN(ceil(_valueField.fittingSize.width), maxX - x)), height);
}

- (void)layout {
	[super layout];
	if (self.actionButton && !self.actionButton.hidden) {
		CGFloat side = kTableInfoButtonSide;
		self.actionButton.frame = NSMakeRect(
			floor((self.bounds.size.width - side) / 2),
			floor((self.bounds.size.height - side) / 2),
			side, side);
		return;
	}
	NSTextField *text = self.textField;
	if (!text) return;
	if (_curveView && !_curveView.hidden) {
		_curveView.frame = NSInsetRect(
			self.bounds, kTableCellCurveInsetH, kTableCellCurveInsetV);
		return;
	}
	if (_levelIndicator) {
		[self layoutLevel];
		return;
	}
	// A trailing badge (SwiftUI `.badge`) keeps its fitting width; the title
	// truncates before it.
	CGFloat badgeReserve = 0;
	if (_badgeField && _badgeField.stringValue.length > 0 && !_badgeField.hidden) {
		CGFloat badgeWidth = ceil(_badgeField.fittingSize.width);
		CGFloat badgeHeight = ceil(_badgeField.intrinsicContentSize.height);
		_badgeField.frame = NSMakeRect(
			MAX(0, self.bounds.size.width - kTableCellTextTrailingInset - badgeWidth),
			floor((self.bounds.size.height - badgeHeight) / 2), badgeWidth, badgeHeight);
		badgeReserve = badgeWidth + kTableCellBadgeGap;
	}
	NSImageView *image = self.imageView;
	CGFloat imageWidth = image.image ? (_imageWidth > 0 ? _imageWidth : kTableCellImageWidth) : 0;
	if (image.image && self.sizesSidebarSymbol) {
		imageWidth = MIN(self.bounds.size.height, self.sidebarSymbolPointSize + kSidebarSymbolSlotExtra);
	}
	/* SwiftUI's `.labelStyle(.iconOnly)`: the symbol is centred in the
	 * column and the title survives as tooltip and accessibility label. A
	 * trailing column keeps it on the trailing edge, where the other rows'
	 * values end. */
	if (_iconOnly) {
		CGFloat x = text.alignment == NSTextAlignmentRight
			? self.bounds.size.width - kTableCellTextTrailingInset - imageWidth
			: (self.bounds.size.width - imageWidth) / 2;
		image.frame = NSMakeRect(floor(MAX(0, x)),
			floor((self.bounds.size.height - imageWidth) / 2), imageWidth, imageWidth);
		return;
	}
	CGFloat imageGap = imageWidth > 0 ? kTableCellImageTextGap : 0;
	CGFloat textInset = imageWidth > 0 ? kTableCellImageLeadingInset : kTableCellTextLeadingInset;
	CGFloat textX = textInset + imageWidth + imageGap;
	BOOL hasSecondary = _secondaryTextField.stringValue.length > 0;
	CGFloat height = ceil(text.intrinsicContentSize.height);
	/* `lines`: the text wraps onto as many lines as it needs, up to that
	 * many, before it truncates. */
	if (_lines > 1) {
		CGFloat width = MAX(0, self.bounds.size.width - textX - kTableCellTextTrailingInset - badgeReserve);
		height = MIN(self.bounds.size.height, ceil([text.cell
			cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height));
	}
	CGFloat secondaryHeight = hasSecondary
		? ceil(_secondaryTextField.intrinsicContentSize.height) : 0;
	CGFloat totalHeight = height + secondaryHeight
		+ (hasSecondary ? kTableCellLineSpacing : 0);
	CGFloat textY = floor((self.bounds.size.height - totalHeight) / 2)
		+ secondaryHeight + (hasSecondary ? kTableCellLineSpacing : 0);
	text.frame = NSMakeRect(
		textX,
		textY,
		MAX(0, self.bounds.size.width - textX - kTableCellTextTrailingInset - badgeReserve),
		height);
	if (_loadingIndicator && !_loadingIndicator.hidden) {
		[_loadingIndicator sizeToFit];
		CGFloat indicatorWidth = MIN(_loadingIndicator.frame.size.width, MAX(0, self.bounds.size.width - textX));
		CGFloat available = MAX(0, self.bounds.size.width - textX - kTableCellTextTrailingInset - indicatorWidth - kTableCellLoadingGap);
		CGFloat labelWidth = MIN(ceil(text.fittingSize.width), available);
		CGFloat groupWidth = indicatorWidth + kTableCellLoadingGap + labelWidth;
		CGFloat x = textX;
		if (text.alignment == NSTextAlignmentRight) x = MAX(textX, self.bounds.size.width - kTableCellTextTrailingInset - groupWidth);
		else if (text.alignment == NSTextAlignmentCenter) x = MAX(textX, (self.bounds.size.width - groupWidth) / 2);
		_loadingIndicator.frame = NSMakeRect(x, floor((self.bounds.size.height - _loadingIndicator.frame.size.height) / 2), indicatorWidth, _loadingIndicator.frame.size.height);
		text.frame = NSMakeRect(x + indicatorWidth + kTableCellLoadingGap, textY, labelWidth, height);
	}
	if (hasSecondary) {
		_secondaryTextField.frame = NSMakeRect(
			textX,
			floor((self.bounds.size.height - totalHeight) / 2),
			MAX(0, self.bounds.size.width - textX
				- kTableCellTextTrailingInset - badgeReserve),
			secondaryHeight);
	}
	if (image) {
		/* A trailing single-line label keeps its symbol beside the text, as
		 * SwiftUI's Label does, rather than at the far leading edge. */
		CGFloat imageX = textInset;
		if (text.alignment == NSTextAlignmentRight && !hasSecondary && imageWidth > 0) {
			CGFloat textWidth = MIN(ceil(text.fittingSize.width), NSWidth(text.frame));
			imageX = MAX(textInset, NSMaxX(text.frame) - textWidth - kTableCellImageTextGap - imageWidth);
		}
		image.frame = NSMakeRect(
			imageX,
			floor((self.bounds.size.height - imageWidth) / 2),
			imageWidth,
			imageWidth);
	}
}

@end

static NSColor *semantic_color(NSString *name);
static void column_button_invoke(NSScrollView *scroll, NSButton *button) {
	LuaReg *reg = objc_getAssociatedObject(scroll, &kKeys[kTableColumnButtonKey]);
	lua_State *L = lua_reg_live_state(reg);
	if (!scroll || !L || !lua_reg_push(reg)) return;
	push_objc(L, scroll, "nsview");
	lua_pushstring(L, button.identifier.UTF8String ?: "");
	NSDictionary *rowData = objc_getAssociatedObject(button, &kKeys[kButtonContentKey]);
	lua_newtable(L);
	if ([rowData isKindOfClass:[NSDictionary class]]) {
		for (NSString *key in rowData) {
			push_objc_value(L, rowData[key]);
			lua_setfield(L, -2, key.UTF8String);
		}
	}
	lua_objc_pcall(L, 3, 0, "table column button");
}

/* Row menus are one Lua description shared by the table's contextual menu and
 * an optional per-row "More" button, like SwiftUI's `.contextMenu` beside a
 * `Menu` inside the row. The builder runs each time AppKit opens the menu, so
 * items always describe the row's current state. The item vocabulary is the
 * one `contextMenu` uses; it is defined with that builder in workspace.m. */
static void lua_menu_fill_from_stack(lua_State *L, NSMenu *menu);
static void table_row_menu_fill(NSScrollView *scroll, NSMenu *menu, NSInteger row) {
	[menu removeAllItems];
	LuaTableViewSource *source = objc_getAssociatedObject(scroll, &kKeys[kTableSourceKey]);
	LuaReg *reg = objc_getAssociatedObject(scroll, &kKeys[kTableRowMenuKey]);
	lua_State *L = lua_reg_live_state(reg);
	if (!source || !L || row < 0 || row >= (NSInteger)source.rows.count || !lua_reg_push(reg)) return;
	push_objc(L, scroll, "nsview");
	lua_pushinteger(L, (lua_Integer)row);
	lua_newtable(L);
	NSDictionary *rowData = source.rows[row];
	for (NSString *key in rowData) {
		push_objc_value(L, rowData[key]);
		lua_setfield(L, -2, key.UTF8String);
	}
	if (lua_objc_pcall(L, 3, 1, "table row menu") != LUA_OK) return;
	lua_menu_fill_from_stack(L, menu);
}

@interface LuaTableRowMenuDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, weak) NSScrollView *scroll;
@end
@implementation LuaTableRowMenuDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu {
	NSTableView *table = (NSTableView *)self.scroll.documentView;
	table_row_menu_fill(self.scroll, menu, table.clickedRow);
}
@end

/* info.circle already draws the ring Settings uses, so the cell button stays
 * borderless. An extra circular bezel would put a second ring around it. */
@interface LuaColumnButtonTarget : NSObject
+ (instancetype)shared;
- (void)pressed:(NSButton *)sender;
@end
@implementation LuaColumnButtonTarget
+ (instancetype)shared {
	static LuaColumnButtonTarget *instance = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ instance = [[self alloc] init]; });
	return instance;
}
- (void)pressed:(NSButton *)sender {
	NSView *view = sender;
	while (view && ![view isKindOfClass:[NSTableView class]]) view = view.superview;
	if (!view) return;
	column_button_invoke(((NSTableView *)view).enclosingScrollView, sender);
}
/* A menu button opens the row menu directly below itself, the way a
 * borderless `ellipsis.circle` pull-down does in Finder and Mail rows. */
- (void)pressedMenu:(NSButton *)sender {
	NSView *view = sender;
	while (view && ![view isKindOfClass:[NSTableView class]]) view = view.superview;
	if (!view) return;
	NSMenu *menu = [[NSMenu alloc] init];
	menu.autoenablesItems = NO;
	table_row_menu_fill(((NSTableView *)view).enclosingScrollView, menu, sender.tag);
	if (menu.numberOfItems == 0) return;
	[menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + kTableRowMenuOffset) inView:sender];
}
@end

// Shared symbol presentation for standalone images and reusable data cells.
@interface LuaSymbolImageView : NSImageView
@property(nonatomic) CGFloat symbolSize;
@property(nonatomic, copy) NSString *badgeColorName;
@property(nonatomic, copy) NSString *appBundleId;
@property(nonatomic) BOOL resolvedAppIcon;
@property(nonatomic, strong) NSColor *symbolTintColor;
@property(nonatomic, strong) NSImage *symbolImage;
// The SF Symbol shown, at `symbolSize` and `symbolWeight`; empty is no symbol.
@property(nonatomic, copy) NSString *symbolName;
@property(nonatomic) NSFontWeight symbolWeight;
@end
@implementation LuaSymbolImageView
- (void)setSymbolName:(NSString *)name {
	_symbolName = [name copy];
	NSImage *image = name.length ? [NSImage imageWithSystemSymbolName:name
		accessibilityDescription:self.accessibilityLabel] : nil;
	if (image && _symbolSize > 0)
		image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration
			configurationWithPointSize:_symbolSize weight:_symbolWeight]];
	self.image = image;
	[self invalidateIntrinsicContentSize];
}
- (void)setImage:(NSImage *)image {
	_symbolImage = image;
	[super setImage:image];
}
- (NSSize)intrinsicContentSize {
	if ((_badgeColorName.length || _resolvedAppIcon) && _symbolSize > 0) return NSMakeSize(_symbolSize, _symbolSize);
	/* NSImageView sizes a symbol by its alignment rectangle, which for SF
	 * Symbols is only about the cap height; a square glyph then scales down
	 * into a short frame. SwiftUI's Image(systemName:) takes the whole
	 * glyph, so its image size is the view's size. */
	if (_symbolImage && _symbolSize > 0) return _symbolImage.size;
	return [super intrinsicContentSize];
}
- (void)setBadgeColorName:(NSString *)value {
	if (![self.contentTintColor isEqual:NSColor.whiteColor]) _symbolTintColor = self.contentTintColor;
	_badgeColorName = [value copy];
	self.contentTintColor = value.length ? NSColor.whiteColor : _symbolTintColor;
	[self invalidateIntrinsicContentSize];
	[self setNeedsDisplay:YES];
}
- (void)setAppBundleId:(NSString *)value {
	_appBundleId = [value copy];
	NSURL *url = value.length ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:value] : nil;
	_resolvedAppIcon = url != nil;
	[self invalidateIntrinsicContentSize];
	if (url) {
		[super setImage:[NSWorkspace.sharedWorkspace iconForFile:url.path]];
		self.contentTintColor = nil;
	} else {
		[super setImage:_symbolImage];
		self.contentTintColor = _badgeColorName.length ? NSColor.whiteColor : _symbolTintColor;
	}
	[self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
	if (_resolvedAppIcon && self.image) {
		// The squircle sits inside the icon canvas. Scale it up and clip to the
		// badge shape so installed apps match the symbol badges beside them.
		CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * kIconBadgeCornerFraction;
		NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:radius yRadius:radius];
		[NSGraphicsContext saveGraphicsState];
		[clip addClip];
		CGFloat scale = 1.0 / kAppIconArtworkFraction;
		NSRect destination = self.bounds;
		destination.size.width *= scale;
		destination.size.height *= scale;
		destination.origin.x -= (destination.size.width - self.bounds.size.width) / 2.0;
		destination.origin.y -= (destination.size.height - self.bounds.size.height) / 2.0;
		[self.image drawInRect:destination fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
		[NSGraphicsContext restoreGraphicsState];
		return;
	}
	BOOL badge = _badgeColorName.length && !_resolvedAppIcon && self.image;
	if (!badge) { [super drawRect:dirtyRect]; return; }
	[semantic_color(_badgeColorName) setFill];
	CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * kIconBadgeCornerFraction;
	[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:radius yRadius:radius] fill];
	[NSGraphicsContext saveGraphicsState];
	NSAffineTransform *transform = [NSAffineTransform transform];
	[transform translateXBy:NSMidX(self.bounds) yBy:NSMidY(self.bounds)];
	[transform scaleBy:kIconBadgeSymbolScale];
	[transform translateXBy:-NSMidX(self.bounds) yBy:-NSMidY(self.bounds)];
	[transform concat];
	[super drawRect:self.bounds];
	[NSGraphicsContext restoreGraphicsState];
}
@end

static void table_update_curve(
	LuaPathView *curve, NSArray *values, NSColor *color) {
	if (!curve) return;
	[curve.path removeAllPoints];
	curve.hidden = values.count < 2;
	if (curve.hidden) return;
	double minimum = [values.firstObject doubleValue];
	double maximum = minimum;
	for (id value in values) {
		double number = [value doubleValue];
		minimum = MIN(minimum, number);
		maximum = MAX(maximum, number);
	}
	double range = maximum - minimum;
	if (range == 0) range = 1;
	for (NSUInteger index = 0; index < values.count; index++) {
		CGFloat x = kTableCellCurvePathWidth * index / MAX(1, values.count - 1);
		CGFloat y = kTableCellCurvePathHeight
			* (1 - ([values[index] doubleValue] - minimum) / range);
		if (index == 0) [curve.path moveToPoint:NSMakePoint(x, y)];
		else [curve.path lineToPoint:NSMakePoint(x, y)];
	}
	curve.pathSize = NSMakeSize(
		kTableCellCurvePathWidth, kTableCellCurvePathHeight);
	curve.strokeColor = color;
	curve.lineWidth = kTableCellCurveLineWidth;
	curve.scalesToFit = YES;
	[curve setNeedsDisplay:YES];
}

static NSView *table_cell_view(NSTableView *tableView, NSTableColumn *column, NSDictionary *rowData, id owner, NSInteger rowIndex) {

	NSString *colId = column.identifier;
	id value = rowData[colId];
	NSString *text = value ? [value description] : @"";
	NSDictionary *cellSpec = objc_getAssociatedObject(
		column, &kKeys[kColumnCellKey]);
	if (cellSpec[@"curve"]) text = @"";

	NSString *reuseId = [@"cell-" stringByAppendingString:column.identifier];
	LuaTableCellView *cell = (LuaTableCellView *)[tableView
		makeViewWithIdentifier:reuseId owner:owner];
	if (!cell) {
		cell = [[LuaTableCellView alloc] initWithFrame:
			NSMakeRect(0, 0, column.width, tableView.rowHeight)];
		cell.identifier = reuseId;

		NSTextField *tf = [NSTextField labelWithString:@""];
		tf.bezeled = NO;
		tf.drawsBackground = NO;
		tf.editable = NO;
		tf.selectable = NO;
		tf.lineBreakMode = NSLineBreakByTruncatingTail;
		cell.lines = [cellSpec[@"lines"] integerValue];
		if (cell.lines > 1) {
			tf.maximumNumberOfLines = cell.lines;
			tf.lineBreakMode = NSLineBreakByWordWrapping;
			tf.cell.truncatesLastVisibleLine = YES;
		}

		[cell addSubview:tf];
		cell.textField = tf;

		if (cellSpec[@"secondary"]) {
			NSTextField *secondary = [NSTextField labelWithString:@""];
			secondary.font = [NSFont
				systemFontOfSize:kTableCellSecondaryFontSize];
			secondary.textColor = NSColor.secondaryLabelColor;
			secondary.lineBreakMode = NSLineBreakByTruncatingTail;
			[cell addSubview:secondary];
			cell.secondaryTextField = secondary;
		}

		// Table delegates own cell content; a row-bound native indicator must be
		// configured here so reuse clears animation along with the text.
		if (cellSpec[@"loading"]) {
			NSProgressIndicator *indicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
			indicator.style = NSProgressIndicatorStyleSpinning;
			indicator.controlSize = NSControlSizeSmall;
			indicator.indeterminate = YES;
			indicator.displayedWhenStopped = NO;
			[indicator sizeToFit];
			[cell addSubview:indicator];
			cell.loadingIndicator = indicator;
		}
		// Reusable native table cells own their embedded Cocoa controls.
		if (cellSpec[@"level"]) {
			LuaLevelIndicator *level = [[LuaLevelIndicator alloc] initWithFrame:NSZeroRect];
			level.thickness = kTableCellLevelThickness;
			[cell addSubview:level];
			cell.levelIndicator = level;
			if (cellSpec[@"value"]) {
				NSTextField *value = [NSTextField labelWithString:@""];
				value.lineBreakMode = NSLineBreakByTruncatingTail;
				[cell addSubview:value];
				cell.valueField = value;
			}
		}
		if (cellSpec[@"curve"]) {
			LuaPathView *curve = [[LuaPathView alloc]
				initWithFrame:NSZeroRect];
			curve.hidden = YES;
			[cell addSubview:curve];
			cell.curveView = curve;
		}

		if (cellSpec[@"badge"]) {
			NSTextField *badge = [NSTextField labelWithString:@""];
			badge.font = [NSFont monospacedDigitSystemFontOfSize:kTableCellSecondaryFontSize
				weight:NSFontWeightRegular];
			badge.textColor = NSColor.secondaryLabelColor;
			badge.alignment = NSTextAlignmentRight;
			[cell addSubview:badge];
			cell.badgeField = badge;
		}

		NSImageView *imageView = [[LuaSymbolImageView alloc] initWithFrame:NSZeroRect];
		imageView.imageScaling = NSImageScaleProportionallyDown;
		imageView.contentTintColor = NSColor.secondaryLabelColor;
		[cell addSubview:imageView];
		cell.imageView = imageView;

		NSString *buttonSymbol = cellSpec[@"button"];
		if (buttonSymbol.length > 0) {
			NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, kTableInfoButtonSide, kTableInfoButtonSide)];
			NSImage *image = [NSImage imageWithSystemSymbolName:buttonSymbol accessibilityDescription:@"Info"];
			NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration configurationWithPointSize:kTableInfoButtonPointSize weight:NSFontWeightRegular];
			button.image = [image imageWithSymbolConfiguration:configuration];
			button.imagePosition = NSImageOnly;
			button.bordered = NO;
			button.title = @"";
			button.identifier = colId;
			button.contentTintColor = NSColor.secondaryLabelColor;
			BOOL opensMenu = [cellSpec[@"buttonMenu"] boolValue];
			button.accessibilityLabel = opensMenu ? @"More" : @"Info";
			button.toolTip = opensMenu ? @"More" : nil;
			button.target = [LuaColumnButtonTarget shared];
			button.action = opensMenu ? @selector(pressedMenu:) : @selector(pressed:);
			[cell addSubview:button];
			cell.actionButton = button;
		}
	}
	cell.imageWidth = [cellSpec[@"imageSize"] doubleValue];
	if (cell.actionButton) {
		NSString *symbolKey = cellSpec[@"image"];
		NSString *symbol = symbolKey ? rowData[symbolKey] : nil;
		if (![symbol isKindOfClass:NSString.class] || !symbol.length) symbol = cellSpec[@"button"];
		NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration configurationWithPointSize:kTableInfoButtonPointSize weight:NSFontWeightRegular];
		cell.actionButton.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:configuration];
		NSString *helpKey = cellSpec[@"help"];
		NSString *help = helpKey ? rowData[helpKey] : nil;
		BOOL opensMenu = [cellSpec[@"buttonMenu"] boolValue];
		NSString *label = [help isKindOfClass:NSString.class] && help.length ? help : opensMenu ? @"More" : @"Info";
		cell.actionButton.accessibilityLabel = label;
		cell.actionButton.toolTip = label;
		NSString *enabledKey = cellSpec[@"enabled"];
		cell.actionButton.enabled = !enabledKey || [rowData[enabledKey] boolValue];
		NSString *visibleKey = cellSpec[@"visible"];
		id visible = visibleKey ? rowData[visibleKey] : nil;
		BOOL showButton = !visibleKey || ([visible respondsToSelector:@selector(boolValue)] && [visible boolValue]);
		cell.actionButton.tag = rowIndex;
		cell.actionButton.hidden = !showButton;
		objc_setAssociatedObject(cell.actionButton, &kKeys[kButtonContentKey], rowData, OBJC_ASSOCIATION_RETAIN);
		cell.textField.hidden = YES;
		cell.imageView.hidden = YES;
		cell.secondaryTextField.hidden = YES;
		[cell setNeedsLayout:YES];
		return cell;
	}
	cell.iconOnly = [cellSpec[@"labelStyle"] isEqual:@"iconOnly"];
	cell.textField.hidden = cell.iconOnly;
	cell.imageView.hidden = NO;
	cell.textField.stringValue = text;
	NSString *badgeKey = cellSpec[@"badge"];
	id badgeValue = badgeKey ? rowData[badgeKey] : nil;
	cell.badgeField.stringValue = badgeValue ? [badgeValue description] : @"";
	/* `helpKey` is SwiftUI's `.help`: a per-row tooltip that explains a
	 * value, such as why a size is only a lower bound. */
	NSString *helpKey = cellSpec[@"help"];
	id help = helpKey ? rowData[helpKey] : nil;
	NSString *helpText = [help isKindOfClass:NSString.class] && [help length] ? help : nil;
	cell.toolTip = helpText;
	cell.imageView.toolTip = helpText ?: (cell.iconOnly && text.length ? text : nil);
	NSString *secondaryKey = cellSpec[@"secondary"];
	id secondaryValue = secondaryKey ? rowData[secondaryKey] : nil;
	cell.secondaryTextField.stringValue = secondaryValue
		? [secondaryValue description] : @"";
	BOOL semibold = [cellSpec[@"weight"] isEqual:@"semibold"];
	BOOL small = [cellSpec[@"controlSize"] isEqual:@"small"];
	cell.textField.font = [NSFont systemFontOfSize:small ? NSFont.smallSystemFontSize : NSFont.systemFontSize
		weight:semibold ? NSFontWeightSemibold : NSFontWeightRegular];
	NSString *primaryColorKey = cellSpec[@"color"];
	NSString *primaryColor = primaryColorKey
		? [rowData[primaryColorKey] description] : nil;
	cell.textField.textColor = primaryColor
		? semantic_color(primaryColor) : NSColor.labelColor;
	NSString *valueKey = cellSpec[@"value"];
	id valueText = valueKey ? rowData[valueKey] : nil;
	cell.valueField.stringValue = valueText ? [valueText description] : @"";
	cell.valueField.font = cell.textField.font;
	cell.valueField.textColor = NSColor.labelColor;
	/* In a meter the share reads second to the value it is a share of. */
	if (cell.levelIndicator) cell.textField.textColor = NSColor.secondaryLabelColor;
	// The spinner belongs to the value when the cell has one.
	NSTextField *measured = cell.valueField ?: cell.textField;
	NSString *loadingKey = cellSpec[@"loading"];
	BOOL loading = loadingKey && [rowData[loadingKey] respondsToSelector:@selector(boolValue)] && [rowData[loadingKey] boolValue];
	cell.loadingIndicator.hidden = !loading;
	if (loading) {
		[cell.loadingIndicator startAnimation:nil];
		measured.textColor = NSColor.secondaryLabelColor;
	} else [cell.loadingIndicator stopAnimation:nil];
	NSString *secondaryColorKey = cellSpec[@"secondaryColor"];
	NSString *secondaryColor = secondaryColorKey
		? [rowData[secondaryColorKey] description] : nil;
	cell.secondaryTextField.textColor = secondaryColor
		? semantic_color(secondaryColor) : NSColor.secondaryLabelColor;
	NSString *curveKey = cellSpec[@"curve"];
	NSArray *curveValues = [rowData[curveKey] isKindOfClass:NSArray.class]
		? rowData[curveKey] : nil;
	NSString *curveColorKey = cellSpec[@"curveColor"];
	NSString *curveColor = curveColorKey
		? [rowData[curveColorKey] description] : nil;
	table_update_curve(cell.curveView, curveValues,
		semantic_color(curveColor));
	// Row-bound symbols let a native source list distinguish navigation destinations.
	NSString *levelKey = cellSpec[@"level"];
	id levelValue = levelKey ? rowData[levelKey] : nil;
	cell.levelIndicator.doubleValue = [levelValue respondsToSelector:@selector(doubleValue)] ? [levelValue doubleValue] : 0;
	/* An unmeasured row keeps an empty, disabled bar under its state. */
	cell.levelIndicator.enabled = levelValue != nil;
	NSString *levelColorKey = cellSpec[@"levelColor"];
	id levelColor = levelColorKey ? rowData[levelColorKey] : nil;
	/* A row without a colour takes the accent colour, as a Gauge without a tint does. */
	cell.levelIndicator.fillColor = levelColor ? semantic_color([levelColor description]) : NSColor.controlAccentColor;
	NSMutableArray *levelParts = [NSMutableArray array];
	if (cell.valueField.stringValue.length) [levelParts addObject:cell.valueField.stringValue];
	if (text.length) [levelParts addObject:text];
	NSString *levelLabel = [levelParts componentsJoinedByString:@", "];
	/* The column names what the meter measures, as it names any other cell. */
	cell.levelIndicator.accessibilityLabel = column.title.length
		? [NSString stringWithFormat:@"%@: %@", column.title, levelLabel] : levelLabel;
	[cell.levelIndicator setNeedsDisplay:YES];
	NSString *imageColorKey = cellSpec[@"imageColor"];
	cell.imageView.contentTintColor = imageColorKey ? semantic_color(rowData[imageColorKey]) : NSColor.secondaryLabelColor;
	// A meter's state symbol and its word share one colour.
	if (cell.valueField && imageColorKey && rowData[imageColorKey]) cell.valueField.textColor = cell.imageView.contentTintColor;
	NSString *imageKey = cellSpec[@"image"];
	NSString *symbolName = imageKey && [rowData[imageKey] isKindOfClass:NSString.class]
		? rowData[imageKey] : objc_getAssociatedObject(column, &kKeys[kColumnSystemImageKey]);
	NSString *fileKey = cellSpec[@"fileIcon"];
	NSString *filePath = fileKey && [rowData[fileKey] isKindOfClass:NSString.class] ? rowData[fileKey] : nil;
	cell.sizesSidebarSymbol = symbolName.length > 0 && cell.imageWidth == 0
		&& tableView.effectiveStyle == NSTableViewStyleSourceList
		&& tableView.rowSizeStyle != NSTableViewRowSizeStyleCustom;
	// AppKit's unconfigured symbol canvas is smaller than the sidebar slot;
	// allow it to grow as well as shrink when the user's row size changes.
	cell.imageView.imageScaling = cell.sizesSidebarSymbol ? NSImageScaleProportionallyUpOrDown : NSImageScaleProportionallyDown;
	if (symbolName.length > 0) {
		NSImage *image = [NSImage imageWithSystemSymbolName:symbolName
			accessibilityDescription:text];
		NSImageSymbolConfiguration *configuration =
		[NSImageSymbolConfiguration configurationWithPointSize:(cell.imageWidth > 0 ? cell.imageWidth - 3 : kTableCellSymbolPointSize)
													 weight:NSFontWeightRegular];
		cell.imageView.image = cell.sizesSidebarSymbol ? image : [image imageWithSymbolConfiguration:configuration];
		cell.imageView.accessibilityLabel = cell.iconOnly ? text : helpText;
	} else {
		cell.imageView.image = nil;
	}
	if (cell.sizesSidebarSymbol) cell.rowSizeStyle = tableView.effectiveRowSizeStyle;
	else cell.imageView.symbolConfiguration = nil;
	LuaSymbolImageView *symbolView = (LuaSymbolImageView *)cell.imageView;
	symbolView.badgeColorName = cellSpec[@"badgeColor"] ? rowData[cellSpec[@"badgeColor"]] : nil;
	symbolView.appBundleId = cellSpec[@"appIcon"] ? rowData[cellSpec[@"appIcon"]] : nil;
	/* A file's icon is its type's icon, named by the path's extension. Cells
	 * are made on the main thread while a table scrolls, so they never touch
	 * the disk: rows describe files a scan has already measured, and an app's
	 * own artwork comes from its bundle identifier above. A file of no known
	 * type would get Finder's blank document, which says less than the row's
	 * own symbol; such a row keeps its symbol. Unknown types are dynamic, or
	 * plain data, and folders have no extension. */
	UTType *fileType = filePath.length && !symbolView.resolvedAppIcon && filePath.pathExtension.length
		? [UTType typeWithFilenameExtension:filePath.pathExtension] : nil;
	if (fileType && !fileType.isDynamic && ![fileType isEqual:UTTypeData] && ![fileType isEqual:UTTypeItem]) {
		symbolView.image = [NSWorkspace.sharedWorkspace iconForContentType:fileType];
		symbolView.resolvedAppIcon = YES;
		symbolView.contentTintColor = nil;
	}
	NSNumber *alignment = objc_getAssociatedObject(column, &kKeys[kColumnAlignmentKey]);
	cell.textField.alignment = alignment
		? (NSTextAlignment)alignment.integerValue : NSTextAlignmentLeft;
	cell.secondaryTextField.alignment = cell.textField.alignment;
	[cell setNeedsLayout:YES];
	return cell;
}


/* A view-based table's horizontal grid is drawn by each row view, the last
 * one included, so a list sized to its rows ends with a rule on its bottom
 * edge. SwiftUI's List separates rows only; the enclosing container already
 * bounds the last row. */
@interface LuaTableRowView : NSTableRowView
@end

@implementation LuaTableRowView
- (BOOL)drawsSeparator {
	NSTableView *table = (NSTableView *)self.superview;
	if (![table isKindOfClass:NSTableView.class]) return YES;
	return (table.gridStyleMask & NSTableViewSolidHorizontalGridLineMask)
		&& [table rowForView:self] != table.numberOfRows - 1;
}
- (void)drawSeparatorInRect:(NSRect)dirtyRect {
	if (self.drawsSeparator) [super drawSeparatorInRect:dirtyRect];
}
@end

/* Which row is last changes as rows arrive and leave; redraw the visible
 * rows so the previous last row regains its rule and the new one drops it. */
static void table_refresh_trailing_separator(NSTableView *table) {
	if (!(table.gridStyleMask & NSTableViewSolidHorizontalGridLineMask)) return;
	[table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *rowView, NSInteger row) {
		rowView.needsDisplay = YES;
	}];
}

/* A fixed column's declared width. The column's own width is only what
 * the last layout gave it: a narrow first layout shrinks it, and the
 * declared width must survive that to come back in a wider viewport. */
static CGFloat lua_objc_declared_column_width(NSTableColumn *col) {
	NSNumber *width = objc_getAssociatedObject(col, &kKeys[kColumnWidthKey]);
	return width ? width.doubleValue : col.width;
}

/* Gives each fixed column its declared width and the flexible ones
 * `remaining` by weight. When the columns do not fit (`remaining` <= 0),
 * flexible columns take their minimum and every fixed column gives up the
 * same share of its slack above its minimum, only as much as `available`
 * requires; returns the width the columns then need. */
static CGFloat lua_objc_size_columns(NSArray<NSTableColumn *> *columns,
	CGFloat available) {
	CGFloat fixedDesired = 0, fixedMin = 0, flexMin = 0, flexWeight = 0;
	for (NSTableColumn *col in columns) {
		NSNumber *flexN = objc_getAssociatedObject(col, &kKeys[kColumnFlexKey]);
		CGFloat flex = flexN ? flexN.doubleValue : 0;
		if (flex > 0) {
			flexWeight += flex;
			flexMin += col.minWidth;
		} else {
			fixedDesired += MAX(col.minWidth, lua_objc_declared_column_width(col));
			fixedMin += col.minWidth;
		}
	}
	CGFloat remaining = available - fixedDesired;
	CGFloat keep = 1;
	if (remaining <= 0 || remaining < flexMin) {
		CGFloat slack = fixedDesired - fixedMin;
		keep = slack > 0 ? MAX(0, MIN(1, (available - flexMin - fixedMin) / slack)) : 0;
	}
	CGFloat total = 0;
	for (NSTableColumn *col in columns) {
		NSNumber *flexN = objc_getAssociatedObject(col, &kKeys[kColumnFlexKey]);
		CGFloat flex = flexN ? flexN.doubleValue : 0;
		if (flex > 0) {
			col.width = keep < 1 || remaining < flexMin ? col.minWidth
				: MAX(col.minWidth, remaining * flex / flexWeight);
		} else {
			CGFloat declared = MAX(col.minWidth, lua_objc_declared_column_width(col));
			col.width = col.minWidth + (declared - col.minWidth) * keep;
		}
		total += col.width;
	}
	return total;
}

@implementation LuaTableViewSource

- (instancetype)initWithTableView:(NSTableView *)tv columns:(NSArray *)cols {
	self = [super init];
	if (self) {
		_tableView = tv;
		_columns = [cols mutableCopy];
		_rows = [NSMutableArray array];
		tv.dataSource = self;
		tv.delegate = self;
	}
	return self;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
	return [LuaTableRowView new];
}

- (void)tableView:(NSTableView *)tableView didAddRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
	table_refresh_trailing_separator(tableView);
}

- (void)tableView:(NSTableView *)tableView didRemoveRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
	table_refresh_trailing_separator(tableView);
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
	return (NSInteger)_rows.count;
}

- (BOOL)invokeSwipeAtRow:(NSInteger)row leading:(BOOL)leading {
	if (row < 0 || row >= (NSInteger)_rows.count) return NO;
	LuaReg *reg = leading ? self.leadingSwipeReg : self.trailingSwipeReg;
	lua_State *callL = lua_reg_live_state(reg);
	if (!callL || !lua_reg_push(reg)) return NO;
	push_objc(callL, self.tableView.enclosingScrollView, "nsview");
	lua_pushinteger(callL, (lua_Integer)row + 1);
	lua_newtable(callL);
	NSDictionary *rowData = self.rows[(NSUInteger)row];
	for (NSString *key in rowData) {
		push_objc_value(callL, rowData[key]);
		lua_setfield(callL, -2, key.UTF8String);
	}
	return lua_objc_pcall(callL, 3, 0, "table row swipe") == LUA_OK;
}

- (NSArray<NSTableViewRowAction *> *)tableView:(NSTableView *)tableView
		rowActionsForRow:(NSInteger)row edge:(NSTableRowActionEdge)edge {
	if (row < 0 || row >= (NSInteger)_rows.count) return @[];
	BOOL leading = edge == NSTableRowActionEdgeLeading;
	LuaReg *reg = leading ? self.leadingSwipeReg : self.trailingSwipeReg;
	if (!lua_reg_live_state(reg)) return @[];
	NSString *title = leading ? self.leadingSwipeTitle : self.trailingSwipeTitle;
	BOOL destructive = leading ? self.leadingSwipeDestructive : self.trailingSwipeDestructive;
	NSTableViewRowAction *action = [NSTableViewRowAction rowActionWithStyle:
		(destructive ? NSTableViewRowActionStyleDestructive : NSTableViewRowActionStyleRegular)
		title:title ?: @"Action" handler:^(NSTableViewRowAction *selected, NSInteger index) {
		(void)selected;
		[self invokeSwipeAtRow:index leading:leading];
	}];
	return @[action];
}

/* A reorderable list drags its row index within itself; a list with a
 * dragKey drags the row's file to anywhere that takes files. */
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
	if (row < 0 || row >= (NSInteger)_rows.count) return nil;
	LuaReg *reg = objc_getAssociatedObject(tableView.enclosingScrollView, &kKeys[kTableMoveKey]);
	if (lua_reg_live_state(reg)) {
		NSPasteboardItem *item = [NSPasteboardItem new];
		[item setString:[NSString stringWithFormat:@"%ld", (long)row] forType:NSPasteboardTypeString];
		return item;
	}
	NSDictionary *data = [_rows[(NSUInteger)row] isKindOfClass:NSDictionary.class] ? _rows[(NSUInteger)row] : nil;
	NSString *path = self.dragKey ? data[self.dragKey] : nil;
	return [path isKindOfClass:NSString.class] && path.length ? [NSURL fileURLWithPath:path] : nil;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info
		 proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation {
	if (operation != NSTableViewDropAbove || row < 0 || row > (NSInteger)_rows.count)
		return NSDragOperationNone;
	if (info.draggingSource != tableView) return NSDragOperationNone;
	NSString *source = [info.draggingPasteboard stringForType:NSPasteboardTypeString];
	NSInteger from = source.integerValue;
	if (!source || from < 0 || from >= (NSInteger)_rows.count) return NSDragOperationNone;
	return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info
				row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation {
	if (info.draggingSource != tableView) return NO;
	NSString *source = [info.draggingPasteboard stringForType:NSPasteboardTypeString];
	NSInteger from = source.integerValue;
	if (operation != NSTableViewDropAbove || from < 0 || from >= (NSInteger)_rows.count
		|| row < 0 || row > (NSInteger)_rows.count) return NO;
	NSInteger to = row > from ? row - 1 : row;
	if (from == to) return NO;
	id moved = _rows[(NSUInteger)from];
	[_rows removeObjectAtIndex:(NSUInteger)from];
	[_rows insertObject:moved atIndex:(NSUInteger)to];
	[tableView moveRowAtIndex:from toIndex:to];
	[self updateTableFrame];

	NSScrollView *scroll = tableView.enclosingScrollView;
	LuaReg *reg = objc_getAssociatedObject(scroll, &kKeys[kTableMoveKey]);
	lua_State *callL = lua_reg_live_state(reg);
	if (callL && lua_reg_push(reg)) {
		push_objc(callL, scroll, "nsview");
		lua_pushinteger(callL, (lua_Integer)from + 1);
		lua_pushinteger(callL, (lua_Integer)to + 1);
		lua_objc_pcall(callL, 3, 0, "table row move");
	}
	return YES;
}

- (CGFloat)horizontalCellOverhead {
	/*
	 * Native table styles apply row-cell insets, and NSTableView places
	 * inter-column spacing outside the declared widths.
	 * Measure both from AppKit's actual last-cell frame so fixed and flexible
	 * columns remain inside the clip view without duplicating system metrics.
	 */
	if (_rows.count == 0 || _tableView.tableColumns.count == 0) return 0;

	CGFloat declaredWidth = 0;
	for (NSTableColumn *col in _tableView.tableColumns) {
		declaredWidth += col.width;
	}
	NSRect lastCell = [_tableView frameOfCellAtColumn:
		(NSInteger)_tableView.tableColumns.count - 1 row:0];
	CGFloat overhead = MAX(0, NSMaxX(lastCell) - declaredWidth);
	/*
	 * Inset and source-list rows draw a selection capsule inset from both
	 * edges, but AppKit reports only the leading inset through the cell
	 * frame. Mirror it on the trailing edge, as SwiftUI's List does, so the
	 * last column (and a trailing badge) ends inside the capsule.
	 */
	NSTableViewStyle style = _tableView.effectiveStyle;
	if (style == NSTableViewStyleInset || style == NSTableViewStyleSourceList) {
		overhead += NSMinX([_tableView frameOfCellAtColumn:0 row:0]);
	}
	return overhead;
}

- (void)updateTableFrame {
	NSClipView *clipView = (NSClipView *)_tableView.superview;
	if (![clipView isKindOfClass:[NSClipView class]]) return;

	CGFloat headerHeight = _tableView.headerView
		? _tableView.headerView.frame.size.height : 0;
	CGFloat rowsHeight = _rows.count * _tableView.rowHeight + headerHeight;
	if (_rows.count && _tableView.effectiveStyle == NSTableViewStyleSourceList) {
		rowsHeight = NSMaxY([_tableView rectOfRow:(NSInteger)_rows.count - 1]) + headerHeight;
	}
	NSSize viewport = clipView.bounds.size;

	/*
	 * Fixed columns keep their declared widths and flexible columns split
	 * the rest by weight. When no flex columns are present, the table is as
	 * wide as its columns. If the viewport is too narrow even for minimum
	 * widths, a horizontal scroller appears.
	 */
	BOOL hasFlex = NO;
	for (NSTableColumn *col in _tableView.tableColumns) {
		if (objc_getAssociatedObject(col, &kKeys[kColumnFlexKey])) hasFlex = YES;
	}
	CGFloat cellOverhead = [self horizontalCellOverhead];
	CGFloat contentWidth = (hasFlex
		? lua_objc_size_columns(_tableView.tableColumns, viewport.width - cellOverhead)
		: lua_objc_size_columns(_tableView.tableColumns, CGFLOAT_MAX)) + cellOverhead;
	BOOL overflows = contentWidth > viewport.width + 0.5;
	CGFloat tableWidth = overflows ? contentWidth : viewport.width;

	CGRect frame = _tableView.frame;
	frame.size.width = tableWidth;
	frame.size.height = MAX(viewport.height, rowsHeight);
	_tableView.frame = frame;

	NSScrollView *sv = _tableView.enclosingScrollView;
	sv.hasHorizontalScroller = overflows;
	/* New rows can make a legacy (always-visible) vertical scroller appear,
	 * which narrows the clip view after the columns were sized; the last
	 * column would then sit under the scroller. Tile now and size once more
	 * for the width that is actually visible. */
	if (self.retiling) return;
	[sv tile];
	if (fabs(clipView.bounds.size.width - viewport.width) > 0.5) {
		self.retiling = YES;
		[self updateTableFrame];
		self.retiling = NO;
	}
}

// SwiftUI `Section` inside a sidebar List: a row whose `section` field is true
// is a native group row. AppKit styles and floats it, never selects it, and
// asks for one full-width view with a nil column.
- (BOOL)isSectionRow:(NSInteger)row {
	if (row < 0 || row >= (NSInteger)_rows.count) return NO;
	id value = ((NSDictionary *)_rows[(NSUInteger)row])[@"section"];
	return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
	(void)tableView;
	return [self isSectionRow:row];
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
	(void)tableView;
	return ![self isSectionRow:row];
}

- (NSView *)sectionHeaderForTableView:(NSTableView *)tableView row:(NSInteger)row {
	LuaTableCellView *header = [tableView makeViewWithIdentifier:@"section-header" owner:self];
	if (!header) {
		header = [[LuaTableCellView alloc] initWithFrame:
			NSMakeRect(0, 0, tableView.bounds.size.width, tableView.rowHeight)];
		header.identifier = @"section-header";
		NSTextField *title = [NSTextField labelWithString:@""];
		title.font = [NSFont systemFontOfSize:kTableSectionHeaderFontSize
			weight:NSFontWeightSemibold];
		title.textColor = NSColor.secondaryLabelColor;
		title.lineBreakMode = NSLineBreakByTruncatingTail;
		[header addSubview:title];
		header.textField = title;
	}
	NSDictionary *rowData = _rows[(NSUInteger)row];
	id title = rowData[@"title"] ?: rowData[@"name"];
	header.textField.stringValue = title ? [title description] : @"";
	return header;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
	if ([self isSectionRow:row]) return [self sectionHeaderForTableView:tableView row:row];
	LUA_OBJC_PERF_BEGIN("appkit.cell.dequeue", signpost);
	NSView *cell = table_cell_view(tableView, column, _rows[row], self, row);
	LUA_OBJC_PERF_END("appkit.cell.dequeue", signpost);
	return cell;
}

- (void)tableView:(NSTableView *)tableView didClickTableColumn:(NSTableColumn *)column {
	if (![objc_getAssociatedObject(column, &kKeys[kColumnSortableKey]) boolValue]) return;
	NSScrollView *scroll = tableView.enclosingScrollView;
	LuaReg *reg = objc_getAssociatedObject(scroll, &kKeys[kTableSortKey]);
	lua_State *callL = lua_reg_live_state(reg);
	if (!callL || !lua_reg_push(reg)) return;
	push_objc(callL, scroll, "nsview");
	lua_pushstring(callL, column.identifier.UTF8String);
	lua_objc_pcall(callL, 2, 0, "table column sort");
}

- (void)addRow:(NSDictionary *)row {
	[_rows addObject:row];
	NSInteger idx = (NSInteger)_rows.count - 1;
	[_tableView insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:idx]
					  withAnimation:NSTableViewAnimationSlideDown];
	[self updateTableFrame];
}

- (void)removeRowAtIndex:(NSInteger)index {
	if (index < 0 || index >= (NSInteger)_rows.count) return;
	[_rows removeObjectAtIndex:(NSUInteger)index];
	[_tableView removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:index]
					  withAnimation:NSTableViewAnimationSlideUp];
	[self updateTableFrame];
}

- (void)clearRows {
	[_rows removeAllObjects];
	[_tableView reloadData];
	[self updateTableFrame];
}

- (void)replaceRows:(NSArray *)rows {
	_rows = [rows mutableCopy];
	[_tableView reloadData];
	[self updateTableFrame];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
	NSInteger row = _tableView.selectedRow;
	if (row < 0) return;

	NSScrollView *sv = _tableView.enclosingScrollView;
	LuaReg *reg = objc_getAssociatedObject(sv, &kKeys[kTableSelectionKey]);
	lua_State *callL = lua_reg_live_state(reg);
	if (!sv || !callL || !lua_reg_push(reg)) return;

	NSDictionary *rowData = _rows[row];
	push_objc(callL, sv, "nsview");
	lua_pushinteger(callL, (lua_Integer)row);
	lua_newtable(callL);
	for (NSString *key in rowData) {
		id value = rowData[key];
		push_objc_value(callL, value);
		lua_setfield(callL, -2, [key UTF8String]);
	}
	lua_objc_pcall(callL, 3, 0, "table selection");
}

- (void)activateSelectedRow:(id)sender {
	NSInteger row = _tableView.selectedRow;
	if (row < 0 || row >= (NSInteger)_rows.count) return;
	NSScrollView *sv = _tableView.enclosingScrollView;
	LuaReg *reg = objc_getAssociatedObject(sv, &kKeys[kTableActivationKey]);
	lua_State *callL = lua_reg_live_state(reg);
	if (!callL || !lua_reg_push(reg)) return;

	NSDictionary *rowData = _rows[row];
	push_objc(callL, sv, "nsview");
	lua_pushinteger(callL, (lua_Integer)row);
	lua_newtable(callL);
	for (NSString *key in rowData) {
		id value = rowData[key];
		push_objc_value(callL, value);
		lua_setfield(callL, -2, key.UTF8String);
	}
	lua_objc_pcall(callL, 3, 0, "table activation");
}

@end
