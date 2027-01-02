static UIColor *lua_objc_uikit_system_color(const char *name);
#pragma mark - LuaTableViewSource (iOS UITableView)

/* What a row's columns after the first draw at its trailing edge: a curve
 * (`curve`), or a value over its second line (`secondary`), as the same
 * columns do in an AppKit table. Each column keeps its width, so values line
 * up down the list. */
@interface LuaTrailingColumns : UIStackView
- (void)showRow:(NSDictionary *)row columns:(NSArray *)columns;
@end

@implementation LuaTrailingColumns
+ (BOOL)includes:(NSDictionary *)column {
	return column[@"cell"][@"curve"] || column[@"cell"][@"secondary"];
}

- (instancetype)initWithColumns:(NSArray *)columns {
	self = [super initWithFrame:CGRectZero];
	if (!self) return nil;
	self.spacing = kTableTrailingSpacing;
	self.alignment = UIStackViewAlignmentCenter;
	CGFloat total = 0;
	for (NSDictionary *column in columns) {
		UIView *view;
		BOOL curve = column[@"cell"][@"curve"] != nil;
		if (curve) {
			LuaCurveView *line = [[LuaCurveView alloc] initWithFrame:CGRectZero];
			line.lineWidth = kTableCurveLineWidth;
			[line.heightAnchor constraintEqualToConstant:kTableCurveHeight].active = YES;
			view = line;
		} else {
			UIStackView *pair = [[UIStackView alloc] initWithFrame:CGRectZero];
			pair.axis = UILayoutConstraintAxisVertical;
			for (UIFontTextStyle style in @[UIFontTextStyleBody, UIFontTextStyleFootnote]) {
				UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
				label.font = [UIFont monospacedDigitSystemFontOfSize:[UIFont preferredFontForTextStyle:style].pointSize
					weight:[column[@"cell"][@"weight"] isEqual:@"semibold"] && pair.arrangedSubviews.count == 0
						? UIFontWeightSemibold : UIFontWeightRegular];
				label.textAlignment = NSTextAlignmentRight;
				label.adjustsFontSizeToFitWidth = YES;
				label.minimumScaleFactor = kTableTrailingMinimumScale;
				[pair addArrangedSubview:label];
			}
			view = pair;
		}
		CGFloat width = [column[@"width"] doubleValue] ?: (curve ? kTableCurveWidth : kTableTrailingWidth);
		[view.widthAnchor constraintEqualToConstant:width].active = YES;
		[self addArrangedSubview:view];
		total += width + (self.arrangedSubviews.count > 1 ? self.spacing : 0);
	}
	self.frame = CGRectMake(0, 0, total, kTableTrailingHeight);
	return self;
}

- (void)showRow:(NSDictionary *)row columns:(NSArray *)columns {
	[columns enumerateObjectsUsingBlock:^(NSDictionary *column, NSUInteger index, __unused BOOL *stop) {
		NSDictionary *spec = column[@"cell"];
		UIView *view = self.arrangedSubviews[index];
		if (spec[@"curve"]) {
			id values = row[spec[@"curve"]], color = spec[@"curveColor"] ? row[spec[@"curveColor"]] : nil;
			((LuaCurveView *)view).values = [values isKindOfClass:NSArray.class] ? values : @[];
			((LuaCurveView *)view).stroke = color ?: @"accent";
			return;
		}
		NSArray<UILabel *> *labels = (id)((UIStackView *)view).arrangedSubviews;
		labels[0].text = [row[column[@"id"]] description];
		labels[1].text = [row[spec[@"secondary"]] description];
		id color = spec[@"secondaryColor"] ? row[spec[@"secondaryColor"]] : nil;
		labels[1].textColor = [color length] ? lua_objc_uikit_system_color([color UTF8String]) : UIColor.secondaryLabelColor;
	}];
}
@end

@interface LuaTableViewSource : NSObject <UITableViewDataSource, UITableViewDelegate,
	UITableViewDragDelegate, UITableViewDropDelegate>
@property (nonatomic, strong) NSMutableArray *rows;
@property (nonatomic, strong) NSMutableArray *columns;
- (void)replaceRows:(NSArray *)rows;
@property (nonatomic, weak) UITableView *tableView;
@property (nonatomic, strong) LuaReg *moveReg;
@property (nonatomic, strong) LuaReg *selectionReg;
@property (nonatomic, strong) LuaReg *leadingSwipeReg;
@property (nonatomic, strong) LuaReg *trailingSwipeReg;
@property (nonatomic, copy) NSString *leadingSwipeTitle;
@property (nonatomic, copy) NSString *trailingSwipeTitle;
@property (nonatomic) BOOL leadingSwipeDestructive;
@property (nonatomic) BOOL trailingSwipeDestructive;
@property (nonatomic) BOOL leadingFullSwipe;
@property (nonatomic) BOOL trailingFullSwipe;
- (BOOL)invokeSwipeAtRow:(NSInteger)row leading:(BOOL)leading;
- (void)moveRowFrom:(NSInteger)from to:(NSInteger)to;
/* A `sourceList`: its selection is the content shown beside it, so it
 * outlives a reload and is not drawn while the list fills the screen. */
@property (nonatomic) BOOL sidebar;
@property (nonatomic) BOOL hidesSelection;
@property (nonatomic) NSInteger selectedRow;
@property (nonatomic, copy) NSArray *trailingColumns;
- (void)showSelection;
@end

@implementation LuaTableViewSource

- (instancetype)initWithTableView:(UITableView *)tv columns:(NSArray *)cols {
	self = [super init];
	if (self) {
		_tableView = tv;
		_columns = [cols mutableCopy];
		_rows = [NSMutableArray array];
		_selectedRow = -1;
		NSMutableArray *trailing = [NSMutableArray array];
		for (NSUInteger index = 1; index < cols.count; index++)
			if ([LuaTrailingColumns includes:cols[index]]) [trailing addObject:cols[index]];
		_trailingColumns = trailing;
		tv.dataSource = self;
		tv.delegate = self;
		[tv registerClass:[UITableViewCell class] forCellReuseIdentifier:@"cell"];
	}
	return self;
}

- (void)showSelection {
	NSIndexPath *shown = _tableView.indexPathForSelectedRow;
	BOOL selects = !_hidesSelection && _selectedRow >= 0 && _selectedRow < (NSInteger)_rows.count;
	if (selects && shown.row == _selectedRow && shown) return;
	if (shown) [_tableView deselectRowAtIndexPath:shown animated:_hidesSelection];
	if (selects) [_tableView selectRowAtIndexPath:[NSIndexPath indexPathForRow:_selectedRow inSection:0]
		animated:NO scrollPosition:UITableViewScrollPositionNone];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return (NSInteger)_rows.count;
}

- (BOOL)invokeSwipeAtRow:(NSInteger)row leading:(BOOL)leading {
	if (row < 0 || row >= (NSInteger)_rows.count) return NO;
	LuaReg *reg = leading ? self.leadingSwipeReg : self.trailingSwipeReg;
	lua_State *callL = lua_reg_live_state(reg);
	if (!callL || !lua_reg_push(reg)) return NO;
	push_objc(callL, self.tableView, "uiview");
	lua_pushinteger(callL, (lua_Integer)row + 1);
	lua_newtable(callL);
	NSDictionary *rowData = self.rows[(NSUInteger)row];
	for (NSString *key in rowData) {
		push_objc_value(callL, rowData[key]);
		lua_setfield(callL, -2, key.UTF8String);
	}
	return lua_objc_pcall(callL, 3, 0, "table row swipe") == LUA_OK;
}

- (UISwipeActionsConfiguration *)swipeConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
		leading:(BOOL)leading {
	if (indexPath.row < 0 || indexPath.row >= (NSInteger)_rows.count) return nil;
	LuaReg *reg = leading ? self.leadingSwipeReg : self.trailingSwipeReg;
	if (!lua_reg_live_state(reg)) return nil;
	NSString *title = leading ? self.leadingSwipeTitle : self.trailingSwipeTitle;
	BOOL destructive = leading ? self.leadingSwipeDestructive : self.trailingSwipeDestructive;
	BOOL fullSwipe = leading ? self.leadingFullSwipe : self.trailingFullSwipe;
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:
		(destructive ? UIContextualActionStyleDestructive : UIContextualActionStyleNormal)
		title:title ?: @"Action" handler:^(UIContextualAction *selected, UIView *sourceView,
		void (^completion)(BOOL)) {
		(void)selected; (void)sourceView;
		completion([self invokeSwipeAtRow:indexPath.row leading:leading]);
	}];
	UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	configuration.performsFirstActionWithFullSwipe = fullSwipe;
	return configuration;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
		leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	(void)tableView;
	return [self swipeConfigurationForRowAtIndexPath:indexPath leading:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
		trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	(void)tableView;
	return [self swipeConfigurationForRowAtIndexPath:indexPath leading:NO];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
	return lua_reg_live_state(_moveReg) != NULL;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
		 toIndexPath:(NSIndexPath *)destinationIndexPath {
	(void)tableView;
	[self moveRowFrom:sourceIndexPath.row to:destinationIndexPath.row];
}

- (void)moveRowFrom:(NSInteger)from to:(NSInteger)to {
	if (from < 0 || from >= (NSInteger)_rows.count || to < 0 || to >= (NSInteger)_rows.count || from == to) return;
	[self moveRowDataFrom:from to:to];
	[self notifyMoveFrom:from to:to];
}

- (void)moveRowDataFrom:(NSInteger)from to:(NSInteger)to {
	id moved = _rows[(NSUInteger)from];
	[_rows removeObjectAtIndex:(NSUInteger)from];
	[_rows insertObject:moved atIndex:(NSUInteger)to];
}

- (void)notifyMoveFrom:(NSInteger)from to:(NSInteger)to {
	lua_State *callL = lua_reg_live_state(_moveReg);
	if (!callL || !lua_reg_push(_moveReg)) return;
	push_objc(callL, self.tableView, "uiview");
	lua_pushinteger(callL, (lua_Integer)from + 1);
	lua_pushinteger(callL, (lua_Integer)to + 1);
	lua_objc_pcall(callL, 3, 0, "table row move");
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	if (indexPath.row < 0 || indexPath.row >= (NSInteger)_rows.count) return;
	_selectedRow = indexPath.row;
	LuaReg *reg = self.selectionReg;
	lua_State *callL = lua_reg_live_state(reg);
	if (!callL || !lua_reg_push(reg)) return;
	push_objc(callL, tableView, "uiview");
	lua_pushinteger(callL, (lua_Integer)indexPath.row + 1);
	lua_newtable(callL);
	NSDictionary *rowData = self.rows[(NSUInteger)indexPath.row];
	for (NSString *key in rowData) {
		push_objc_value(callL, rowData[key]);
		lua_setfield(callL, -2, key.UTF8String);
	}
	lua_objc_pcall(callL, 3, 0, "table row selection");
}

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView
		itemsForBeginningDragSession:(id<UIDragSession>)session
		atIndexPath:(NSIndexPath *)indexPath {
	(void)tableView; (void)session;
	if (!lua_reg_live_state(_moveReg) || indexPath.row >= (NSInteger)_rows.count) return @[];
	NSItemProvider *provider = [[NSItemProvider alloc] initWithObject:
		[NSString stringWithFormat:@"lua-objc-row-%ld", (long)indexPath.row]];
	UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:provider];
	item.localObject = self;
	return @[item];
}

- (UITableViewDropProposal *)tableView:(UITableView *)tableView
		dropSessionDidUpdate:(id<UIDropSession>)session
		withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
	(void)tableView; (void)destinationIndexPath;
	if (!lua_reg_live_state(_moveReg) || !session.localDragSession ||
		session.items.count != 1 || session.items.firstObject.localObject != self)
		return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
	return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove
		intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}

- (void)tableView:(UITableView *)tableView
		performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
	id<UITableViewDropItem> item = coordinator.items.firstObject;
	NSIndexPath *source = item.sourceIndexPath;
	if (!source || item.dragItem.localObject != self || source.row < 0 || source.row >= (NSInteger)_rows.count) return;
	NSInteger to = coordinator.destinationIndexPath
		? coordinator.destinationIndexPath.row : (NSInteger)_rows.count - 1;
	to = MIN(MAX(to, 0), (NSInteger)_rows.count - 1);
	if (source.row == to) return;
	NSIndexPath *destination = [NSIndexPath indexPathForRow:to inSection:0];
	[tableView performBatchUpdates:^{
		[self moveRowDataFrom:source.row to:to];
		[tableView moveRowAtIndexPath:source toIndexPath:destination];
	} completion:nil];
	[coordinator dropItem:item.dragItem toRowAtIndexPath:destination];
	[self notifyMoveFrom:source.row to:to];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
		 cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	LUA_OBJC_PERF_BEGIN("uikit.cell.dequeue", signpost);
	NSDictionary *rowData = _rows[indexPath.row];
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"
														   forIndexPath:indexPath];

	NSMutableArray *leading = [_columns mutableCopy];
	[leading removeObjectsInArray:_trailingColumns];
	NSArray *keys = [leading valueForKey:@"id"];
	NSMutableArray *values = [NSMutableArray array];
	for (NSString *key in keys) {
		id val = rowData[key];
		[values addObject:val ? [val description] : @""];
	}
	UIListContentConfiguration *content = cell.defaultContentConfiguration;
	// A `section` row is the AppKit group-row header; reused cells reset the
	// header styling before showing an ordinary row.
	id section = rowData[@"section"];
	BOOL isSection = [section respondsToSelector:@selector(boolValue)] && [section boolValue];
	BOOL hasTrailing = NO;
	for (NSDictionary *column in _trailingColumns)
		hasTrailing = hasTrailing || (!isSection && [[rowData[column[@"id"]] description] length] > 0
			&& !column[@"cell"][@"curve"]);
	LuaTrailingColumns *trailing = [cell.accessoryView isKindOfClass:LuaTrailingColumns.class]
		? (LuaTrailingColumns *)cell.accessoryView : nil;
	if (hasTrailing) {
		if (!trailing) trailing = [[LuaTrailingColumns alloc] initWithColumns:_trailingColumns];
		[trailing showRow:rowData columns:_trailingColumns];
	}
	if (_trailingColumns.count) cell.accessoryView = hasTrailing ? trailing : nil;
	if (self.sidebar) {
		UIBackgroundConfiguration *background = [UIBackgroundConfiguration listCellConfiguration];
		background.cornerRadius = kSidebarSelectionRadius;
		background.backgroundInsets = kSidebarSelectionInsets;
		cell.backgroundConfiguration = background;
	}
	if (isSection) {
		id title = rowData[@"title"] ?: rowData[@"name"];
		content.text = title ? [title description] : @"";
		content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
		content.textProperties.color = UIColor.secondaryLabelColor;
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
	} else {
		content.text = [values componentsJoinedByString:@"  "];
		content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
		content.textProperties.color = UIColor.labelColor;
		/* The first column's cell keys name row fields, as on AppKit: a
		 * symbol beside the text (`image`, tinted by `imageColor`) and a
		 * secondary line beneath it (`secondary`). */
		NSDictionary *cellSpec = _columns.firstObject[@"cell"];
		if ([cellSpec[@"weight"] isEqual:@"semibold"])
			content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
		NSString *imageKey = cellSpec[@"image"];
		id symbol = imageKey ? rowData[imageKey] : nil;
		NSString *pathKey = cellSpec[@"imagePath"];
		id path = pathKey ? rowData[pathKey] : nil;
		if ([path isKindOfClass:NSString.class] && [path length])
			content.image = [UIImage imageWithContentsOfFile:path];
		if (!content.image && [symbol isKindOfClass:NSString.class] && [symbol length]) {
			content.image = [UIImage systemImageNamed:symbol];
			NSString *colorKey = cellSpec[@"imageColor"];
			id color = colorKey ? rowData[colorKey] : nil;
			content.imageProperties.tintColor = [color isKindOfClass:NSString.class]
				? lua_objc_uikit_system_color([color UTF8String]) : nil;
		}
		CGFloat imageSize = [cellSpec[@"imageSize"] doubleValue];
		if (content.image && imageSize > 0) {
			content.imageProperties.maximumSize = CGSizeMake(imageSize, imageSize);
			content.imageProperties.reservedLayoutSize = CGSizeMake(imageSize, imageSize);
		}
		NSString *secondaryKey = cellSpec[@"secondary"];
		id secondary = secondaryKey ? rowData[secondaryKey] : nil;
		content.secondaryText = [secondary isKindOfClass:NSString.class] && [secondary length] ? secondary : nil;
		content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
		content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
		/* A row of fixed height centers its two lines in that height; the
		 * default margins are meant for a row that grows to fit them. */
		if (tableView.rowHeight > 0 && content.secondaryText) {
			NSDirectionalEdgeInsets margins = content.directionalLayoutMargins;
			margins.top = margins.bottom = kTableFixedRowMargin;
			content.directionalLayoutMargins = margins;
			content.textToSecondaryTextVerticalPadding = 0;
			content.textProperties.numberOfLines = 1;
			content.secondaryTextProperties.numberOfLines = 1;
		}
		cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	}
	cell.contentConfiguration = content;
	LUA_OBJC_PERF_END("uikit.cell.dequeue", signpost);
	return cell;
}

- (void)addRow:(NSDictionary *)row {
	[_rows addObject:row];
	NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)_rows.count - 1 inSection:0];
	[_tableView insertRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)removeRowAtIndex:(NSInteger)index {
	if (index < 0 || index >= (NSInteger)_rows.count) return;
	[_rows removeObjectAtIndex:(NSUInteger)index];
	NSIndexPath *ip = [NSIndexPath indexPathForRow:index inSection:0];
	[_tableView deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)clearRows {
	[_rows removeAllObjects];
	[_tableView reloadData];
}

- (void)replaceRows:(NSArray *)rows {
	if ([_rows isEqualToArray:rows]) return;
	[_rows setArray:rows];
	[_tableView reloadData];
	if (self.sidebar) [self showSelection];
}

@end

/* Every sidebar list in `view` draws its selection, or hides it. */
static void uikit_sync_sidebar_selection(UIView *view, BOOL hidden) {
	LuaTableViewSource *source = objc_getAssociatedObject(view, &kTableSourceKey);
	if (source.sidebar) {
		source.hidesSelection = hidden;
		[source showSelection];
		return;
	}
	for (UIView *child in view.subviews) uikit_sync_sidebar_selection(child, hidden);
}
