#pragma mark - LuaToolbarFieldDelegate

static const CGFloat kPlainToolbarSymbolSize = 15;
static const CGFloat kPlainToolbarButtonWidth = 34;
static const CGFloat kPlainToolbarButtonHeight = 28;

static const char kToolbarFieldDelegateKey;
static const char kToolbarContentKey;
static const char kToolbarValidateKey;
static void toolbar_size_content(NSView *view);
static void lua_menu_fill_from_stack(lua_State *L, NSMenu *menu);
static NSURLSessionDataTask *load_async_image(NSURL *url, void (^completion)(NSImage *));

@interface LuaShareToolbarItem : NSSharingServicePickerToolbarItem <NSSharingServicePickerToolbarItemDelegate>
@property (nonatomic, copy) NSURL *shareURL;
@end

@implementation LuaShareToolbarItem
- (NSArray *)itemsForSharingServicePickerToolbarItem:(NSSharingServicePickerToolbarItem *)item {
	return self.shareURL ? @[self.shareURL] : @[];
}
@end

static void toolbar_share_apply(LuaShareToolbarItem *item, NSDictionary *description) {
	NSString *address = description[@"shareURL"];
	item.shareURL = address.length ? [NSURL URLWithString:address] : nil;
	item.enabled = item.shareURL != nil;
}

/* A button item whose description names `validate` autovalidates: NSToolbar
 * calls -validate on window updates (events, not a timer), and the Lua
 * function answers whether the item is enabled, as NSToolbarItemValidation
 * does in an AppKit app and as MenuItem's `validate` does for the menu bar.
 * Back is dimmed on the first page without anyone telling the toolbar. */
@interface LuaToolbarItem : NSToolbarItem
/* A web page the button opens in the default browser. */
@property (nonatomic, copy) NSURL *linkURL;
@property (nonatomic, copy) NSURL *avatarURL;
@property (nonatomic, strong) NSImage *avatar;
@property (nonatomic, strong) NSURLSessionDataTask *avatarTask;
@end

@interface LuaToolbarItemGroup : NSToolbarItemGroup
@end
@implementation LuaToolbarItemGroup
- (void)validate {
	for (NSToolbarItem *item in self.subitems)
		if (item.autovalidates) [item validate];
}
@end
@implementation LuaToolbarItem
- (void)dealloc { [_avatarTask cancel]; }
- (void)openLink:(id)sender {
	(void)sender;
	if (self.linkURL) [[NSWorkspace sharedWorkspace] openURL:self.linkURL];
}
- (void)validate {
	LuaReg *reg = objc_getAssociatedObject(self, &kToolbarValidateKey);
	lua_State *L = lua_reg_live_state(reg);
	if (!L || !lua_reg_push(reg)) return;
	if (lua_objc_pcall(L, 0, 1, "toolbar validation") != LUA_OK) { self.enabled = NO; return; }
	self.enabled = lua_isnil(L, -1) || lua_toboolean(L, -1);
	lua_pop(L, 1);
}
- (void)setView:(NSView *)view {
	if (self.view) objc_setAssociatedObject(self.view, &kToolbarContentKey, nil, OBJC_ASSOCIATION_RETAIN);
	if (view) {
		objc_setAssociatedObject(view, &kToolbarContentKey, @YES, OBJC_ASSOCIATION_RETAIN);
		toolbar_size_content(view);
	}
	[super setView:view];
}
@end

/* The button of an item with `bordered="false"`: a symbol without glass,
 * gray until the pointer is over it. */
@interface LuaPlainToolbarButton : NSButton
@property (nonatomic) BOOL hovered;
@end

@implementation LuaPlainToolbarButton
- (instancetype)initWithFrame:(NSRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.bordered = NO;
		[self setButtonType:NSButtonTypeMomentaryChange];
		self.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:kPlainToolbarSymbolSize
			weight:NSFontWeightRegular];
		self.contentTintColor = NSColor.secondaryLabelColor;
		[self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
			options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
			owner:self userInfo:nil]];
	}
	return self;
}
- (void)sizeToFit { [self setFrameSize:self.intrinsicContentSize]; }
- (NSSize)intrinsicContentSize { return NSMakeSize(kPlainToolbarButtonWidth, kPlainToolbarButtonHeight); }
- (void)setHovered:(BOOL)hovered {
	_hovered = hovered;
	self.contentTintColor = hovered ? NSColor.labelColor : NSColor.secondaryLabelColor;
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; }
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	self.hovered = NO;
}
@end

static NSButton *toolbar_button(BOOL plain, id target, SEL action) {
	NSButton *button = plain ? [[LuaPlainToolbarButton alloc] initWithFrame:NSZeroRect]
		: [[NSButton alloc] initWithFrame:NSZeroRect];
	if (!plain) button.bezelStyle = NSBezelStyleToolbar;
	button.target = target;
	button.action = action;
	return button;
}

@interface LuaToolbarFieldDelegate : NSObject <NSTextFieldDelegate>
@property (nonatomic, strong) LuaReg *submitReg;
@end

@implementation LuaToolbarFieldDelegate
- (void)dealloc { [_submitReg dispose]; }
- (BOOL)control:(NSControl *)control
	   textView:(NSTextView *)textView
doCommandBySelector:(SEL)selector
{
	if (selector != @selector(insertNewline:)) return NO;
	lua_State *L = lua_reg_live_state(self.submitReg);
	if (!L || !lua_reg_push(self.submitReg)) return NO;
	lua_pushstring(L, ((NSTextField *)control).stringValue.UTF8String);
	lua_objc_pcall(L, 1, 0, "toolbar field submit");
	return YES;
}
@end

#pragma mark - LuaToolbarDelegate

static NSToolbarItemIdentifier const kContentTrackingSeparatorIdentifier =
	@"lua-objc.contentTrackingSeparator";
static NSToolbarItemIdentifier const kSidebarTrackingSeparatorIdentifier =
	@"lua-objc.sidebarTrackingSeparator";
static NSString *const kToggleSidebarAlias = @"toggleSidebar";

/* Whether `item` is the sidebar toggle, or a group that holds it. */
static BOOL toolbar_item_toggles_sidebar(NSDictionary *item) {
	if ([item[@"id"] isEqualToString:kToggleSidebarAlias]) return YES;
	for (NSDictionary *child in item[@"subitems"])
		if ([child[@"id"] isEqualToString:kToggleSidebarAlias]) return YES;
	return NO;
}

static NSToolbarItemIdentifier toolbar_item_identifier(NSString *identifier) {
	if ([identifier isEqualToString:kToggleSidebarAlias]) {
		return NSToolbarToggleSidebarItemIdentifier;
	}
	if ([identifier isEqualToString:@"flexibleSpace"])
		return NSToolbarFlexibleSpaceItemIdentifier;
	return identifier;
}

static void toolbar_load_avatar(LuaToolbarItem *item, NSString *address) {
	NSURLComponents *parts = address.length ? [NSURLComponents componentsWithString:address] : nil;
	NSURL *url = [parts.scheme.lowercaseString isEqualToString:@"https"] && parts.host.length && !parts.user
		? parts.URL : nil;
	if (item.avatarURL == url || [item.avatarURL isEqual:url]) return;
	[item.avatarTask cancel];
	item.avatarTask = nil;
	item.avatarURL = url;
	item.avatar = nil;
	if (!url) return;
	__weak LuaToolbarItem *weakItem = item;
	item.avatarTask = load_async_image(url, ^(NSImage *image) {
		LuaToolbarItem *active = weakItem;
		if (!active || ![active.avatarURL isEqual:url]) return;
		active.avatarTask = nil;
		if (!image || image.size.width <= 0 || image.size.height <= 0) return;
		active.avatar = [NSImage imageWithSize:NSMakeSize(kToolbarAvatarSize, kToolbarAvatarSize)
			flipped:NO drawingHandler:^BOOL(NSRect rect) {
				CGFloat scale = MAX(rect.size.width / image.size.width, rect.size.height / image.size.height);
				NSSize size = NSMakeSize(image.size.width * scale, image.size.height * scale);
				NSRect crop = NSMakeRect(NSMidX(rect) - size.width / 2, NSMidY(rect) - size.height / 2,
					size.width, size.height);
				[NSGraphicsContext saveGraphicsState];
				[[NSBezierPath bezierPathWithOvalInRect:rect] addClip];
				[image drawInRect:crop];
				[NSGraphicsContext restoreGraphicsState];
				return YES;
			}];
		active.image = active.avatar;
	});
}

/* The parts of a button item that its description can change: label, tooltip,
 * symbol and action. Applied when the item is made and again when the window
 * template describes it anew (bridge_NSWindow_updateToolbar). */
static void toolbar_button_apply(NSToolbarItem *ti, NSDictionary *item) {
	ti.label = item[@"label"] ?: ti.itemIdentifier;
	ti.paletteLabel = ti.label;
	ti.toolTip = item[@"tooltip"];
	/* A count badge, as a shop's cart shows its items: the system draws it
	 * (NSItemBadge, macOS 26); zero or none removes it. */
	NSInteger badge = [item[@"badge"] integerValue];
	ti.badge = badge > 0 ? [NSItemBadge badgeWithCount:badge] : nil;
	NSImage *img = item[@"icon"]
		? [NSImage imageWithSystemSymbolName:item[@"icon"] accessibilityDescription:ti.label]
		: nil;
	if ([ti isKindOfClass:LuaToolbarItem.class]) {
		LuaToolbarItem *buttonItem = (LuaToolbarItem *)ti;
		NSURLComponents *link = [item[@"url"] length] ? [NSURLComponents componentsWithString:item[@"url"]] : nil;
		buttonItem.linkURL = [link.scheme.lowercaseString isEqualToString:@"https"] && link.host.length ? link.URL : nil;
		toolbar_load_avatar(buttonItem, item[@"avatarURL"]);
		img = buttonItem.avatar ?: img;
	}
	/* The item and its button share one registration; storing it where it
	 * already is would dispose it. */
	LuaReg *actionReg = item[@"actionReg"];
	if (actionReg && objc_getAssociatedObject(ti, &kKeys[kCallbackKey]) != actionReg)
		lua_reg_store(ti, &kKeys[kCallbackKey], actionReg);
	LuaReg *validateReg = item[@"validateReg"];
	if (objc_getAssociatedObject(ti, &kToolbarValidateKey) != validateReg)
		lua_reg_store(ti, &kToolbarValidateKey, validateReg);
	ti.autovalidates = validateReg != nil;
	if (!validateReg) ti.enabled = YES;
	else [ti validate];
	if ([ti.view isKindOfClass:NSButton.class]) {
		NSButton *btn = (NSButton *)ti.view;
		btn.image = img;
		btn.imagePosition = img ? NSImageOnly : NSNoImage;
		btn.toolTip = ti.toolTip;
		btn.accessibilityLabel = ti.label;
		[btn sizeToFit];
		if (actionReg && objc_getAssociatedObject(btn, &kKeys[kCallbackKey]) != actionReg)
			lua_reg_store(btn, &kKeys[kCallbackKey], actionReg);
	} else if (img) {
		ti.image = img;
	}
}

static void toolbar_menu_apply(NSMenuToolbarItem *toolbarItem, NSDictionary *item) {
	toolbarItem.label = item[@"label"] ?: toolbarItem.itemIdentifier;
	toolbarItem.paletteLabel = toolbarItem.label;
	toolbarItem.toolTip = item[@"tooltip"];
	NSString *symbol = item[@"icon"];
	if (symbol.length) toolbarItem.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:toolbarItem.label];
	toolbarItem.menu = item[@"menu"];
	toolbarItem.showsIndicator = NO;
	toolbarItem.autovalidates = NO;
}

static BOOL toolbar_item_is_plain(NSDictionary *item) {
	return item[@"bordered"] && ![item[@"bordered"] boolValue];
}

static NSString *const kSidebarCollapsedPlacement = @"sidebarCollapsed";

static BOOL toolbar_item_follows_sidebar(NSDictionary *item) {
	if (item[@"borderedPlacement"]) return YES;
	for (NSDictionary *member in item[@"subitems"])
		if ([member[@"placement"] isEqualToString:kSidebarCollapsedPlacement]) return YES;
	return NO;
}

static void toolbar_group_apply(LuaToolbarItemGroup *group, NSDictionary *description) {
	BOOL plain = toolbar_item_is_plain(description);
	NSMutableDictionary<NSString *, NSToolbarItem *> *previous = [NSMutableDictionary dictionary];
	for (NSToolbarItem *item in group.subitems) previous[item.itemIdentifier] = item;
	NSMutableArray<NSToolbarItem *> *items = [NSMutableArray array];
	for (__strong NSDictionary *item in description[@"subitems"]) {
		NSString *identifier = item[@"id"];
		NSToolbarItem *existing = previous[identifier];
		if (item[@"menu"]) {
			NSMenuToolbarItem *child = [existing isKindOfClass:NSMenuToolbarItem.class]
				? (NSMenuToolbarItem *)existing : [[NSMenuToolbarItem alloc] initWithItemIdentifier:identifier];
			toolbar_menu_apply(child, item);
			[items addObject:child];
			continue;
		}
		LuaToolbarItem *child = [existing isKindOfClass:LuaToolbarItem.class]
			? (LuaToolbarItem *)existing : [[LuaToolbarItem alloc] initWithItemIdentifier:identifier];
		child.target = item[@"actionReg"] ? [LuaButtonTarget shared] : nil;
		child.action = item[@"actionReg"] ? @selector(onAction:) : NULL;
		/* AppKit makes its standard toggle only as an item of its own; in a
		 * group it is a button that sends the same first-responder action. */
		if ([identifier isEqualToString:kToggleSidebarAlias]) {
			NSMutableDictionary *toggle = [item mutableCopy];
			toggle[@"icon"] = [item[@"icon"] length] ? item[@"icon"] : @"sidebar.left";
			toggle[@"label"] = [item[@"label"] length] ? item[@"label"] : @"Toggle Sidebar";
			toggle[@"tooltip"] = [item[@"tooltip"] length] ? item[@"tooltip"] : toggle[@"label"];
			item = toggle;
			child.action = @selector(toggleSidebar:);
		}
		if (plain && !child.view) {
			child.bordered = NO;
			child.view = toolbar_button(YES, child.target, child.action);
		}
		toolbar_button_apply(child, item);
		[items addObject:child];
	}
	if (![group.subitems isEqualToArray:items]) group.subitems = items;
	group.autovalidates = YES;
	[group validate];
}

@interface LuaToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic, strong) NSArray *items;
/* Items contributed by the visible navigation page, and the toolbar items
 * inserted for them, so a page change swaps only its own items. */
@property (nonatomic, strong) NSArray *pageItems;
@property (nonatomic, strong) NSMutableArray<NSToolbarItem *> *installedPageItems;
@property (nonatomic) BOOL ownedByNavigation;
@property (nonatomic, strong) NSSplitView *trackingSplitView;
@property (nonatomic, strong) NSSplitView *sidebarTrackingSplitView;
@property (nonatomic, strong) NSSplitViewItem *sidebarItem;
@property (nonatomic, weak) NSToolbar *sidebarToolbar;
@property (nonatomic, copy) NSString *trackingAfterIdentifier;
@property (nonatomic) NSInteger trackingDividerIndex;
- (void)installSidebarTrackingSeparatorForSplitView:(NSSplitView *)splitView
									 sidebarItem:(NSSplitViewItem *)sidebarItem
										  inToolbar:(NSToolbar *)toolbar;
- (void)synchronizeToolbar:(NSToolbar *)toolbar;
- (NSDictionary *)currentItem:(NSDictionary *)item;
- (void)installTrackingSeparatorForSplitView:(NSSplitView *)splitView
								dividerIndex:(NSInteger)dividerIndex
								   inToolbar:(NSToolbar *)toolbar
							 afterIdentifier:(NSString *)itemIdentifier;
@end

@implementation LuaToolbarDelegate

- (void)dealloc {
	if (_sidebarItem) [_sidebarItem removeObserver:self forKeyPath:@"collapsed"];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
					   change:(NSDictionary *)change context:(void *)context {
	if (object == _sidebarItem && [keyPath isEqualToString:@"collapsed"]) {
		/* AppKit decides an item's glass when it is inserted, so an item that
		 * looks different beside a sidebar is inserted again. */
		for (NSDictionary *item in _items) {
			if (!toolbar_item_follows_sidebar(item)) continue;
			NSString *identifier = toolbar_item_identifier(item[@"id"]);
			for (NSInteger index = (NSInteger)_sidebarToolbar.items.count - 1; index >= 0; index--)
				if ([_sidebarToolbar.items[index].itemIdentifier isEqualToString:identifier])
					[_sidebarToolbar removeItemAtIndex:index];
		}
		[self synchronizeToolbar:_sidebarToolbar];
		return;
	}
	[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

/* The item as it is with the sidebar as it stands: with or without glass, and
 * with the group members that belong there. */
- (NSDictionary *)currentItem:(NSDictionary *)item {
	if (!toolbar_item_follows_sidebar(item)) return item;
	BOOL collapsed = _sidebarItem.isCollapsed;
	NSMutableDictionary *current = [item mutableCopy];
	if (item[@"borderedPlacement"])
		current[@"bordered"] = @(collapsed && [item[@"borderedPlacement"] isEqualToString:kSidebarCollapsedPlacement]);
	if (item[@"subitems"] && !collapsed) {
		NSMutableArray *members = [NSMutableArray array];
		for (NSDictionary *member in item[@"subitems"])
			if (![member[@"placement"] isEqualToString:kSidebarCollapsedPlacement]) [members addObject:member];
		current[@"subitems"] = members;
	}
	return current;
}

- (instancetype)initWithItems:(NSArray *)items {
	self = [super init];
	if (self) {
		_items = [items copy];
	}
	return self;
}

static BOOL page_item_is_leading(NSDictionary *item) {
	NSString *placement = item[@"placement"];
	return [item[@"navigational"] boolValue] || [placement isEqualToString:@"navigation"]
		|| [placement isEqualToString:@"topBarLeading"] || [placement isEqualToString:@"cancellationAction"];
}

- (NSArray<NSString *> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
	NSMutableArray *ids = [NSMutableArray array];
	for (NSDictionary *item in _pageItems)
		if (page_item_is_leading(item)) [ids addObject:item[@"id"]];
	[ids addObjectsFromArray:[self baseItemIdentifiers]];
	BOOL trailing = NO;
	for (NSDictionary *item in _pageItems)
		if (!page_item_is_leading(item) && ![item[@"placement"] isEqualToString:@"principal"]) trailing = YES;
	for (NSDictionary *item in _pageItems)
		if ([item[@"placement"] isEqualToString:@"principal"]) [ids addObject:item[@"id"]];
	if (trailing) [ids addObject:NSToolbarFlexibleSpaceItemIdentifier];
	for (NSDictionary *item in _pageItems)
		if (!page_item_is_leading(item) && ![item[@"placement"] isEqualToString:@"principal"])
			[ids addObject:item[@"id"]];
	return ids;
}

// A run of sidebar actions after the native toggle shares its split column.
- (NSUInteger)sidebarSeparatorIndex {
	NSUInteger index = [_items indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
		return toolbar_item_toggles_sidebar(item);
	}];
	if (index == NSNotFound) return NSNotFound;
	/* AppKit keeps its own toggle visible over a collapsed sidebar; a group
	 * has no room before the separator there, so the separator goes. */
	if (_sidebarItem.isCollapsed && _items[index][@"subitems"]) return 0;
	index++;
	if (_sidebarItem.isCollapsed) return index;
	while (index < _items.count && [_items[index][@"placement"] isEqualToString:@"sidebar"]) index++;
	return index;
}

- (NSArray<NSString *> *)baseItemIdentifiers {
	NSMutableArray *ids = [NSMutableArray array];
	NSUInteger sidebarEnd = _sidebarTrackingSplitView ? [self sidebarSeparatorIndex] : NSNotFound;
	NSUInteger index = 0;
	BOOL insertedTrackingSeparator = NO;
	for (NSDictionary *item in _items) {
		NSString *identifier = item[@"id"];
		BOOL collapsedOnly = [item[@"placement"] isEqualToString:kSidebarCollapsedPlacement];
		if (!collapsedOnly || _sidebarItem.isCollapsed)
			[ids addObject:toolbar_item_identifier(identifier)];
		if (++index == sidebarEnd) {
			[ids addObject:kSidebarTrackingSeparatorIdentifier];
		}
		if (_trackingSplitView
			&& [identifier isEqualToString:_trackingAfterIdentifier]) {
			[ids addObject:kContentTrackingSeparatorIdentifier];
			insertedTrackingSeparator = YES;
		}
	}
	if (_trackingSplitView && !insertedTrackingSeparator) {
		[ids addObject:kContentTrackingSeparatorIdentifier];
	}
	return ids;
}

- (NSArray<NSString *> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
	return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
	 itemForItemIdentifier:(NSString *)identifier
 willBeInsertedIntoToolbar:(BOOL)flag
{
	if ([identifier isEqualToString:kSidebarTrackingSeparatorIdentifier]
		&& _sidebarTrackingSplitView) {
		return [NSTrackingSeparatorToolbarItem
			trackingSeparatorToolbarItemWithIdentifier:identifier
										 splitView:_sidebarTrackingSplitView
									  dividerIndex:kWorkspaceContentDividerIndex];
	}
	if ([identifier isEqualToString:kContentTrackingSeparatorIdentifier]
		&& _trackingSplitView) {
		return [NSTrackingSeparatorToolbarItem
			trackingSeparatorToolbarItemWithIdentifier:identifier
										 splitView:_trackingSplitView
									  dividerIndex:_trackingDividerIndex];
	}
	if ([identifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) {
		return [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
	}

	for (NSDictionary *described in [_items arrayByAddingObjectsFromArray:_pageItems ?: @[]]) {
		NSDictionary *item = [self currentItem:described];
		if ([toolbar_item_identifier(item[@"id"]) isEqualToString:identifier]) {
			if (item[@"shareURL"]) {
				LuaShareToolbarItem *share = [[LuaShareToolbarItem alloc] initWithItemIdentifier:identifier];
				share.delegate = share;
				share.label = item[@"label"] ?: identifier;
				share.paletteLabel = share.label;
				share.toolTip = item[@"tooltip"];
				share.autovalidates = NO;
				toolbar_share_apply(share, item);
				return share;
			}
			if (item[@"menu"]) {
				NSMenuToolbarItem *menuItem = [[NSMenuToolbarItem alloc] initWithItemIdentifier:identifier];
				toolbar_menu_apply(menuItem, item);
				return menuItem;
			}
			NSView *content = item[@"view"];
			NSToolbarItem *ti = item[@"subitems"]
				? [[LuaToolbarItemGroup alloc] initWithItemIdentifier:identifier]
				: ([item[@"type"] isEqualToString:@"search"]
				|| [content isKindOfClass:NSSearchField.class])
				? [[NSSearchToolbarItem alloc] initWithItemIdentifier:identifier]
				: [[LuaToolbarItem alloc] initWithItemIdentifier:identifier];
			ti.label = item[@"label"] ?: identifier;
			ti.paletteLabel = ti.label;
			ti.toolTip = item[@"tooltip"];
			ti.autovalidates = NO;
			ti.enabled = YES;
			// AppKit chooses the glass grouping when the item is inserted. Both
			// the border policy and custom content must be configured beforehand.
			if (item[@"bordered"]) ti.bordered = [item[@"bordered"] boolValue];
			if (item[@"visibilityPriority"])
				ti.visibilityPriority = [item[@"visibilityPriority"] integerValue];
			// Navigational items (Back, Forward) sit before the window title, as
			// Finder's do.
			if ([item[@"navigational"] boolValue] || [item[@"placement"] isEqualToString:@"navigation"]) ti.navigational = YES;

			if ([ti isKindOfClass:LuaToolbarItemGroup.class]) {
				LuaToolbarItemGroup *group = (LuaToolbarItemGroup *)ti;
				group.controlRepresentation = NSToolbarItemGroupControlRepresentationExpanded;
				group.bordered = !toolbar_item_is_plain(item);
				toolbar_group_apply(group, item);
				return group;
			}

			if ([ti isKindOfClass:NSSearchToolbarItem.class]) {
				if (content) {
					NSSearchToolbarItem *search = (NSSearchToolbarItem *)ti;
					search.searchField = (NSSearchField *)content;
					NSNumber *width = objc_getAssociatedObject(content, &kKeys[kFixedWidthKey]);
					if (width) search.preferredWidthForSearchField = width.doubleValue;
				}
				return ti;
			}
			LuaReg *validateReg = item[@"validateReg"];
			if (validateReg) {
				lua_reg_store(ti, &kToolbarValidateKey, validateReg);
				ti.autovalidates = YES;
				[ti validate];
			}
			LuaReg *actionReg = item[@"actionReg"];
			if (actionReg) {
				lua_reg_store(ti, &kKeys[kCallbackKey], actionReg);
				ti.target = [LuaButtonTarget shared];
				ti.action = @selector(onAction:);
			}
			// Native actions (the navigation back item) name a target/selector.
			if (item[@"target"]) {
				ti.target = item[@"target"];
				ti.action = NSSelectorFromString(item[@"selector"]);
				if (!content) {
					ti.image = [NSImage imageWithSystemSymbolName:item[@"icon"]
						accessibilityDescription:ti.label];
					return ti;
				}
			}
			if (content) {
				// A view rendered for the toolbar has had no layout pass, so it
				// has no frame yet; the toolbar sizes an item by its view's frame.
				// A control takes its natural size, as it would in Interface Builder.
				if (NSIsEmptyRect(content.frame)) {
					if ([content isKindOfClass:NSControl.class]) [(NSControl *)content sizeToFit];
					else [content setFrameSize:content.fittingSize];
				}
				ti.view = content;
				return ti;
			}

			// ── Field item ────────────────────────────────────────────────
			if ([item[@"type"] isEqualToString:@"field"]) {
				LuaTextField *field = [[LuaTextField alloc] initWithFrame:NSZeroRect];
				((NSTextFieldCell *)field.cell).bezelStyle = NSTextFieldRoundedBezel;
				field.placeholderString = item[@"label"] ?: @"";
				field.stringValue       = item[@"value"] ?: @"";

				LuaReg *submitReg = item[@"submitReg"];
				if (submitReg) {
					LuaToolbarFieldDelegate *del = [LuaToolbarFieldDelegate new];
					del.submitReg = submitReg;
					field.delegate = del;
					objc_setAssociatedObject(field, &kToolbarFieldDelegateKey,
						del, OBJC_ASSOCIATION_RETAIN);
				}

				CGFloat minW = [item[@"minWidth"] doubleValue] ?: 200;
				field.translatesAutoresizingMaskIntoConstraints = NO;
				[field.widthAnchor constraintGreaterThanOrEqualToConstant:minW].active = YES;
				ti.view = field;
				return ti;
			}

			// ── Button / image item ───────────────────────────────────────
			if (actionReg) ti.view = toolbar_button(toolbar_item_is_plain(item), [LuaButtonTarget shared], @selector(onAction:));
			else if (item[@"url"]) ti.view = toolbar_button(toolbar_item_is_plain(item), ti, @selector(openLink:));
			toolbar_button_apply(ti, item);
			return ti;
		}
	}
	return nil;
}

- (void)installSidebarTrackingSeparatorForSplitView:(NSSplitView *)splitView
									 sidebarItem:(NSSplitViewItem *)sidebarItem
										  inToolbar:(NSToolbar *)toolbar
{
	if (_sidebarTrackingSplitView || !splitView.isVertical) return;
	if ([self sidebarSeparatorIndex] == NSNotFound) return;
	_sidebarTrackingSplitView = splitView;
	_sidebarItem = sidebarItem;
	_sidebarToolbar = toolbar;
	[sidebarItem addObserver:self forKeyPath:@"collapsed" options:0 context:NULL];
	NSUInteger separator = [[self toolbarDefaultItemIdentifiers:toolbar]
		indexOfObject:kSidebarTrackingSeparatorIdentifier];
	if (separator == NSNotFound) return;
	[toolbar insertItemWithItemIdentifier:kSidebarTrackingSeparatorIdentifier atIndex:(NSInteger)separator];
}

- (void)synchronizeToolbar:(NSToolbar *)toolbar {
	if (!toolbar) return;
	NSArray *identifiers = [self toolbarDefaultItemIdentifiers:toolbar];
	for (NSInteger index = (NSInteger)toolbar.items.count - 1; index >= 0; index--)
		if (![identifiers containsObject:toolbar.items[index].itemIdentifier])
			[toolbar removeItemAtIndex:index];
	for (NSUInteger index = 0; index < identifiers.count; index++) {
		NSString *identifier = identifiers[index];
		if (index < toolbar.items.count && [toolbar.items[index].itemIdentifier isEqualToString:identifier]) continue;
		for (NSUInteger later = index; later < toolbar.items.count; later++) {
			if ([toolbar.items[later].itemIdentifier isEqualToString:identifier]) {
				[toolbar removeItemAtIndex:(NSInteger)later];
				break;
			}
		}
		[toolbar insertItemWithItemIdentifier:identifier atIndex:(NSInteger)index];
	}
	while (toolbar.items.count > identifiers.count)
		[toolbar removeItemAtIndex:(NSInteger)toolbar.items.count - 1];
}

- (void)installTrackingSeparatorForSplitView:(NSSplitView *)splitView
								dividerIndex:(NSInteger)dividerIndex
								   inToolbar:(NSToolbar *)toolbar
							 afterIdentifier:(NSString *)itemIdentifier
{
	if (_trackingSplitView || !splitView.isVertical) return;
	_trackingSplitView = splitView;
	_trackingDividerIndex = dividerIndex;
	_trackingAfterIdentifier = [itemIdentifier copy];
	NSString *resolvedIdentifier = toolbar_item_identifier(itemIdentifier);
	NSUInteger insertionIndex = toolbar.items.count;
	for (NSUInteger index = 0; index < toolbar.items.count; index++) {
		if ([toolbar.items[index].itemIdentifier
			isEqualToString:resolvedIdentifier]) {
			insertionIndex = index + 1;
			break;
		}
	}
	[toolbar insertItemWithItemIdentifier:kContentTrackingSeparatorIdentifier
								  atIndex:insertionIndex];
}

@end

#pragma mark - Toolbar construction

/* Converts Lua toolbar item descriptors (from <Toolbar>/<ToolbarItem>) into
 * the dictionaries LuaToolbarDelegate builds items from. */
static NSMutableArray<NSDictionary *> *toolbar_items_from_lua(lua_State *L, int idx) {
	idx = lua_absindex(L, idx);
	luaL_checktype(L, idx, LUA_TTABLE);
	NSMutableArray *items = [NSMutableArray array];
	lua_Integer count = luaL_len(L, idx);
	for (lua_Integer i = 1; i <= count; i++) {
		lua_rawgeti(L, idx, i);
		int item = lua_gettop(L);
		NSMutableDictionary *dict = [NSMutableDictionary dictionary];
		for (NSString *key in @[@"id", @"label", @"icon", @"avatarURL", @"shareURL", @"url", @"tooltip", @"type", @"value", @"placement", @"borderedPlacement"]) {
			lua_getfield(L, item, key.UTF8String);
			if (lua_type(L, -1) == LUA_TSTRING) dict[key] = @(lua_tostring(L, -1));
			lua_pop(L, 1);
		}
		lua_getfield(L, item, "bordered");
		if (!lua_isnil(L, -1)) dict[@"bordered"] = @(lua_toboolean(L, -1));
		lua_pop(L, 1);
		lua_getfield(L, item, "view");
		if (!lua_isnil(L, -1)) dict[@"view"] = check_view(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, item, "menuItems");
		if (lua_istable(L, -1)) {
			NSMenu *menu = [[NSMenu alloc] initWithTitle:dict[@"label"] ?: @""];
			menu.autoenablesItems = NO;
			lua_menu_fill_from_stack(L, menu);
			dict[@"menu"] = menu;
		} else lua_pop(L, 1);
		lua_getfield(L, item, "subitems");
		if (lua_istable(L, -1)) dict[@"subitems"] = toolbar_items_from_lua(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, item, "visibilityPriority");
		if (lua_isnumber(L, -1)) dict[@"visibilityPriority"] = @(lua_tointeger(L, -1));
		lua_pop(L, 1);
		lua_getfield(L, item, "badge");
		if (lua_isnumber(L, -1)) dict[@"badge"] = @(lua_tointeger(L, -1));
		lua_pop(L, 1);
		lua_getfield(L, item, "minWidth");
		if (lua_isnumber(L, -1)) dict[@"minWidth"] = @(lua_tonumber(L, -1));
		lua_pop(L, 1);
		lua_getfield(L, item, "action");
		if (lua_isfunction(L, -1)) dict[@"actionReg"] = lua_reg_create(L, -1, YES);
		lua_pop(L, 1);
		lua_getfield(L, item, "validate");
		if (lua_isfunction(L, -1)) dict[@"validateReg"] = lua_reg_create(L, -1, YES);
		lua_pop(L, 1);
		lua_getfield(L, item, "onSubmit");
		if (lua_isfunction(L, -1)) dict[@"submitReg"] = lua_reg_create(L, -1, YES);
		lua_pop(L, 1);
		[items addObject:dict];
		lua_settop(L, item - 1);
	}
	return items;
}

static void toolbar_update_centered_items(NSToolbar *toolbar, LuaToolbarDelegate *delegate) {
	NSMutableSet *centered = [NSMutableSet set];
	for (NSDictionary *item in [delegate.items arrayByAddingObjectsFromArray:delegate.pageItems ?: @[]])
		if ([item[@"placement"] isEqualToString:@"principal"])
			[centered addObject:toolbar_item_identifier(item[@"id"])];
	if (![toolbar.centeredItemIdentifiers isEqualToSet:centered])
		toolbar.centeredItemIdentifiers = centered;
}

static LuaToolbarDelegate *window_install_toolbar(NSWindow *window, NSArray *items, BOOL labels) {
	LuaToolbarDelegate *delegate = [[LuaToolbarDelegate alloc] initWithItems:items];
	/* Document tabs own independent tracking separators. A shared toolbar
	 * family identifier makes AppKit duplicate those non-repeatable items
	 * when a second document joins the native window tab group. */
	NSString *identifier = [NSString stringWithFormat:@"lua-objc.%@", NSUUID.UUID.UUIDString];
	NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:identifier];
	toolbar.displayMode = labels ? NSToolbarDisplayModeIconAndLabel : NSToolbarDisplayModeIconOnly;
	toolbar.delegate = delegate;
	window.toolbar = toolbar;
	window.toolbarStyle = NSWindowToolbarStyleUnified;
	toolbar_update_centered_items(toolbar, delegate);
	objc_setAssociatedObject(window, &kKeys[kToolbarDelegateKey], delegate, OBJC_ASSOCIATION_RETAIN);
	return delegate;
}

/* A retained toolbar description can change with the visible page. Keep
 * matching items (especially a focused search field), and let NSToolbar
 * insert/remove only the items whose identity or order changed. */
static int bridge_NSWindow_updateToolbar(lua_State *L) {
	NSWindow *window = lua_objc_check_object(L, 1, [NSWindow class], "Window");
	LuaToolbarDelegate *delegate = objc_getAssociatedObject(window, &kKeys[kToolbarDelegateKey]);
	if (!delegate) return luaL_error(L, "updateToolbar: the window has no toolbar");
	NSArray<NSDictionary *> *described = toolbar_items_from_lua(L, 2);
	NSMutableArray *items = [NSMutableArray array];
	NSMutableSet *seen = [NSMutableSet set];
	for (NSDictionary *description in described) {
		NSString *identifier = description[@"id"];
		if (!identifier.length) return luaL_error(L, "updateToolbar: every item needs an id");
		if ([seen containsObject:identifier] && ![identifier isEqualToString:@"flexibleSpace"])
			return luaL_error(L, "updateToolbar: item ids must be unique");
		[seen addObject:identifier];
		NSMutableDictionary *item = [description mutableCopy];
		for (NSDictionary *previous in delegate.items) {
			if ([previous[@"id"] isEqualToString:identifier] && previous[@"view"]) {
				// The window keeps the control it shows; a segmented control
				// takes the selection the new description names.
				NSView *kept = previous[@"view"], *described = description[@"view"];
				if ([kept isKindOfClass:NSSegmentedControl.class] && [described isKindOfClass:NSSegmentedControl.class])
					((NSSegmentedControl *)kept).selectedSegment = ((NSSegmentedControl *)described).selectedSegment;
				// A text field takes the new description's callbacks: the old
				// ones end with the template that made them.
				if (kept != described && [kept isKindOfClass:NSTextField.class] && [described isKindOfClass:NSTextField.class]) {
					id callbacks = objc_getAssociatedObject(described, &kKeys[kTextFieldDelegateKey]);
					((NSTextField *)kept).delegate = callbacks;
					objc_setAssociatedObject(kept, &kKeys[kTextFieldDelegateKey], callbacks, OBJC_ASSOCIATION_RETAIN);
				}
				item[@"view"] = kept;
				break;
			}
		}
		[items addObject:item];
	}
	delegate.items = items;
	[delegate synchronizeToolbar:window.toolbar];
	for (NSDictionary *description in items) {
		if (description[@"view"]) continue;
		NSDictionary *item = [delegate currentItem:description];
		NSString *identifier = toolbar_item_identifier(item[@"id"]);
		for (NSToolbarItem *installed in window.toolbar.items) {
			if (![installed.itemIdentifier isEqualToString:identifier]) continue;
			if ([installed isKindOfClass:LuaToolbarItemGroup.class]) toolbar_group_apply((LuaToolbarItemGroup *)installed, item);
			else if ([installed isKindOfClass:NSMenuToolbarItem.class]) toolbar_menu_apply((NSMenuToolbarItem *)installed, item);
			else if ([installed isKindOfClass:LuaShareToolbarItem.class]) toolbar_share_apply((LuaShareToolbarItem *)installed, item);
			else if ([installed isKindOfClass:LuaToolbarItem.class]) toolbar_button_apply(installed, item);
		}
	}
	toolbar_update_centered_items(window.toolbar, delegate);
	return 0;
}

static int bridge_NSWindow_validateToolbar(lua_State *L) {
	NSWindow *window = lua_objc_check_object(L, 1, [NSWindow class], "Window");
	for (NSToolbarItem *item in window.toolbar.items) {
		if (item.autovalidates) [item validate];
	}
	return 0;
}

/* SwiftUI on macOS puts a navigation destination's toolbar items, and the
 * back button, in the window toolbar. Swap the previous page's items for
 * these; window-level items and tracking separators stay in place. */
static void window_set_page_toolbar_items(NSWindow *window, NSArray<NSDictionary *> *pageItems) {
	LuaToolbarDelegate *delegate = objc_getAssociatedObject(window, &kKeys[kToolbarDelegateKey]);
	if (!delegate) {
		if (pageItems.count == 0) return;
		delegate = window_install_toolbar(window, @[], NO);
		delegate.ownedByNavigation = YES;
	}
	NSToolbar *toolbar = window.toolbar;
	for (NSToolbarItem *installed in delegate.installedPageItems) {
		NSUInteger index = [toolbar.items indexOfObjectIdenticalTo:installed];
		if (index != NSNotFound) [toolbar removeItemAtIndex:(NSInteger)index];
	}
	delegate.installedPageItems = [NSMutableArray array];
	if (pageItems.count == 0 && delegate.ownedByNavigation) {
		window.toolbar = nil;
		objc_setAssociatedObject(window, &kKeys[kToolbarDelegateKey], nil, OBJC_ASSOCIATION_RETAIN);
		return;
	}
	delegate.pageItems = pageItems;
	NSSet *base = [NSSet setWithArray:[delegate baseItemIdentifiers]];
	NSArray *identifiers = [delegate toolbarDefaultItemIdentifiers:toolbar];
	for (NSUInteger index = 0; index < identifiers.count; index++) {
		if ([base containsObject:identifiers[index]]) continue;
		[toolbar insertItemWithItemIdentifier:identifiers[index] atIndex:(NSInteger)index];
		[delegate.installedPageItems addObject:toolbar.items[index]];
	}
	toolbar_update_centered_items(toolbar, delegate);
}
