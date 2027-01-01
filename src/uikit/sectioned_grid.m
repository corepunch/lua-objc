#pragma mark - Sectioned collection

static NSString *const kSectionedGridCell = @"sectionedGridCell";
static const NSInteger kSectionedGridColumns = 3;
static const CGFloat kSectionedGridGap = 2;

static UICollectionViewLayoutAttributes *sectioned_grid_fitting_attributes(
		UIView *view, UICollectionViewLayoutAttributes *attributes) {
	CGFloat width = attributes.size.width;
	if (!view || width <= 0) return attributes;
	CGFloat height = measure_size(view, CGSizeMake(width, CGFLOAT_MAX)).height;
	if (!isfinite(height) || height <= 0) return attributes;
	height = ceil(height);
	if (height == attributes.size.height) return attributes;
	UICollectionViewLayoutAttributes *fitted = [attributes copy];
	fitted.size = CGSizeMake(width, height);
	return fitted;
}

@interface LuaSectionedGridRow : LuaLazyCollectionCell
@end

@implementation LuaSectionedGridRow
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
	return sectioned_grid_fitting_attributes(self.hostedView, attributes);
}
@end

@interface LuaSectionedGridHeader : UICollectionReusableView
@property(nonatomic, strong) UIView *hostedView;
@end

@implementation LuaSectionedGridHeader
- (void)setHostedView:(UIView *)view {
	[_hostedView removeFromSuperview];
	_hostedView = view;
	if (view) [self addSubview:view];
	[self setNeedsLayout];
}
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
	return sectioned_grid_fitting_attributes(_hostedView, attributes);
}
- (void)layoutSubviews {
	[super layoutSubviews];
	if (!_hostedView) return;
	_hostedView.frame = self.bounds;
	layout_recursive(_hostedView, self.bounds.size.width);
}
@end

@interface LuaSectionedGrid : UICollectionView <UICollectionViewDataSource, UICollectionViewDelegate>
@property(nonatomic, copy) NSArray<NSNumber *> *counts;
@property(nonatomic) NSInteger columns;
@property(nonatomic) CGFloat gap;
@property(nonatomic) CGFloat horizontalInset;
@property(nonatomic) NSInteger startingPage;
@property(nonatomic) BOOL balancesRows;
@property(nonatomic, weak) UILabel *compactTitle;
@property(nonatomic) CGFloat fadeStart;
@property(nonatomic) CGFloat fadeDistance;
@property(nonatomic) CGFloat headerHeight;
@property(nonatomic) CGFloat firstHeaderHeight;
@property(nonatomic) CGFloat estimatedRowHeight;
@property(nonatomic, strong) NSIndexPath *pendingAnchor;
@property(nonatomic) CGFloat pendingAnchorOffset;
@property(nonatomic, strong) LuaReg *itemFactory;
@property(nonatomic, strong) LuaReg *headerFactory;
@property(nonatomic, strong) LuaReg *activate;
@property(nonatomic, strong) LuaReg *hold;
@property(nonatomic, strong) LuaReg *onPage;
@property(nonatomic, strong) LuaReg *onSettled;
- (void)longPress:(UILongPressGestureRecognizer *)gesture;
- (void)replaceCounts:(NSArray<NSNumber *> *)counts anchor:(NSIndexPath *)anchor offset:(CGFloat)offset;
- (void)removeItems:(NSArray<NSIndexPath *> *)items sections:(NSIndexSet *)sections counts:(NSArray<NSNumber *> *)counts;
- (void)appendSections:(NSArray<NSNumber *> *)counts;
@end

static UIView *sectioned_grid_content(LuaReg *factory, NSIndexPath *indexPath, BOOL *selected) {
	BOOL header = selected == NULL;
	lua_State *L = lua_reg_live_state(factory);
	if (!L || !lua_reg_push(factory)) return nil;
	lua_pushinteger(L, indexPath.section + 1);
	if (!header) lua_pushinteger(L, indexPath.item + 1);
	if (lua_objc_pcall(L, header ? 1 : 2, header ? 1 : 2, "sectioned grid factory") != LUA_OK) return nil;
	if (selected) {
		*selected = lua_isboolean(L, -1) && lua_toboolean(L, -1);
		lua_pop(L, 1);
	}
	ObjCRef *ref = lua_objc_test_ref(L, -1);
	id result = ref ? (__bridge id)ref->ptr : nil;
	if (![result isKindOfClass:UIView.class]) {
		fprintf(stderr, "sectioned grid factory must return a view\n");
		result = nil;
	}
	lua_pop(L, 1);
	return result;
}

static void sectioned_grid_notify(LuaReg *callback, NSIndexPath *indexPath, const char *context) {
	lua_State *L = lua_reg_live_state(callback);
	if (!L || !lua_reg_push(callback)) return;
	if (indexPath) {
		lua_pushinteger(L, indexPath.section + 1);
		lua_pushinteger(L, indexPath.item + 1);
	}
	lua_objc_pcall(L, indexPath ? 2 : 0, 0, context);
}

static CGFloat sectioned_grid_clamp_offset(CGFloat offset, CGFloat length, CGFloat viewport,
		CGFloat leading, CGFloat trailing) {
	return MIN(MAX(offset, -leading), MAX(-leading, length - viewport + trailing));
}

@implementation LuaSectionedGrid
- (NSInteger)numberOfSectionsInCollectionView:(__unused UICollectionView *)collectionView {
	return self.counts.count;
}
- (NSInteger)collectionView:(__unused UICollectionView *)collectionView
		numberOfItemsInSection:(NSInteger)section {
	return self.counts[section].integerValue;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
		cellForItemAtIndexPath:(NSIndexPath *)indexPath {
	LuaLazyCollectionCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:kSectionedGridCell
		forIndexPath:indexPath];
	BOOL selected = NO;
	cell.hostedView = sectioned_grid_content(self.itemFactory, indexPath, &selected);
	cell.accessibilityLabel = cell.hostedView.accessibilityLabel;
	cell.isAccessibilityElement = cell.accessibilityLabel.length > 0;
	cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
	return cell;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
		viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath {
	LuaSectionedGridHeader *header = [collectionView dequeueReusableSupplementaryViewOfKind:kind
		withReuseIdentifier:kind forIndexPath:indexPath];
	header.hostedView = sectioned_grid_content(self.headerFactory, indexPath, NULL);
	return header;
}
- (void)collectionView:(__unused UICollectionView *)collectionView
		didEndDisplayingCell:(LuaLazyCollectionCell *)cell forItemAtIndexPath:(__unused NSIndexPath *)indexPath {
	cell.hostedView = nil;
}
- (void)collectionView:(__unused UICollectionView *)collectionView
		didEndDisplayingSupplementaryView:(LuaSectionedGridHeader *)header
		forElementOfKind:(__unused NSString *)elementKind atIndexPath:(__unused NSIndexPath *)indexPath {
	header.hostedView = nil;
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
	[collectionView deselectItemAtIndexPath:indexPath animated:NO];
	sectioned_grid_notify(self.activate, indexPath, "sectioned grid activation");
}
- (void)longPress:(UILongPressGestureRecognizer *)gesture {
	if (gesture.state != UIGestureRecognizerStateBegan) return;
	NSIndexPath *indexPath = [self indexPathForItemAtPoint:[gesture locationInView:self]];
	if (indexPath) sectioned_grid_notify(self.hold, indexPath, "sectioned grid hold");
}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
	if (!self.compactTitle) return;
	CGFloat y = scroll.contentOffset.y + scroll.adjustedContentInset.top;
	self.compactTitle.alpha = self.fadeDistance > 0 ? MIN(1, MAX(0, (y - self.fadeStart) / self.fadeDistance)) : 1;
}
- (void)scrollSettled {
	if (self.pagingEnabled && self.onPage) {
		CGPoint center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
		NSIndexPath *indexPath = [self indexPathForItemAtPoint:center];
		if (indexPath) sectioned_grid_notify(self.onPage, indexPath, "sectioned grid page");
	}
	sectioned_grid_notify(self.onSettled, nil, "sectioned grid scroll");
}
- (void)scrollViewDidEndDragging:(__unused UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
	if (!decelerate) [self scrollSettled];
}
- (void)scrollViewDidEndDecelerating:(__unused UIScrollView *)scrollView {
	[self scrollSettled];
}
- (void)scrollViewDidEndScrollingAnimation:(__unused UIScrollView *)scrollView {
	[self scrollSettled];
}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	if (self.window && self.pendingAnchor) [self setNeedsLayout];
}
- (void)layoutSubviews {
	if (!self.pagingEnabled) {
		CGFloat bottomInset = uikit_scroll_bottom_inset(self);
		if (self.contentInset.bottom != bottomInset) {
			self.contentInset = UIEdgeInsetsMake(0, 0, bottomInset, 0);
			self.verticalScrollIndicatorInsets = self.contentInset;
		}
	}
	[super layoutSubviews];
	if (!self.window || self.bounds.size.width <= 0) return;
	if (!self.pagingEnabled) {
		NSIndexPath *anchor = self.pendingAnchor;
		if (!anchor || self.bounds.size.height <= 0) return;
		UICollectionViewLayoutAttributes *attributes = [self layoutAttributesForItemAtIndexPath:anchor];
		if (!attributes) return;
		UIEdgeInsets inset = self.adjustedContentInset;
		CGPoint offset = self.contentOffset;
		offset.y = sectioned_grid_clamp_offset(CGRectGetMinY(attributes.frame) - inset.top - self.pendingAnchorOffset,
			self.contentSize.height, self.bounds.size.height, inset.top, inset.bottom);
		self.pendingAnchor = nil;
		if (!CGPointEqualToPoint(self.contentOffset, offset)) [self setContentOffset:offset animated:NO];
		return;
	}
	if (self.startingPage < 1) return;
	NSInteger page = self.startingPage;
	NSIndexPath *last = nil;
	for (NSUInteger section = 0; section < self.counts.count; section++) {
		NSInteger count = self.counts[section].integerValue;
		if (count <= 0) continue;
		last = [NSIndexPath indexPathForItem:MIN(page, count) - 1 inSection:section];
		if (page <= count) break;
		page -= count;
	}
	if (!last || ![self layoutAttributesForItemAtIndexPath:last]) return;
	self.startingPage = 0;
	[self scrollToItemAtIndexPath:last atScrollPosition:UICollectionViewScrollPositionLeft animated:NO];
}
- (void)replaceCounts:(NSArray<NSNumber *> *)counts anchor:(NSIndexPath *)anchor offset:(CGFloat)anchorOffset {
	CGPoint offset = self.contentOffset;
	BOOL initialPagePending = self.pagingEnabled && self.startingPage > 0;
	if (anchor) {
		self.pendingAnchor = anchor;
		self.pendingAnchorOffset = anchorOffset;
	} else {
		// A size-only reload can arrive before the first attached layout.
		NSIndexPath *pending = self.pendingAnchor;
		if (pending && ((NSUInteger)pending.section >= counts.count ||
			pending.item >= counts[pending.section].integerValue)) self.pendingAnchor = nil;
	}
	BOOL anchorPending = self.pendingAnchor != nil;
	self.counts = counts;
	// Keep the old cell content until its replacement has taken over its images.
	__attribute__((objc_precise_lifetime)) NSArray *replaced = [self.visibleCells valueForKey:@"hostedView"];
	[self.collectionViewLayout invalidateLayout];
	[self reloadData];
	if (!self.window) return;
	[self layoutIfNeeded];
	if (initialPagePending || anchorPending) return;
	UIEdgeInsets inset = self.adjustedContentInset;
	offset.x = sectioned_grid_clamp_offset(offset.x, self.contentSize.width, self.bounds.size.width, inset.left, inset.right);
	offset.y = sectioned_grid_clamp_offset(offset.y, self.contentSize.height, self.bounds.size.height, inset.top, inset.bottom);
	if (!CGPointEqualToPoint(self.contentOffset, offset)) self.contentOffset = offset;
}
// UIKit fades the removed items and slides the rest into place. onSettled
// reports the end, so the owner can hold other reloads until then.
- (void)removeItems:(NSArray<NSIndexPath *> *)items sections:(NSIndexSet *)sections counts:(NSArray<NSNumber *> *)counts {
	if (!self.window || CGRectIsEmpty(self.bounds)) {
		[self replaceCounts:counts anchor:nil offset:0];
		sectioned_grid_notify(self.onSettled, nil, "sectioned grid removal");
		return;
	}
	self.pendingAnchor = nil;
	[self layoutIfNeeded];
	__weak LuaSectionedGrid *weakGrid = self;
	[self performBatchUpdates:^{
		self.counts = counts;
		[self deleteItemsAtIndexPaths:items];
		[self deleteSections:sections];
	} completion:^(__unused BOOL finished) {
		sectioned_grid_notify(weakGrid.onSettled, nil, "sectioned grid removal");
	}];
}
// Cells on screen, a scroll and a touch in progress are left alone.
- (void)appendSections:(NSArray<NSNumber *> *)counts {
	if (!self.window || CGRectIsEmpty(self.bounds)) {
		[self replaceCounts:counts anchor:nil offset:0];
		return;
	}
	[self layoutIfNeeded];
	NSIndexSet *added = [NSIndexSet indexSetWithIndexesInRange:
		NSMakeRange(self.counts.count, counts.count - self.counts.count)];
	[UIView performWithoutAnimation:^{
		[self performBatchUpdates:^{
			self.counts = counts;
			[self insertSections:added];
		} completion:nil];
	}];
}
@end

static NSCollectionLayoutGroup *sectioned_grid_row(NSInteger columns, CGFloat width, CGFloat gap) {
	CGFloat side = MAX(kLazyMinimumItemWidth, width / columns);
	NSCollectionLayoutSize *itemSize = [NSCollectionLayoutSize
		sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1.0 / columns]
		heightDimension:[NSCollectionLayoutDimension fractionalHeightDimension:1]];
	NSCollectionLayoutSize *rowSize = [NSCollectionLayoutSize
		sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
		heightDimension:[NSCollectionLayoutDimension absoluteDimension:side]];
	NSCollectionLayoutItem *item = [NSCollectionLayoutItem itemWithLayoutSize:itemSize];
	CGFloat half = gap / 2;
	item.contentInsets = NSDirectionalEdgeInsetsMake(half, half, half, half);
	return [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:rowSize repeatingSubitem:item count:columns];
}

static NSCollectionLayoutSection *sectioned_grid_section(LuaSectionedGrid *grid, NSInteger index,
		id<NSCollectionLayoutEnvironment> environment) {
	CGSize size = environment.container.effectiveContentSize;
	if (grid.pagingEnabled) {
		NSCollectionLayoutSize *pageSize = [NSCollectionLayoutSize
			sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
			heightDimension:[NSCollectionLayoutDimension fractionalHeightDimension:1]];
		NSCollectionLayoutGroup *page = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:pageSize
			subitems:@[[NSCollectionLayoutItem itemWithLayoutSize:pageSize]]];
		return [NSCollectionLayoutSection sectionWithGroup:page];
	}

	NSInteger columns = grid.columns;
	if (UIContentSizeCategoryIsAccessibilityCategory(environment.traitCollection.preferredContentSizeCategory))
		columns = MIN(columns, 2);
	CGFloat width = MAX(kLazyMinimumItemWidth, size.width - 2 * grid.horizontalInset);
	NSInteger remaining = grid.counts[index].integerValue;
	NSCollectionLayoutGroup *group;
	if (grid.estimatedRowHeight > 0) {
		NSCollectionLayoutSize *rowSize = [NSCollectionLayoutSize
			sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
			heightDimension:[NSCollectionLayoutDimension estimatedDimension:grid.estimatedRowHeight]];
		group = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:rowSize
			subitems:@[[NSCollectionLayoutItem itemWithLayoutSize:rowSize]]];
	} else if (grid.balancesRows && remaining > 0) {
		NSMutableArray<NSCollectionLayoutGroup *> *rows = [NSMutableArray new];
		CGFloat height = 0;
		while (remaining > 0) {
			// Four related items read as two pairs rather than as three plus a full-width item.
			NSInteger count = columns == 3 && remaining == 4 ? 2 : MIN(columns, remaining);
			NSCollectionLayoutGroup *row = sectioned_grid_row(count, width, grid.gap);
			height += row.layoutSize.heightDimension.dimension;
			[rows addObject:row];
			remaining -= count;
		}
		NSCollectionLayoutSize *groupSize = [NSCollectionLayoutSize
			sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
			heightDimension:[NSCollectionLayoutDimension absoluteDimension:height]];
		group = [NSCollectionLayoutGroup verticalGroupWithLayoutSize:groupSize subitems:rows];
	} else {
		group = sectioned_grid_row(columns, width, grid.gap);
	}
	NSCollectionLayoutSection *section = [NSCollectionLayoutSection sectionWithGroup:group];
	if (grid.estimatedRowHeight > 0) section.interGroupSpacing = grid.gap;
	section.contentInsets = NSDirectionalEdgeInsetsMake(0, grid.horizontalInset, grid.balancesRows ? grid.gap : 0, grid.horizontalInset);
	section.supplementaryContentInsetsReference = UIContentInsetsReferenceNone;
	CGFloat headerHeight = index == 0 ? grid.firstHeaderHeight : grid.headerHeight;
	if (grid.headerFactory && headerHeight > 0) {
		NSCollectionLayoutSize *headerSize = [NSCollectionLayoutSize
			sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
			heightDimension:[NSCollectionLayoutDimension estimatedDimension:headerHeight]];
		section.boundarySupplementaryItems = @[[NSCollectionLayoutBoundarySupplementaryItem
			boundarySupplementaryItemWithLayoutSize:headerSize elementKind:UICollectionElementKindSectionHeader
			alignment:NSRectAlignmentTop]];
	}
	return section;
}

static int bridge_sectioned_grid(lua_State *L) {
	NSInteger columns = luaL_optinteger(L, 1, kSectionedGridColumns);
	CGFloat gap = luaL_optnumber(L, 2, kSectionedGridGap);
	CGFloat inset = luaL_optnumber(L, 3, 0);
	BOOL paging = lua_toboolean(L, 4);
	NSInteger startingPage = luaL_optinteger(L, 5, 1);
	BOOL balancesRows = lua_toboolean(L, 6);
	CGFloat headerHeight = luaL_optnumber(L, 7, 0);
	CGFloat firstHeaderHeight = luaL_optnumber(L, 8, headerHeight);
	CGFloat estimatedRowHeight = luaL_optnumber(L, 15, 0);
	if (columns < 1 || startingPage < 1 || !isfinite(gap) || gap < 0 || !isfinite(inset) || inset < 0
		|| !isfinite(headerHeight) || headerHeight < 0 || !isfinite(firstHeaderHeight) || firstHeaderHeight < 0
		|| !isfinite(estimatedRowHeight) || estimatedRowHeight < 0) {
		return luaL_error(L, "invalid sectioned grid dimensions");
	}
	if (estimatedRowHeight > 0 && (columns != 1 || paging || balancesRows)) {
		return luaL_argerror(L, 15, "estimatedRowHeight requires one column without paging or row balancing");
	}
	luaL_checktype(L, 9, LUA_TFUNCTION);
	for (int index = 10; index <= 14; index++) {
		if (!lua_isnoneornil(L, index)) luaL_checktype(L, index, LUA_TFUNCTION);
	}

	__block __weak LuaSectionedGrid *weakGrid;
	UICollectionViewCompositionalLayoutConfiguration *configuration = [UICollectionViewCompositionalLayoutConfiguration new];
	configuration.contentInsetsReference = UIContentInsetsReferenceNone;
	configuration.scrollDirection = paging ? UICollectionViewScrollDirectionHorizontal : UICollectionViewScrollDirectionVertical;
	UICollectionViewCompositionalLayout *layout = [[UICollectionViewCompositionalLayout alloc]
		initWithSectionProvider:^NSCollectionLayoutSection *(NSInteger index, id<NSCollectionLayoutEnvironment> environment) {
			LuaSectionedGrid *grid = weakGrid;
			if (!grid || (NSUInteger)index >= grid.counts.count) return nil;
			return sectioned_grid_section(grid, index, environment);
		} configuration:configuration];
	LuaSectionedGrid *grid = [[LuaSectionedGrid alloc] initWithFrame:CGRectMake(0, 0, kLazyCollectionWidth, kLazyCollectionHeight)
		collectionViewLayout:layout];
	weakGrid = grid;
	grid.counts = @[];
	grid.columns = columns;
	grid.gap = gap;
	grid.horizontalInset = inset;
	grid.pagingEnabled = paging;
	grid.startingPage = startingPage;
	grid.balancesRows = balancesRows;
	grid.headerHeight = headerHeight;
	grid.firstHeaderHeight = firstHeaderHeight;
	grid.estimatedRowHeight = estimatedRowHeight;
	grid.itemFactory = lua_reg_opt(L, 9);
	grid.headerFactory = lua_reg_opt(L, 10);
	grid.activate = lua_reg_opt(L, 11);
	grid.hold = lua_reg_opt(L, 12);
	grid.onPage = lua_reg_opt(L, 13);
	grid.onSettled = lua_reg_opt(L, 14);
	grid.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
	grid.showsHorizontalScrollIndicator = NO;
	grid.showsVerticalScrollIndicator = !paging;
	grid.backgroundColor = UIColor.clearColor;
	grid.prefetchingEnabled = NO;
	grid.dataSource = grid;
	grid.delegate = grid;
	Class cellClass = estimatedRowHeight > 0 ? LuaSectionedGridRow.class : LuaLazyCollectionCell.class;
	[grid registerClass:cellClass forCellWithReuseIdentifier:kSectionedGridCell];
	[grid registerClass:LuaSectionedGridHeader.class forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
		withReuseIdentifier:UICollectionElementKindSectionHeader];
	if (grid.hold) {
		[grid addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
			initWithTarget:grid action:@selector(longPress:)]];
	}
	push_objc(L, grid, "uiview");
	return 1;
}

// UIKit owns the title container's transition. Only fade its label as the
// heading scrolls away, without delivering per-frame callbacks to Lua.
static int bridge_set_grid_title(lua_State *L) {
	LuaSectionedGrid *grid = lua_objc_check_object(L, 1, LuaSectionedGrid.class, "SectionedGrid");
	UINavigationItem *item = check_view_controller(L, 2).navigationItem;
	NSString *title = @(luaL_checkstring(L, 3));
	CGFloat start = luaL_checknumber(L, 4), distance = luaL_checknumber(L, 5);
	luaL_argcheck(L, isfinite(start) && isfinite(distance) && distance >= 0, 5, "invalid title fade range");
	UILabel *label = grid.compactTitle;
	if (!label || label.superview != item.titleView) {
		UIView *container = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, kGridTitleSize}];
		label = [[UILabel alloc] initWithFrame:container.bounds];
		label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
		label.textAlignment = NSTextAlignmentCenter;
		label.font = [UIFont systemFontOfSize:kGridTitleFontSize weight:UIFontWeightSemibold];
		label.adjustsFontSizeToFitWidth = YES;
		label.minimumScaleFactor = kGridTitleMinimumScale;
		[container addSubview:label];
		item.titleView = container;
		grid.compactTitle = label;
	}
	label.text = title;
	label.accessibilityLabel = item.title;
	grid.fadeStart = start;
	grid.fadeDistance = distance;
	[grid scrollViewDidScroll:grid];
	return 0;
}

static NSArray<NSNumber *> *sectioned_grid_check_counts(lua_State *L, int index) {
	luaL_checktype(L, index, LUA_TTABLE);
	lua_Integer sections = lua_rawlen(L, index);
	NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:sections];
	for (lua_Integer section = 1; section <= sections; section++) {
		lua_rawgeti(L, index, section);
		int valid;
		lua_Integer count = lua_tointegerx(L, -1, &valid);
		lua_pop(L, 1);
		if (!valid || count < 0) luaL_argerror(L, index, "expected nonnegative integer section sizes");
		[counts addObject:@(count)];
	}
	return counts;
}

static int bridge_reload_grid(lua_State *L) {
	LuaSectionedGrid *grid = lua_objc_check_object(L, 1, LuaSectionedGrid.class, "SectionedGrid");
	NSArray<NSNumber *> *counts = sectioned_grid_check_counts(L, 2);
	lua_Integer sections = counts.count;
	NSIndexPath *anchor = nil;
	CGFloat offset = 0;
	if (!lua_isnoneornil(L, 3) || !lua_isnoneornil(L, 4) || !lua_isnoneornil(L, 5)) {
		lua_Integer section = luaL_checkinteger(L, 3);
		lua_Integer item = luaL_checkinteger(L, 4);
		offset = luaL_checknumber(L, 5);
		luaL_argcheck(L, !grid.pagingEnabled, 1, "scroll anchors require a vertical grid");
		luaL_argcheck(L, section > 0 && section <= sections, 3, "invalid anchor section");
		luaL_argcheck(L, item > 0 && item <= counts[section - 1].integerValue, 4, "invalid anchor item");
		luaL_argcheck(L, isfinite(offset), 5, "invalid anchor offset");
		anchor = [NSIndexPath indexPathForItem:item - 1 inSection:section - 1];
	}
	[grid replaceCounts:counts anchor:anchor offset:offset];
	return 0;
}

// removeGridItems(grid, counts, removed) animates a removal. For every section
// shown now, removed holds true to drop it or a list of its removed items.
static int bridge_remove_grid_items(lua_State *L) {
	LuaSectionedGrid *grid = lua_objc_check_object(L, 1, LuaSectionedGrid.class, "SectionedGrid");
	NSArray<NSNumber *> *counts = sectioned_grid_check_counts(L, 2);
	luaL_checktype(L, 3, LUA_TTABLE);
	NSMutableArray<NSIndexPath *> *items = [NSMutableArray array];
	NSMutableIndexSet *sections = [NSMutableIndexSet indexSet];
	// UIKit raises an exception when a removal disagrees with the new sizes.
	NSMutableArray<NSNumber *> *remaining = [NSMutableArray array];
	luaL_argcheck(L, lua_rawlen(L, 3) == grid.counts.count, 3, "expected one entry per current section");
	for (NSUInteger section = 0; section < grid.counts.count; section++) {
		lua_rawgeti(L, 3, (lua_Integer)section + 1);
		if (lua_istable(L, -1)) {
			NSInteger count = grid.counts[section].integerValue;
			NSMutableIndexSet *removed = [NSMutableIndexSet indexSet];
			lua_Integer length = lua_rawlen(L, -1);
			for (lua_Integer entry = 1; entry <= length; entry++) {
				lua_rawgeti(L, -1, entry);
				lua_Integer item = lua_tointeger(L, -1);
				lua_pop(L, 1);
				luaL_argcheck(L, item > 0 && item <= count && ![removed containsIndex:item - 1], 3, "invalid removed item");
				[removed addIndex:item - 1];
				[items addObject:[NSIndexPath indexPathForItem:item - 1 inSection:section]];
			}
			[remaining addObject:@(count - (NSInteger)removed.count)];
		} else {
			luaL_argcheck(L, lua_isboolean(L, -1) && lua_toboolean(L, -1), 3, "expected true or a list of items");
			[sections addIndex:section];
		}
		lua_pop(L, 1);
	}
	luaL_argcheck(L, [remaining isEqualToArray:counts], 2, "section sizes disagree with the removed items");
	[grid removeItems:items sections:sections counts:counts];
	return 0;
}

// appendGridSections(grid, counts) adds sections after the ones shown now.
static int bridge_append_grid_sections(lua_State *L) {
	LuaSectionedGrid *grid = lua_objc_check_object(L, 1, LuaSectionedGrid.class, "SectionedGrid");
	NSArray<NSNumber *> *counts = sectioned_grid_check_counts(L, 2);
	NSUInteger shown = grid.counts.count;
	// UIKit raises an exception when the sections shown now have other sizes.
	luaL_argcheck(L, counts.count >= shown && [[counts subarrayWithRange:NSMakeRange(0, shown)] isEqualToArray:grid.counts],
		2, "expected the current section sizes followed by the added ones");
	if (counts.count > shown) [grid appendSections:counts];
	return 0;
}

static int bridge_grid_position(lua_State *L) {
	LuaSectionedGrid *grid = lua_objc_check_object(L, 1, LuaSectionedGrid.class, "SectionedGrid");
	if (grid.pagingEnabled || !grid.window || grid.pendingAnchor) return 0;
	CGRect viewport = UIEdgeInsetsInsetRect(grid.bounds, grid.adjustedContentInset);
	if (CGRectIsEmpty(viewport)) return 0;
	NSIndexPath *anchor = nil;
	CGFloat anchorTop = 0;
	for (NSIndexPath *indexPath in grid.indexPathsForVisibleItems) {
		UICollectionViewLayoutAttributes *attributes = [grid layoutAttributesForItemAtIndexPath:indexPath];
		if (!attributes || !CGRectIntersectsRect(viewport, attributes.frame)) continue;
		CGFloat top = CGRectGetMinY(attributes.frame);
		if (!anchor || top < anchorTop || (top == anchorTop && [indexPath compare:anchor] == NSOrderedAscending)) {
			anchor = indexPath;
			anchorTop = top;
		}
	}
	if (!anchor) return 0;
	lua_pushinteger(L, anchor.section + 1);
	lua_pushinteger(L, anchor.item + 1);
	lua_pushnumber(L, anchorTop - CGRectGetMinY(viewport));
	return 3;
}
