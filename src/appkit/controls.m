
static NSScrollView *table_scrollview(id obj) {
	return objc_getAssociatedObject(obj, &kKeys[kTableScrollViewKey])
		?: (NSScrollView *)obj;
}

@interface LuaLinkTarget : NSObject
@property (nonatomic, strong) NSURL *url;
@end

@implementation LuaLinkTarget
- (void)onAction:(id)sender {
	if (self.url) [[NSWorkspace sharedWorkspace] openURL:self.url];
}
@end

static int bridge_AppKitControls_link(lua_State *L) {
	const char *title = luaL_checkstring(L, 1);
	const char *urlString = luaL_checkstring(L, 2);
	NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:urlString]];
	if (!url) return luaL_error(L, "Link URL is invalid");

	NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
	button.title = [NSString stringWithUTF8String:title];
	button.bordered = NO;
	button.bezelStyle = NSBezelStyleInline;
	button.contentTintColor = NSColor.linkColor;
	LuaLinkTarget *target = [[LuaLinkTarget alloc] init];
	target.url = url;
	button.target = target;
	button.action = @selector(onAction:);
	objc_setAssociatedObject(button, &kKeys[kTableSourceKey], target,
		OBJC_ASSOCIATION_RETAIN);
	[button sizeToFit];
	push_objc(L, button, "nsview");
	return 1;
}

static int bridge_action_button(lua_State *L) {
	const char *title = luaL_checkstring(L, 1);
	const char *subtitle = luaL_optstring(L, 2, "");
	const char *symbol = luaL_optstring(L, 3, "");
	const char *style = luaL_optstring(L, 4, "plain");
	const char *detail = luaL_optstring(L, 5, "");

	LuaActionButton *button = [[LuaActionButton alloc]
		initWithTitle:[NSString stringWithUTF8String:title]
			subtitle:[NSString stringWithUTF8String:subtitle]
			  symbol:[NSString stringWithUTF8String:symbol]
			  detail:[NSString stringWithUTF8String:detail]
			   style:[NSString stringWithUTF8String:style]];
	LuaReg *reg = lua_reg_opt(L, 6);
	if (reg) {
		lua_reg_store(button, &kKeys[kCallbackKey], reg);
		button.target = [LuaButtonTarget shared];
		button.action = @selector(onAction:);
	}
	push_objc(L, button, "nsview");
	return 1;
}


#pragma mark - Timer & spinner

static id lua_to_objc_recursive(lua_State *L, int idx);

static NSMutableDictionary *lua_table_to_dict(lua_State *L, int idx) {
	return (NSMutableDictionary *)lua_to_objc_recursive(L, idx);
}

/* Convert a Lua table (string or integer keys) to an ObjC collection.
 * String-keyed subtables become NSMutableDictionary, array-indexed ones
 * become NSMutableArray.  Scalar values retain their types.  This preserves
 * the tree structure needed by LuaOutlineViewSource. */
static id lua_to_objc_recursive(lua_State *L, int idx) {
	lua_pushvalue(L, idx);
	lua_pushnil(L);
	int firstKeyType = lua_next(L, -2) != 0 ? lua_type(L, -2) : LUA_TNIL;
	if (firstKeyType != LUA_TNIL) lua_pop(L, 2);  /* pop key+value */
	lua_pop(L, 1);  /* pop pushed copy */

	if (firstKeyType == LUA_TNIL) {
		/* Empty table — return empty dict */
		return [NSMutableDictionary dictionary];
	}

	if (firstKeyType == LUA_TNUMBER || firstKeyType == LUA_TSTRING) {
		BOOL isArray = (firstKeyType == LUA_TNUMBER);
		id result = isArray ? (id)[NSMutableArray array]
			: (id)[NSMutableDictionary dictionary];

		lua_pushvalue(L, idx);
		lua_pushnil(L);
		while (lua_next(L, -2) != 0) {
			id value = nil;
			if (lua_type(L, -1) == LUA_TTABLE) {
				value = lua_to_objc_recursive(L, lua_gettop(L));
			} else if (lua_isboolean(L, -1)) {
				value = @((BOOL)lua_toboolean(L, -1));
			} else if (lua_type(L, -1) == LUA_TNUMBER) {
				value = @(lua_tonumber(L, -1));
			} else {
				const char *str = lua_tostring(L, -1);
				value = str ? [NSString stringWithUTF8String:str] : @"";
			}

			if (isArray) {
				[(NSMutableArray *)result addObject:value];
			} else {
				const char *key = lua_tostring(L, -2);
				if (key) {
					[(NSMutableDictionary *)result
						setObject:value
						forKey:[NSString stringWithUTF8String:key]];
				}
			}
			lua_pop(L, 1);
		}
		lua_pop(L, 1);

		return result;
	}

	/* Not a table — shouldn't happen */
	return [NSMutableDictionary dictionary];
}

/* Test helper: the 1-based rows whose row view draws a horizontal rule.
 * Row views paint only inside a window, so tests read the decision itself. */
static int bridge_table_separator_rows(lua_State *L) {
	NSScrollView *sv = (NSScrollView *)check_view(L, 1);
	NSTableView *table = [sv isKindOfClass:NSScrollView.class] ? (NSTableView *)sv.documentView : (NSTableView *)sv;
	if (![table isKindOfClass:NSTableView.class]) return luaL_error(L, "table view expected");
	lua_newtable(L);
	lua_Integer count = 0;
	for (NSInteger row = 0; row < table.numberOfRows; row++) {
		NSTableRowView *rowView = [table rowViewAtRow:row makeIfNecessary:YES];
		if ([rowView isKindOfClass:LuaTableRowView.class] && ((LuaTableRowView *)rowView).drawsSeparator) {
			lua_pushinteger(L, row + 1);
			lua_rawseti(L, -2, ++count);
		}
	}
	return 1;
}

static int bridge_tableview(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	CGFloat width = luaL_checknumber(L, 2);
	CGFloat height = luaL_checknumber(L, 3);
	__block BOOL showsHeader = YES;
	__block BOOL bordered = NO;
	__block BOOL alternatingRows = YES;
	__block BOOL drawsBackground = YES;
	__block CGFloat rowHeight = 0;
	__block int gridLines = 0;
	__block NSString *tableStyle = nil;

	if (lua_istable(L, 4)) {
		TablePropParser propParsers[] = {
			{"header",          ^(lua_State *L, int idx) { showsHeader = lua_toboolean(L, idx); }},
			{"bordered",        ^(lua_State *L, int idx) { bordered = lua_toboolean(L, idx); }},
			{"alternatingRows", ^(lua_State *L, int idx) { alternatingRows = lua_toboolean(L, idx); }},
			{"drawsBackground", ^(lua_State *L, int idx) { drawsBackground = lua_toboolean(L, idx); }},
			{"rowHeight",       ^(lua_State *L, int idx) { rowHeight = luaL_checknumber(L, idx); }},
			{"gridLines",       ^(lua_State *L, int idx) {
				const char *g = lua_tostring(L, idx);
				gridLines = g ? (int)lookupNameValue([NSString stringWithUTF8String:g], GridLinesMap, 0) : 0;
			}},
			{"style",           ^(lua_State *L, int idx) {
				const char *s = lua_tostring(L, idx);
				tableStyle = s ? [NSString stringWithUTF8String:s] : nil;
			}},
			{NULL, nil}
		};
		for (TablePropParser *p = propParsers; p->key; p++) {
			lua_getfield(L, 4, p->key);
			if (!lua_isnil(L, -1)) p->apply(L, -1);
			lua_pop(L, 1);
		}
	}

	int ncols = (int)luaL_len(L, 1);

	NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
	NSInteger styleVal = lookupNameValue(tableStyle, TableStyleMap, -1);
	BOOL isSourceList = (styleVal == NSTableViewStyleSourceList);
	if (styleVal >= 0) tv.style = (NSTableViewStyle)styleVal;
	tv.headerView = showsHeader ? [[NSTableHeaderView alloc] init] : nil;
	tv.usesAlternatingRowBackgroundColors = isSourceList ? NO : alternatingRows;
	tv.gridStyleMask = (NSTableViewGridLineStyle)gridLines;
	tv.intercellSpacing = NSMakeSize(kTableIntercellSpacingH, kTableIntercellSpacingV);
	if (rowHeight > 0) tv.rowHeight = rowHeight;
	else if (isSourceList) tv.rowSizeStyle = NSTableViewRowSizeStyleDefault;
	if (!drawsBackground) tv.backgroundColor = NSColor.clearColor;
	tv.allowsColumnReordering = NO;
	tv.allowsColumnResizing = YES;
	CGFloat colW = ncols > 0 ? width / ncols : width;
	NSMutableArray *colSpecs = [NSMutableArray array];


	for (int i = 1; i <= ncols; i++) {
		lua_rawgeti(L, 1, i);
		NSDictionary *column = lua_to_objc_value(L, -1);
		lua_pop(L, 1);

		NSString *colId = column[@"id"];
		if (!colId) continue;

		NSString *colTitle = column[@"title"] ?: colId;
		NSString *colAlignment = column[@"alignment"];
		NSString *systemImage = column[@"systemImage"];
		BOOL sortable = [column[@"sortable"] boolValue];
		NSDictionary *cellSpec = [column[@"cell"] isKindOfClass:NSDictionary.class]
			? column[@"cell"] : nil;
		NSNumber *width = column[@"width"];
		NSNumber *minWidth = column[@"minWidth"];

		BOOL hasExplicitWidth = [width isKindOfClass:NSNumber.class];
		CGFloat requestedWidth = hasExplicitWidth
			? width.doubleValue : colW;
		CGFloat requestedMinWidth = [minWidth isKindOfClass:NSNumber.class]
			? minWidth.doubleValue : kTableColumnMinWidth;

		NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:colId];
		col.title = colTitle;
		col.width = requestedWidth;
		if (hasExplicitWidth) objc_setAssociatedObject(col, &kKeys[kColumnWidthKey],
			@(requestedWidth), OBJC_ASSOCIATION_RETAIN);
		col.minWidth = MAX(0, requestedMinWidth);
		NSTextAlignment alignment = colAlignment
			? (NSTextAlignment)lookupNameValue(colAlignment,
				AlignmentMap, NSTextAlignmentLeft)
			: NSTextAlignmentLeft;
		col.headerCell.alignment = alignment;
		objc_setAssociatedObject(col, &kKeys[kColumnAlignmentKey], @(alignment),
			OBJC_ASSOCIATION_RETAIN);
		objc_setAssociatedObject(col, &kKeys[kColumnSortableKey], @(sortable),
			OBJC_ASSOCIATION_RETAIN);
		if (systemImage) {
			objc_setAssociatedObject(col, &kKeys[kColumnSystemImageKey],
				systemImage, OBJC_ASSOCIATION_RETAIN);
		}
		if (cellSpec) {
			objc_setAssociatedObject(col, &kKeys[kColumnCellKey], cellSpec,
				OBJC_ASSOCIATION_RETAIN);
		}
		if (!hasExplicitWidth) {
			objc_setAssociatedObject(col, &kKeys[kColumnFlexKey],
				@1.0, OBJC_ASSOCIATION_RETAIN);
		}
		[tv addTableColumn:col];

		[colSpecs addObject:@{@"id": colId, @"title": col.title}];
	}
	/* Explicit widths are semantic constraints, not proportions. Our table
	 * source allocates only columns declared flexible; AppKit's uniform
	 * autoresizing would otherwise shrink fixed source-list columns whenever
	 * the viewport has spare width. */
	tv.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;

	LuaTableViewSource *src = [[LuaTableViewSource alloc] initWithTableView:tv
																   columns:colSpecs];
	src.owner = owner_for_state(L);

	NSScrollView *sv = [[LuaScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
	sv.clipsToBounds = YES;
	sv.contentView.clipsToBounds = YES;
	sv.documentView = tv;
	sv.hasVerticalScroller = YES;
	sv.autohidesScrollers = YES;
	sv.borderType = bordered ? NSBezelBorder : NSNoBorder;
	sv.drawsBackground = drawsBackground;
	if (isSourceList) {
		tv.backgroundColor = NSColor.clearColor;
		sv.drawsBackground = NO;
		sv.contentView.drawsBackground = NO;
	}

	objc_setAssociatedObject(sv, &kKeys[kFlexibleKey], @YES, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(sv, &kKeys[kTableSourceKey], src, OBJC_ASSOCIATION_RETAIN);
	push_objc(L, sv, "nsview");
	return 1;
}

static int bridge_glass_effect(lua_State *L) {
	NSView *content = check_view(L, 1);
	const char *styleName = luaL_optstring(L, 2, "regular");
	NSGlassEffectView *glass = [NSGlassEffectView new];
	if (strcmp(styleName, "clear") == 0)
		glass.style = NSGlassEffectViewStyleClear;
	else if (strcmp(styleName, "regular") != 0)
		return luaL_error(L, "glass style must be 'regular' or 'clear'");
	glass.cornerRadius = luaL_optnumber(L, 3, 0);
	glass.contentView = content;
	glass.frame = NSMakeRect(0, 0, content.fittingSize.width,
		content.fittingSize.height);
	push_objc(L, glass, "nsview");
	return 1;
}

static int bridge_glass_effect_container(lua_State *L) {
	NSView *content = check_view(L, 1);
	CGFloat spacing = (CGFloat)luaL_optnumber(L, 2, 0);
	if (spacing < 0) return luaL_error(L, "glass container spacing must be nonnegative");
	NSGlassEffectContainerView *container = [NSGlassEffectContainerView new];
	container.spacing = spacing;
	container.contentView = content;
	container.frame = NSMakeRect(0, 0, content.fittingSize.width,
		content.fittingSize.height);
	push_objc(L, container, "nsview");
	return 1;
}

/* The spinner is an overlay of the scroll view rather than part of the
 * document view, so its frame must follow the visible viewport when the
 * containing window or split pane is laid out. Center it in the table body,
 * below the native header, not in the scroll view's initial construction
 * frame. */
static void position_table_spinner(NSScrollView *sv) {
	NSProgressIndicator *spinner = objc_getAssociatedObject(
		sv, &kKeys[kTableSpinnerKey]);
	if (!spinner) return;

	NSRect visible = [sv convertRect:sv.contentView.bounds
							fromView:sv.contentView];
		NSTableView *table = (NSTableView *)sv.documentView;
		CGFloat headerHeight = [table isKindOfClass:[NSTableView class]]
			? table.headerView.frame.size.height : 0;
		CGFloat bodyHeight = MAX(0, visible.size.height - headerHeight);
		CGFloat sw = spinner.frame.size.width;
		CGFloat sh = spinner.frame.size.height;
		spinner.frame = NSMakeRect(
			NSMidX(visible) - sw / 2,
			NSMinY(visible) + headerHeight + (bodyHeight - sh) / 2,
			sw, sh);
}

static int bridge_toolbar_item(lua_State *L) {
	id obj = check_objc(L, 1);
	const char *identifier = luaL_checkstring(L, 2);
	if (![obj isKindOfClass:[NSWindow class]]) {
		return luaL_error(L, "ToolbarItem requires a window");
	}

	NSString *wanted = toolbar_item_identifier(
		[NSString stringWithUTF8String:identifier]);
	for (NSToolbarItem *item in ((NSWindow *)obj).toolbar.items) {
		if ([item.itemIdentifier isEqualToString:wanted]) {
			push_objc(L, item, "nsobject");
			return 1;
		}
	}

	lua_pushnil(L);
	return 1;
}

/* What a window update does to the toolbar: each autovalidating item asks
 * its validator whether it is enabled. Tests run without an event loop. */
static int bridge_validate_toolbar(lua_State *L) {
	NSWindow *window = lua_objc_check_object(L, 1, [NSWindow class], "Window");
	for (NSToolbarItem *item in window.toolbar.items)
		if (item.autovalidates) [item validate];
	return 0;
}

static int bridge_tableview_add(lua_State *L) {
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table or outline view");

	luaL_checktype(L, 2, LUA_TTABLE);
	NSMutableDictionary *row = lua_table_to_dict(L, 2);
	if ([src isKindOfClass:[LuaOutlineViewSource class]]) {
		[(LuaOutlineViewSource *)src addRootItem:row];
	} else {
		[(LuaTableViewSource *)src addRow:row];
	}
	table_rows_changed(obj);
	return 0;
}

static int bridge_tableview_remove(lua_State *L) {
	id obj = check_objc(L, 1);
	LuaTableViewSource *src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	int idx = (int)luaL_checkinteger(L, 2);
	[src removeRowAtIndex:(NSInteger)idx];
	table_rows_changed(obj);
	return 0;
}

static int bridge_tableview_clear(lua_State *L) {
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table or outline view");

	if ([src isKindOfClass:[LuaOutlineViewSource class]]) {
		[(LuaOutlineViewSource *)src clearAll];
	} else {
		[(LuaTableViewSource *)src clearRows];
	}
	table_rows_changed(obj);
	return 0;
}

static int bridge_tableview_replace(lua_State *L) {
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table or outline view");
	luaL_checktype(L, 2, LUA_TTABLE);

	NSMutableArray *rows = [NSMutableArray array];
	lua_Integer count = luaL_len(L, 2);
	for (lua_Integer index = 1; index <= count; index++) {
		lua_rawgeti(L, 2, index);
		if (lua_istable(L, -1)) {
			[rows addObject:lua_table_to_dict(L, lua_gettop(L))];
		}
		lua_pop(L, 1);
	}

	if ([src isKindOfClass:[LuaOutlineViewSource class]]) {
		[(LuaOutlineViewSource *)src replaceRootItems:rows];
	} else {
		[(LuaTableViewSource *)src replaceRows:rows];
	}
	table_rows_changed(obj);
	return 0;
}

static int bridge_table_show_loading(lua_State *L) {
	id obj = check_objc(L, 1);
	LuaTableViewSource *src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	NSScrollView *sv = (NSScrollView *)obj;
	NSProgressIndicator *spinner = objc_getAssociatedObject(sv, &kKeys[kTableSpinnerKey]);
	if (spinner) {
		[spinner startAnimation:nil];
		return 0;
	}

	spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, kLoadingSpinnerSize, kLoadingSpinnerSize)];
	spinner.style = NSProgressIndicatorStyleSpinning;
	spinner.controlSize = NSControlSizeRegular;
	spinner.displayedWhenStopped = NO;
	[spinner sizeToFit];
	spinner.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin
		| NSViewMinYMargin | NSViewMaxYMargin;

	objc_setAssociatedObject(sv, &kKeys[kTableSpinnerKey], spinner,
		OBJC_ASSOCIATION_RETAIN);
	[sv addSubview:spinner];
	position_table_spinner(sv);
	[spinner startAnimation:nil];
	table_rows_changed(sv);
	return 0;
}

static int bridge_table_hide_loading(lua_State *L) {
	id obj = check_objc(L, 1);
	LuaTableViewSource *src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	NSScrollView *sv = (NSScrollView *)obj;
	NSProgressIndicator *spinner = objc_getAssociatedObject(sv, &kKeys[kTableSpinnerKey]);
	if (spinner) {
		[spinner stopAnimation:nil];
		[spinner removeFromSuperview];
		objc_setAssociatedObject(sv, &kKeys[kTableSpinnerKey], nil,
			OBJC_ASSOCIATION_RETAIN);
		table_rows_changed(sv);
	}
	return 0;
}

static int bridge_table_column_widths(lua_State *L) {
	flush_pending_layout();
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	NSScrollView *sv = (NSScrollView *)obj;
	NSTableView *tv = (NSTableView *)sv.documentView;
	if (![tv isKindOfClass:[NSTableView class]]) return 0;

	lua_newtable(L);
	NSArray<NSTableColumn *> *columns = tv.tableColumns;
	for (NSUInteger i = 0; i < columns.count; i++) {
		NSTableColumn *col = columns[i];
		lua_newtable(L);
		lua_pushstring(L, col.identifier.UTF8String);
		lua_setfield(L, -2, "id");
		lua_pushnumber(L, col.width);
		lua_setfield(L, -2, "width");
		lua_pushnumber(L, col.minWidth);
		lua_setfield(L, -2, "minWidth");
		lua_rawseti(L, -2, (lua_Integer)(i + 1));
	}
	return 1;
}

// Native cell inspection for headless tests; NSTableView does not materialize
// visible rows without a window, so ask its real delegate for the cell.
static int bridge_table_cell(lua_State *L) {
	flush_pending_layout();
	NSScrollView *scroll = check_objc(L, 1);
	id source = objc_getAssociatedObject(scroll, &kKeys[kTableSourceKey]);
	if (!source) return luaL_error(L, "not a table view");
	NSTableView *table = (NSTableView *)scroll.documentView;
	NSInteger column = luaL_checkinteger(L, 2), row = luaL_checkinteger(L, 3);
	if (column < 0 || column >= table.tableColumns.count || row < 0 || row >= table.numberOfRows)
		return luaL_error(L, "table cell out of bounds");
	NSView *cell;
	if ([table isKindOfClass:NSOutlineView.class]) {
		NSOutlineView *outline = (NSOutlineView *)table;
		cell = [source outlineView:outline viewForTableColumn:table.tableColumns[column] item:[outline itemAtRow:row]];
	} else cell = [source tableView:table viewForTableColumn:table.tableColumns[column] row:row];
	[cell layoutSubtreeIfNeeded];
	push_objc(L, cell, "nsview");
	return 1;
}

static int bridge_press_column_button(lua_State *L) {
	NSScrollView *scroll = check_objc(L, 1);
	id source = objc_getAssociatedObject(scroll, &kKeys[kTableSourceKey]);
	if (!source) return luaL_error(L, "not a table view");
	NSTableView *table = (NSTableView *)scroll.documentView;
	NSInteger column = luaL_checkinteger(L, 2), row = luaL_checkinteger(L, 3);
	if (column < 0 || column >= (NSInteger)table.tableColumns.count || row < 0 || row >= table.numberOfRows)
		return luaL_error(L, "table cell out of bounds");
	NSView *cell = [source tableView:table viewForTableColumn:table.tableColumns[column] row:row];
	for (NSView *subview in cell.subviews) {
		if (![subview isKindOfClass:[NSButton class]]) continue;
		column_button_invoke(scroll, (NSButton *)subview);
		lua_pushboolean(L, 1);
		return 1;
	}
	lua_pushboolean(L, 0);
	return 1;
}

static int bridge_table_cell_frames(lua_State *L) {
	flush_pending_layout();
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	NSScrollView *sv = (NSScrollView *)obj;
	NSTableView *tv = (NSTableView *)sv.documentView;
	if (![tv isKindOfClass:[NSTableView class]]) return 0;

	NSInteger row = (NSInteger)luaL_optinteger(L, 2, 0);
	if (row < 0 || row >= tv.numberOfRows) {
		return luaL_error(L, "table row out of bounds");
	}

	lua_newtable(L);
	if ([tv isKindOfClass:NSOutlineView.class]) {
		NSRect disclosure = [(NSOutlineView *)tv frameOfOutlineCellAtRow:row];
		lua_pushnumber(L, NSMidY(disclosure));
		lua_setfield(L, -2, "disclosureMidY");
		lua_pushnumber(L, NSMaxX(disclosure));
		lua_setfield(L, -2, "disclosureMaxX");
		lua_pushnumber(L, NSMidY([tv rectOfRow:row]));
		lua_setfield(L, -2, "rowMidY");
	}
	NSArray<NSTableColumn *> *columns = tv.tableColumns;
	for (NSUInteger i = 0; i < columns.count; i++) {
		NSTableColumn *col = columns[i];
		NSRect frame = [tv frameOfCellAtColumn:(NSInteger)i row:row];
		lua_newtable(L);
		lua_pushstring(L, col.identifier.UTF8String);
		lua_setfield(L, -2, "id");
		lua_pushnumber(L, frame.origin.x);
		lua_setfield(L, -2, "x");
		lua_pushnumber(L, frame.size.width);
		lua_setfield(L, -2, "width");
		lua_pushnumber(L, NSMaxX(frame));
		lua_setfield(L, -2, "maxX");
		lua_rawseti(L, -2, (lua_Integer)(i + 1));
	}
	return 1;
}

/* Test-only geometry probe for the native loading overlay. */
static int bridge_table_spinner_frame(lua_State *L) {
	id obj = check_objc(L, 1);
	NSProgressIndicator *spinner = objc_getAssociatedObject(
		obj, &kKeys[kTableSpinnerKey]);
	if (!spinner) {
		lua_pushnil(L);
		return 1;
	}

	NSRect frame = spinner.frame;
	lua_newtable(L);
	lua_pushnumber(L, frame.origin.x);
	lua_setfield(L, -2, "x");
	lua_pushnumber(L, frame.origin.y);
	lua_setfield(L, -2, "y");
	lua_pushnumber(L, frame.size.width);
	lua_setfield(L, -2, "width");
	lua_pushnumber(L, frame.size.height);
	lua_setfield(L, -2, "height");
	return 1;
}


static int bridge_table_refresh(lua_State *L) {
	id obj = check_objc(L, 1);
	LuaTableViewSource *src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table view");

	LuaReg *reg = objc_getAssociatedObject(obj, &kKeys[kTableRefreshKey]);
	if (!lua_reg_push(reg)) { lua_pushboolean(L, 0); return 1; }
	lua_pushvalue(L, 1);
	if (!lua_isnoneornil(L, 2)) {
		lua_pushvalue(L, 2);
	} else {
		lua_pushnil(L);
	}
	lua_objc_pcall(L, 2, 0, "refresh");
	lua_pushboolean(L, 1);
	return 1;
}

static int bridge_table_select_row(lua_State *L) {
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table or outline view");
	NSTableView *table = (NSTableView *)((NSScrollView *)obj).documentView;

	if (lua_isnoneornil(L, 2)) {
		[table deselectAll:nil];
		return 0;
	}
	NSInteger row = (NSInteger)luaL_checkinteger(L, 2);
	if (row < 0 || row >= table.numberOfRows) return 0;
	/* `reveal` false selects in place: a selection that follows the pointer
	 * (a chart sector pointing at its row) must not scroll the page away
	 * from under it. */
	BOOL reveal = lua_isnoneornil(L, 3) || lua_toboolean(L, 3);
	[table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
		byExtendingSelection:NO];
	if (reveal) [table scrollRowToVisible:row];
	return 0;
}

static int bridge_table_activate_row(lua_State *L) {
	id obj = check_objc(L, 1);
	id src = objc_getAssociatedObject(obj, &kKeys[kTableSourceKey]);
	if (!src) return luaL_error(L, "not a table or outline view");
	NSScrollView *sv = (NSScrollView *)obj;
	NSTableView *table = (NSTableView *)sv.documentView;
	NSInteger row = (NSInteger)luaL_checkinteger(L, 2);
	if (row < 0 || row >= table.numberOfRows) return 0;
	[table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
		byExtendingSelection:NO];
	[table scrollRowToVisible:row];
	if ([src respondsToSelector:@selector(activateSelectedRow:)]) {
		[src activateSelectedRow:table];
	}
	return 0;
}
