static void layout_recursive(NSView *view, CGFloat width);

/* NSTabView owns selection and pane frames; bridge stacks need their layout
 * pass after that native lifecycle finishes, including keyboard selection. */
/* macOS has no tab-bar accessory (SwiftUI's tabViewBottomAccessory is iOS
 * only), so the view is retained for its template refs but not displayed;
 * Mac apps surface the same state in the toolbar or their content. */
@interface LuaTabView : NSTabView
@property(nonatomic, strong) NSView *accessoryView;
@property(nonatomic) BOOL accessoryHidden;
/* Set by its own layout pass, so the engine does not repeat that pass. */
@property(nonatomic) BOOL contentLaidOut;
@end
static void position_table_spinner(NSScrollView *sv);
static BOOL measure_lazy_collection(NSView *view, CGFloat width, NSSize *size);

/* The rectangle of a window's content view that its title bar and toolbar
 * leave uncovered. Only an ordinary full-size-content window has insets, so
 * panels and sheets keep their whole content view. */
static NSRect window_safe_rect(NSWindow *window) {
	NSView *content = window.contentView;
	if (![window isKindOfClass:[LuaWindow class]]) return content.bounds;
	NSEdgeInsets insets = content.safeAreaInsets;
	NSRect bounds = content.bounds;
	return NSMakeRect(NSMinX(bounds) + insets.left, NSMinY(bounds) + insets.bottom,
		MAX(0, NSWidth(bounds) - insets.left - insets.right),
		MAX(0, NSHeight(bounds) - insets.top - insets.bottom));
}

/* SwiftUI `.ignoresSafeArea`: an edge of `frame` (in `parent`) that reaches
 * the window's safe area moves out to the window's edge, so a background can
 * run under a transparent title bar and toolbar while siblings stay clear. */
static NSRect frame_ignoring_safe_area(NSView *parent, NSView *child, NSRect frame) {
	NSString *edges = child.ignoresSafeArea;
	NSWindow *window = parent.window;
	if (!edges || !window) return frame;
	BOOL all = [edges isEqualToString:@"all"] || [edges isEqualToString:@"edges"];
	BOOL top = all || [edges isEqualToString:@"top"];
	BOOL bottom = all || [edges isEqualToString:@"bottom"];
	NSView *content = window.contentView;
	NSRect bounds = content.bounds, safe = window_safe_rect(window);
	NSRect r = [parent convertRect:frame toView:content];
	const CGFloat slack = 0.5;
	if (top && NSMaxY(r) >= NSMaxY(safe) - slack) r.size.height = NSMaxY(bounds) - NSMinY(r);
	if (bottom && NSMinY(r) <= NSMinY(safe) + slack) {
		r.size.height += NSMinY(r) - NSMinY(bounds);
		r.origin.y = NSMinY(bounds);
	}
	if (all && NSMinX(r) <= NSMinX(safe) + slack) {
		r.size.width += NSMinX(r) - NSMinX(bounds);
		r.origin.x = NSMinX(bounds);
	}
	if (all && NSMaxX(r) >= NSMaxX(safe) - slack) r.size.width = NSMaxX(bounds) - NSMinX(r);
	return [parent convertRect:r fromView:content];
}

static int bridge_object_add_impl(lua_State *L) {
@autoreleasepool {
	id parent = check_objc(L, 1);
	NSView *child = check_view(L, 2);

	NSView *container;
	if ([parent isKindOfClass:[NSWindow class]]) {
		NSWindow *window = (NSWindow *)parent;
		container = window.contentView;
		child.frame = window_safe_rect(window);
		child.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

		if (!objc_getAssociatedObject(window, &kKeys[kResizeObserverKey])) {
			__weak NSView *weakChild = child;
			__weak NSWindow *weakWindow = window;
			void (^relayoutRoot)(void) = ^{
				NSView *root = weakChild;
				NSWindow *observedWindow = weakWindow;
				if (!root || !observedWindow) return;
				root.frame = window_safe_rect(observedWindow);
				layout_recursive(root, root.bounds.size.width);
			};
			id windowObserver = [[NSNotificationCenter defaultCenter]
				addObserverForName:NSWindowDidResizeNotification
							object:window
							 queue:nil
						usingBlock:^(NSNotification *note) {
							relayoutRoot();
						}];

			/* Showing or hiding the native NSWindow tab bar changes the
			 * content view's frame without resizing the window. Observe that
			 * frame directly so the root never remains underneath the bar. */
			container.postsFrameChangedNotifications = YES;
			id contentObserver = [[NSNotificationCenter defaultCenter]
				addObserverForName:NSViewFrameDidChangeNotification
							object:container
							 queue:nil
						usingBlock:^(NSNotification *note) {
							relayoutRoot();
						}];
			NSArray *observers = @[windowObserver, contentObserver];
			objc_setAssociatedObject(window, &kKeys[kResizeObserverKey], observers,
				OBJC_ASSOCIATION_RETAIN);
		}
	} else {
		container = (NSView *)parent;
	}

	if ([container isKindOfClass:[NSSplitView class]]) {
		/*
		 * A split pane is a clipping boundary. NSView no longer clips to its
		 * bounds by default on modern macOS, so an intrinsically wide editor
		 * would otherwise draw across the divider into the next pane.
		 */
		/*
		 * NSSplitView adopts each pane's current frame as its initial holding
		 * size. Seed a declared fixed length before insertion so a table's
		 * 400-point construction frame cannot become the preserved width when
		 * the split is mounted into an already-constrained IDE canvas.
		 */
		NSSplitView *split = (NSSplitView *)container;
		NSNumber *fixedLength = objc_getAssociatedObject(
			child,
			split.isVertical
				? &kKeys[kFixedWidthKey]
				: &kKeys[kFixedHeightKey]);
		if (fixedLength.doubleValue > 0) {
			NSRect frame = child.frame;
			if (split.isVertical) {
				frame.size.width = fixedLength.doubleValue;
			} else {
				frame.size.height = fixedLength.doubleValue;
			}
			child.frame = frame;
		}
		child.clipsToBounds = YES;
		[split addArrangedSubview:child];
		if (!objc_getAssociatedObject(
				child, &kKeys[kSplitPaneFrameObserverKey])) {
			child.postsFrameChangedNotifications = YES;
			__weak NSView *weakChild = child;
			id observer = [[NSNotificationCenter defaultCenter]
				addObserverForName:NSViewFrameDidChangeNotification
							object:child
							 queue:nil
						usingBlock:^(NSNotification *note) {
							NSView *pane = weakChild;
							if (!pane) return;
							layout_recursive(pane, pane.bounds.size.width);
						}];
			objc_setAssociatedObject(
				child, &kKeys[kSplitPaneFrameObserverKey], observer,
				OBJC_ASSOCIATION_RETAIN);
		}
		return 0;
	}
	[container addSubview:child];
	invalidate_layout(container);
	return 0;
}
}

static BOOL is_flexible(NSView *view) {
	return [objc_getAssociatedObject(view, &kKeys[kFlexibleKey]) boolValue];
}

static BOOL is_hidden(NSView *view) {
	return view.isHidden;
}

static CGFloat view_padding_horizontal(NSView *view) {
	NSNumber *value = objc_getAssociatedObject(view, &kKeys[kPaddingHorizontalKey]);
	if (value) return value.doubleValue;
	NSNumber *p = objc_getAssociatedObject(view, &kKeys[kPaddingKey]);
	return p ? p.doubleValue : 0;
}

static CGFloat view_padding_edge(NSView *view, BOOL left) {
	BOOL rtl = view.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
	NSNumber *value = objc_getAssociatedObject(view, left != rtl ? &kKeys[kPaddingLeadingKey] : &kKeys[kPaddingTrailingKey]);
	return value ? value.doubleValue : view_padding_horizontal(view);
}

static CGFloat view_padding_vertical(NSView *view) {
	NSNumber *value = objc_getAssociatedObject(view, &kKeys[kPaddingVerticalKey]);
	if (value) return value.doubleValue;
	NSNumber *p = objc_getAssociatedObject(view, &kKeys[kPaddingKey]);
	return p ? p.doubleValue : 0;
}

static CGFloat view_padding_top(NSView *view) {
	NSNumber *value = objc_getAssociatedObject(view, &kKeys[kPaddingTopKey]);
	CGFloat declared = value ? value.doubleValue : view_padding_vertical(view);
	return declared + ([objc_getAssociatedObject(view, &kKeys[kSafeAreaPaddingKey]) isEqualToString:@"top"] ? view.safeAreaInsets.top : 0);
}

static CGFloat overlay_scroll_bottom_inset(NSScrollView *scroll) {
	return objc_getAssociatedObject(scroll, &kKeys[kScrollOverlayAccessoryKey]) ? scroll.contentInsets.bottom : 0;
}

static CGFloat view_padding_bottom(NSView *view) {
	NSNumber *value = objc_getAssociatedObject(view, &kKeys[kPaddingBottomKey]);
	return value ? value.doubleValue : view_padding_vertical(view);
}

static CGFloat view_spacing(NSView *view) {
	NSNumber *value = objc_getAssociatedObject(view, &kKeys[kSpacingKey]);
	return value ? value.doubleValue : kStackSpacing;
}

static NSString *view_alignment(NSView *view) {
	return objc_getAssociatedObject(view, &kKeys[kAlignmentKey]) ?: @"center";
}

static CGFloat view_fixed_width(NSView *view) {
	NSNumber *w = objc_getAssociatedObject(view, &kKeys[kFixedWidthKey]);
	return w ? w.doubleValue : 0;
}

static CGFloat view_fixed_height(NSView *view) {
	NSNumber *h = objc_getAssociatedObject(view, &kKeys[kFixedHeightKey]);
	return h ? h.doubleValue : 0;
}

static CGFloat view_optional_dimension(NSView *view, const void *key, CGFloat fallback) {
	NSNumber *value = objc_getAssociatedObject(view, key);
	CGFloat limit = value ? value.doubleValue : fallback;
	// A vertical scroll document has unbounded height. Resolve a relative
	// maximum against its native viewport during both measurement and placement.
	if (key == &kKeys[kMaxHeightKey]) {
		CGFloat fraction = view.containerRelativeMaxHeight;
		NSScrollView *scroll = fraction > 0 ? view.enclosingScrollView : nil;
		if (scroll) {
			NSEdgeInsets insets = scroll.contentInsets;
			CGFloat height = MAX(0, scroll.contentSize.height - insets.top - insets.bottom);
			limit = MIN(limit, height * fraction);
		}
	}
	return limit;
}

static CGFloat clamp_dimension(CGFloat value, CGFloat minimum, CGFloat maximum) {
	value = MAX(value, minimum);
	if (isfinite(maximum)) value = MIN(value, maximum);
	return MAX(0, value);
}

static NSSize fit_view_aspect(NSView *view, NSSize proposal) {
	CGFloat ratio = view.aspectRatio;
	if (ratio <= 0) return proposal;
	CGFloat width = MAX(0, MIN(proposal.width, proposal.height * ratio));
	// A minimum frame can surround the fitted content, but must still
	// respect the space the parent offered on each axis.
	return NSMakeSize(MAX(width, MIN(proposal.width, view.minWidth)),
		MAX(width / ratio, MIN(proposal.height, view.minHeight)));
}

static CGFloat view_flex_grow(NSView *view, BOOL horizontal);

/* SwiftUI `.fixedSize(horizontal:vertical:)`: on a fixed axis the view keeps
 * its content size, neither growing into nor shrinking with the proposal.
 * Its flexible children still fill that size, so a row of panels with
 * maxHeight="infinity" matches its tallest panel. */
static BOOL view_fixed_on_axis(NSView *view, BOOL horizontal) {
	NSString *fixed = objc_getAssociatedObject(view, &kKeys[kFixedSizeKey]);
	if (!fixed) return NO;
	return [fixed isEqualToString:@"both"] || [fixed isEqualToString:horizontal ? @"horizontal" : @"vertical"];
}

static BOOL default_grows_on_axis(NSView *view, BOOL horizontal) {
	NSView *label = objc_getAssociatedObject(view, &kKeys[kButtonContentKey]);
	if (label) return view_flex_grow(label, horizontal) > 0;
	if ([view isKindOfClass:NSGlassEffectView.class])
		return view_flex_grow(((NSGlassEffectView *)view).contentView, horizontal) > 0;
	if ([view isKindOfClass:NSGlassEffectContainerView.class])
		return view_flex_grow(((NSGlassEffectContainerView *)view).contentView, horizontal) > 0;
	// A list that does not scroll takes its rows' height, never the proposal.
	if ([view isKindOfClass:NSScrollView.class] && ((NSScrollView *)view).scrollDisabled)
		return horizontal;
	if (objc_getAssociatedObject(view, &kKeys[kScrollContentKey])) {
		NSScrollView *scroll = (NSScrollView *)view;
		// A horizontal strip gets its height from its content, including when
		// nested in a vertical scroll view with no proposed height.
		if (scroll.hasHorizontalScroller && !scroll.hasVerticalScroller) return horizontal;
	}
	LayoutAxis axis = layout_axis(view);
	if (axis == LayoutAxisHStack || axis == LayoutAxisVStack || axis == LayoutAxisZStack) {
		for (NSView *child in view.subviews) {
			if (is_hidden(child)) continue;
			/* A bounded child can fill its own proposal but cannot make its
			 * enclosing content-sized stack absorb unlimited spare space.
			 * Otherwise a max-height scrolling inspector grows its parent
			 * after the scroll view itself has already reached its limit. */
			CGFloat maximum = view_optional_dimension(child,
				horizontal ? &kKeys[kMaxWidthKey] : &kKeys[kMaxHeightKey], INFINITY);
			if (!isfinite(maximum) && view_flex_grow(child, horizontal) > 0) return YES;
		}
		return NO;
	}
	// SwiftUI GroupBox takes the width it is offered and the height of its
	// content; a separator (also an NSBox) sets its own fill.
	if ([view isKindOfClass:NSBox.class] && ((NSBox *)view).boxType != NSBoxSeparator)
		return horizontal;
	if (!is_flexible(view)) return NO;
	// A basis names the main axis of a flex item. Scroll views and tab views
	// are flexible on both axes in SwiftUI, so a basis leaves their cross
	// axis to fill.
	if (objc_getAssociatedObject(view, &kKeys[kFlexBasisKey])
		&& ![view isKindOfClass:NSScrollView.class] && ![view isKindOfClass:NSTabView.class]) {
		LayoutAxis parentAxis = layout_axis(view.superview);
		if (parentAxis == LayoutAxisHStack) return horizontal;
		if (parentAxis == LayoutAxisVStack) return !horizontal;
	}
	if (horizontal && axis == LayoutAxisVSplit) return NO;
	return YES;
}

static CGFloat view_flex_grow(NSView *view, BOOL horizontal) {
	if (objc_getAssociatedObject(view, horizontal ? &kKeys[kFixedWidthKey] : &kKeys[kFixedHeightKey])
		|| view_fixed_on_axis(view, horizontal)) {
		return 0;
	}
	NSNumber *grow = objc_getAssociatedObject(view, &kKeys[kFlexGrowKey]);
	/* Flex weight belongs to the parent's main axis. Letting it leak into
	 * the cross axis stretches nested text stacks and their enclosing rows. */
	LayoutAxis parentAxis = layout_axis(view.superview);
	BOOL mainAxis = parentAxis == LayoutAxisHStack ? horizontal
		: parentAxis == LayoutAxisVStack ? !horizontal : YES;
	if (grow && mainAxis) return MAX(0, grow.doubleValue);
	if ([objc_getAssociatedObject(view, horizontal ? &kKeys[kFillWidthKey] : &kKeys[kFillHeightKey]) boolValue]) return 1;
	return default_grows_on_axis(view, horizontal) ? 1 : 0;
}

static CGFloat view_flex_shrink(NSView *view, BOOL horizontal) {
	if (objc_getAssociatedObject(view, horizontal ? &kKeys[kFixedWidthKey] : &kKeys[kFixedHeightKey])
		|| view_fixed_on_axis(view, horizontal)) {
		return 0;
	}
	NSNumber *shrink = objc_getAssociatedObject(view, &kKeys[kFlexShrinkKey]);
	if (shrink) return MAX(0, shrink.doubleValue);
	/* A stack that fills its parent must be able to give space back when the
	 * window shrinks, even when the stack itself has no flexible native leaf. */
	return (is_flexible(view) || view_flex_grow(view, horizontal) > 0) ? 1 : 0;
}

static BOOL view_fills_cross_axis(NSView *view, BOOL horizontal) {
	if (view_fixed_on_axis(view, horizontal)) return NO;
	const void *key = horizontal ? &kKeys[kFillWidthKey] : &kKeys[kFillHeightKey];
	NSNumber *fill = objc_getAssociatedObject(view, key);
	return fill ? fill.boolValue : view_flex_grow(view, horizontal) > 0;
}

typedef NS_ENUM(NSInteger, LuaMeasureMode) {
	LuaMeasureUndefined,
	LuaMeasureAtMost,
	LuaMeasureExactly,
};

typedef struct {
	CGFloat width;
	CGFloat height;
	LuaMeasureMode widthMode;
	LuaMeasureMode heightMode;
} LuaLayoutConstraint;

/* SwiftUI containerRelativeFrame(.horizontal): a view inside a horizontal
 * scroll view takes a fraction of the scroll view's visible width, less the
 * content's own horizontal padding, so one card fills a phone and several
 * share an iPad or Mac window. Resolved per proposal, never cached. */
static void apply_container_relative_widths(NSView *view, CGFloat available) {
	for (NSView *child in view.subviews) {
		NSNumber *fraction = objc_getAssociatedObject(child, &kKeys[kContainerRelativeWidthKey]);
		if (fraction.doubleValue > 0) {
			CGFloat width = floor(MAX(0, available) * fraction.doubleValue);
			objc_setAssociatedObject(child, &kKeys[kFixedWidthKey], @(width), OBJC_ASSOCIATION_RETAIN);
			CGFloat ratio = [objc_getAssociatedObject(child, &kKeys[kContainerRelativeAspectRatioKey]) doubleValue];
			if (ratio > 0) objc_setAssociatedObject(child, &kKeys[kFixedHeightKey],
				@(width / ratio), OBJC_ASSOCIATION_RETAIN);
		}
		if (![child isKindOfClass:NSScrollView.class]) apply_container_relative_widths(child, available);
	}
}

static void apply_scroll_container_widths(NSView *document, CGFloat viewportWidth) {
	if (!document || viewportWidth <= 0 || viewportWidth >= CGFLOAT_MAX / 2) return;
	apply_container_relative_widths(document,
		viewportWidth - view_padding_edge(document, YES) - view_padding_edge(document, NO));
}

static NSSize measure_view(NSView *view, LuaLayoutConstraint constraint);

/* A two-part header reserves its leading space before allowing trailing
 * controls inline. Measure the same native views for every proposal; resizing
 * changes placement without rebuilding controls or retaining an old axis. */
static LayoutAxis proposed_stack_axis(NSView *view, CGFloat innerWidth) {
	LayoutAxis axis = layout_axis(view);
	CGFloat fraction = [objc_getAssociatedObject(view, &kKeys[kTrailingMaxWidthFractionKey]) doubleValue];
	if (axis != LayoutAxisHStack || fraction <= 0 || !isfinite(innerWidth) || innerWidth >= CGFLOAT_MAX / 2) return axis;
	NSView *trailing = nil;
	NSUInteger count = 0;
	for (NSView *child in view.subviews) {
		if (is_hidden(child)) continue;
		trailing = child;
		count++;
	}
	if (count != 2) return axis;
	NSSize size = measure_view(trailing, (LuaLayoutConstraint){
		.widthMode = LuaMeasureUndefined, .heightMode = LuaMeasureUndefined});
	return size.width > MAX(0, innerWidth) * fraction ? LayoutAxisVStack : axis;
}

static CGFloat constrained_result(CGFloat natural, CGFloat proposal,
								  LuaMeasureMode mode) {
	if (mode == LuaMeasureExactly) return MAX(0, proposal);
	if (mode == LuaMeasureAtMost) return MIN(MAX(0, natural), MAX(0, proposal));
	return MAX(0, natural);
}

static NSUInteger nativeMeasurements;

static NSSize measure_native_leaf(NSView *view) {
	nativeMeasurements++;
	NSSize size = view.frame.size;
	NSSize intrinsic = view.intrinsicContentSize;
	/* fittingSize solves constraints, which dominates a live resize. Ask only
	 * when a dimension has no intrinsic answer or a label needs its insets. */
	BOOL label = [view isKindOfClass:LuaLabel.class];
	BOOL intrinsicWidth = intrinsic.width != NSViewNoIntrinsicMetric && intrinsic.width >= 0;
	BOOL intrinsicHeight = intrinsic.height != NSViewNoIntrinsicMetric && intrinsic.height >= 0;
	NSSize fitting = label || !intrinsicWidth || !intrinsicHeight ? view.fittingSize : NSZeroSize;
	/* A previous layout frame is an output, never a new intrinsic minimum.
	 * NSTextField also distinguishes intrinsic text size from sizeToFit's
	 * editing-cell frame. Use Cocoa's intrinsic measurement when available. */
	if (intrinsicWidth) {
		size.width = intrinsic.width;
	} else if (fitting.width > 0) {
		size.width = fitting.width;
	} else if (size.width <= 0) {
		size.width = kMinLeafWidth;
	}
	// NSTextField's glyph advance omits its native text-cell inset. Retain the
	// fitting width for labels so the final glyph is not clipped (e.g. Diskmap).
	if (label) size.width = MAX(size.width, fitting.width);
	if (intrinsicHeight) {
		size.height = intrinsic.height;
	} else if (fitting.height > 0) {
		size.height = fitting.height;
	} else if (size.height <= 0) {
		size.height = kMinLeafHeight;
	}
	return size;
}

/* Nesting depth of the flex engine. AppKit may run its own layout pass
 * while the engine measures or places native views; that pass must not
 * start another engine pass against half-placed frames. */
static int layoutDepth;
/* Identifies the outermost engine pass; text cannot change within one. */
static NSUInteger layoutPass;

static NSSize measure_leaf(NSView *view) {
	if (layoutDepth == 0 || ![view isKindOfClass:LuaLabel.class]) return measure_native_leaf(view);
	LuaLabel *label = (LuaLabel *)view;
	BOOL singleLine = label.cell.usesSingleLineMode, wraps = label.cell.wraps;
	if (label.measuredPass != layoutPass || label.measuredFont != label.font
		|| label.measuredSingleLine != singleLine || label.measuredWraps != wraps) {
		label.measuredSize = measure_native_leaf(view);
		label.measuredPass = layoutPass;
		label.measuredFont = label.font;
		label.measuredSingleLine = singleLine;
		label.measuredWraps = wraps;
	}
	return label.measuredSize;
}

/* Offer scarce horizontal space to the least flexible children first. Each
 * child answers the proposal; unused width is available to later siblings.
 * Reuse this negotiation for measurement and placement so wrapping agrees. */
static NSSize measure_horizontal_children(NSView *view, LuaLayoutConstraint constraint, NSSize *sizes) {
	NSArray<NSView *> *children = view.subviews;
	NSMutableArray<NSNumber *> *order = [NSMutableArray array];
	NSMutableArray<NSNumber *> *flexibility = [NSMutableArray array];
	for (NSUInteger i = 0; i < children.count; i++) {
		NSView *child = children[i];
		if (is_hidden(child)) { [flexibility addObject:@0]; continue; }
		sizes[i] = measure_view(child, (LuaLayoutConstraint){
			.height = constraint.height, .heightMode = constraint.heightMode,
			.widthMode = LuaMeasureUndefined });
		[flexibility addObject:@(view_flex_grow(child, YES) > 0 ? INFINITY : sizes[i].width)];
		[order addObject:@(i)];
	}
	[order sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
		NSComparisonResult result = [flexibility[a.unsignedIntegerValue] compare:flexibility[b.unsignedIntegerValue]];
		return result == NSOrderedSame ? [a compare:b] : result;
	}];
	CGFloat spacing = order.count > 1 ? (order.count - 1) * view_spacing(view) : 0;
	CGFloat remaining = MAX(0, constraint.width - spacing);
	NSUInteger left = order.count;
	NSSize result = NSMakeSize(spacing, 0);
	for (NSNumber *index in order) {
		NSUInteger i = index.unsignedIntegerValue;
		if (constraint.widthMode != LuaMeasureUndefined) {
			CGFloat scale = view.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor ?: 1;
			CGFloat weight = view_flex_grow(children[i], YES);
			CGFloat totalWeight = 0;
			CGFloat reserved = 0;
			for (NSUInteger next = order.count - left + 1; next < order.count; next++)
				reserved += view_optional_dimension(children[order[next].unsignedIntegerValue], &kKeys[kMinWidthKey], 0);
			if (weight > 0) for (NSUInteger next = order.count - left; next < order.count; next++)
				totalWeight += view_flex_grow(children[order[next].unsignedIntegerValue], YES);
			/* Fixed children keep the width of their title. Only flexible
			 * siblings share what remains, so a button is not truncated while
			 * a spacer still has room. */
			CGFloat offer = weight > 0
				? MAX(0, round((remaining * weight / totalWeight) * scale) / scale)
				: MAX(0, remaining - reserved);
			sizes[i] = measure_view(children[i], (LuaLayoutConstraint){
				.width = offer, .widthMode = LuaMeasureAtMost,
				.height = constraint.height, .heightMode = constraint.heightMode });
			if (weight > 0) sizes[i].width = clamp_dimension(offer,
				view_optional_dimension(children[i], &kKeys[kMinWidthKey], 0),
				view_optional_dimension(children[i], &kKeys[kMaxWidthKey], INFINITY));
			remaining -= sizes[i].width;
		}
		result.width += sizes[i].width;
		result.height = MAX(result.height, sizes[i].height);
		left--;
	}
	return result;
}

// Flow children retain their native intrinsic widths. Row breaks are computed
// from the current proposal, never from a previous layout or an item count.
static NSSize layout_flow_children(NSView *view, CGFloat width, BOOL place) {
	NSMutableArray<NSView *> *children = [NSMutableArray array];
	for (NSView *child in view.subviews) if ((!child.hidden || objc_getAssociatedObject(child, &kKeys[kFlowOverflowKey]))) [children addObject:child];
	CGSize *sizes = calloc(MAX(1, children.count), sizeof(CGSize));
	CGRect *frames = place ? calloc(MAX(1, children.count), sizeof(CGRect)) : NULL;
	for (NSUInteger i = 0; i < children.count; i++) {
		NSView *child = children[i];
		sizes[i] = measure_view(child, (LuaLayoutConstraint){.width = width,
			.widthMode = width < CGFLOAT_MAX ? LuaMeasureAtMost : LuaMeasureUndefined,
			.heightMode = LuaMeasureUndefined});
	}
	NSUInteger maxRows = [objc_getAssociatedObject(view, &kKeys[kFlowMaxRowsKey]) unsignedIntegerValue];
	CGSize result = flow_layout(sizes, frames, children.count, width, view_spacing(view), maxRows);
	if (place) {
		BOOL rtl = view.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
		for (NSUInteger i = 0; i < children.count; i++) {
			CGRect frame = frames[i];
			if (CGRectIsNull(frame)) {
				children[i].hidden = YES;
				objc_setAssociatedObject(children[i], &kKeys[kFlowOverflowKey], @YES, OBJC_ASSOCIATION_RETAIN);
				continue;
			}
			children[i].hidden = NO;
			objc_setAssociatedObject(children[i], &kKeys[kFlowOverflowKey], nil, OBJC_ASSOCIATION_RETAIN);
			frame.origin.x = view_padding_edge(view, YES) + (rtl ? width - CGRectGetMaxX(frame) : frame.origin.x);
			CGFloat top = view_padding_top(view) + frame.origin.y;
			frame.origin.y = view.isFlipped ? top : view.bounds.size.height - top - frame.size.height;
			children[i].frame = frame;
			layout_recursive(children[i], frame.size.width);
		}
	}
	free(sizes); free(frames);
	return result;
}

/* A ZStack with `fitDiameter` lays the children that do not fill it out in
 * units, as its arcs draw: the stack's shorter side spans that many units. */
static CGFloat view_fit_diameter(NSView *view) {
	return [objc_getAssociatedObject(view, &kKeys[kFitDiameterKey]) doubleValue];
}

static BOOL view_fills_stack(NSView *view) {
	return view_fills_cross_axis(view, YES) || view_fills_cross_axis(view, NO);
}

static void scale_labels(NSView *view, CGFloat scale) {
	if ([view isKindOfClass:LuaLabel.class]) ((LuaLabel *)view).fontScale = scale;
	for (NSView *child in view.subviews) scale_labels(child, scale);
}

/* Points per unit for a child laid out in its ZStack's units; 1 elsewhere. */
static CGFloat view_unit_scale(NSView *view) {
	NSNumber *scale = objc_getAssociatedObject(view, &kKeys[kUnitScaleKey]);
	return scale ? scale.doubleValue : 1;
}

static void set_unit_scale(NSView *view, CGFloat scale) {
	objc_setAssociatedObject(view, &kKeys[kUnitScaleKey], @(scale), OBJC_ASSOCIATION_RETAIN);
	scale_labels(view, scale);
}

static NSSize measure_view(NSView *view, LuaLayoutConstraint constraint) {
	if (!view) return NSZeroSize;
	/* SwiftUI `.frame(maxWidth:)` proposes at most that width to its content,
	 * so text inside measures, wraps or scales in the width it will get. */
	CGFloat maxWidth = view_optional_dimension(view, &kKeys[kMaxWidthKey], INFINITY) * view_unit_scale(view);
	if (isfinite(maxWidth) && (constraint.widthMode == LuaMeasureUndefined || constraint.width > maxWidth)) {
		constraint.width = maxWidth;
		if (constraint.widthMode == LuaMeasureUndefined) constraint.widthMode = LuaMeasureAtMost;
	}
	if (view.aspectRatio > 0) {
		CGFloat maxHeight = view_optional_dimension(view, &kKeys[kMaxHeightKey], INFINITY);
		CGFloat width = constraint.widthMode == LuaMeasureUndefined ? INFINITY : constraint.width;
		CGFloat height = constraint.heightMode == LuaMeasureUndefined ? maxHeight : MIN(constraint.height, maxHeight);
		if (objc_getAssociatedObject(view, &kKeys[kFixedWidthKey])) width = MIN(width, view_fixed_width(view));
		if (objc_getAssociatedObject(view, &kKeys[kFixedHeightKey])) height = MIN(height, view_fixed_height(view));
		if (isfinite(width) || isfinite(height)) return fit_view_aspect(view, NSMakeSize(width, height));
	}

	CGFloat padX = view_padding_edge(view, YES);
	CGFloat padRight = view_padding_edge(view, NO);
	CGFloat padTop = view_padding_top(view);
	CGFloat padBottom = view_padding_bottom(view);
	CGFloat padY = padTop + padBottom;
	CGFloat innerWidth = constraint.widthMode == LuaMeasureUndefined
		? 0 : MAX(0, constraint.width - (padX + padRight));
	CGFloat innerHeight = constraint.heightMode == LuaMeasureUndefined
		? 0 : MAX(0, constraint.height - padY);
	NSSize natural = NSZeroSize;

	switch (proposed_stack_axis(view, constraint.widthMode == LuaMeasureUndefined ? CGFLOAT_MAX : innerWidth)) {
	case LayoutAxisVStack: {
		NSInteger visibleCount = 0;
		for (NSView *child in view.subviews) {
			if (is_hidden(child)) continue;
			visibleCount++;
			LuaLayoutConstraint childConstraint = {
				.width = innerWidth,
				.height = 0,
				.widthMode = constraint.widthMode == LuaMeasureUndefined
					? LuaMeasureUndefined : LuaMeasureAtMost,
				.heightMode = LuaMeasureUndefined,
			};
			NSSize childSize = measure_view(child, childConstraint);
			natural.width = MAX(natural.width, childSize.width);
			natural.height += childSize.height;
		}
		if (visibleCount > 1) natural.height += (visibleCount - 1) * view_spacing(view);
		natural.width += (padX + padRight);
		natural.height += padY;
	} break;
	case LayoutAxisFlow:
		natural = layout_flow_children(view, constraint.widthMode == LuaMeasureUndefined ? CGFLOAT_MAX : innerWidth, NO);
		natural.width += padX + padRight;
		natural.height += padY;
		break;
	case LayoutAxisHStack: {
		NSSize *sizes = calloc(MAX(1, view.subviews.count), sizeof(NSSize));
		natural = measure_horizontal_children(view, (LuaLayoutConstraint){
			.width = innerWidth, .widthMode = constraint.widthMode,
			.height = innerHeight, .heightMode = constraint.heightMode }, sizes);
		free(sizes);
		natural.width += (padX + padRight);
		natural.height += padY;
	} break;
	case LayoutAxisZStack: {
		/* Content in units takes its size from the stack, not the reverse. */
		CGFloat diameter = view_fit_diameter(view);
		BOOL units = diameter > 0;
		/* A scalable chart has an ideal square even in a scrolling stack,
		 * which proposes no height. Constrain that square to the offered
		 * space; bounded flexible containers can still grow the chart. */
		if (units) {
			CGFloat side = diameter;
			if (constraint.widthMode != LuaMeasureUndefined) side = MIN(side, innerWidth);
			if (constraint.heightMode != LuaMeasureUndefined) side = MIN(side, innerHeight);
			natural = NSMakeSize(side, side);
		}
		for (NSView *child in view.subviews) {
			if (is_hidden(child) || units) continue;
			NSSize childSize = measure_view(child, (LuaLayoutConstraint){
				.width = innerWidth,
				.height = innerHeight,
				.widthMode = constraint.widthMode == LuaMeasureUndefined
					? LuaMeasureUndefined : LuaMeasureAtMost,
				.heightMode = constraint.heightMode == LuaMeasureUndefined
					? LuaMeasureUndefined : LuaMeasureAtMost,
			});
			natural.width = MAX(natural.width, childSize.width);
			natural.height = MAX(natural.height, childSize.height);
		}
		natural.width += (padX + padRight);
		natural.height += padY;
	} break;
	case LayoutAxisHSplit: {
		NSInteger visibleCount = 0;
		for (NSView *child in view.subviews) {
			if (is_hidden(child)) continue;
			visibleCount++;
			CGFloat fw = view_fixed_width(child);
			NSSize childSize;
			if (fw > 0) {
				childSize = NSMakeSize(fw, 0);
			} else {
				childSize = measure_view(child, (LuaLayoutConstraint){
					.width = 0,
					.height = innerHeight,
					.widthMode = LuaMeasureUndefined,
					.heightMode = constraint.heightMode == LuaMeasureUndefined
						? LuaMeasureUndefined : LuaMeasureAtMost,
				});
			}
			natural.width += childSize.width;
			natural.height = MAX(natural.height, childSize.height);
		}
		CGFloat dividers = visibleCount > 1
			? (visibleCount - 1) * [(NSSplitView *)view dividerThickness] : 0;
		natural.width += dividers + (padX + padRight);
		natural.height += padY;
	} break;
	case LayoutAxisVSplit: {
		NSInteger visibleCount = 0;
		for (NSView *child in view.subviews) {
			if (is_hidden(child)) continue;
			visibleCount++;
			CGFloat fh = view_fixed_height(child);
			NSSize childSize;
			if (fh > 0) {
				childSize = NSMakeSize(0, fh);
			} else {
				childSize = measure_view(child, (LuaLayoutConstraint){
					.width = innerWidth,
					.height = 0,
					.widthMode = constraint.widthMode == LuaMeasureUndefined
						? LuaMeasureUndefined : LuaMeasureAtMost,
					.heightMode = LuaMeasureUndefined,
				});
			}
			natural.width = MAX(natural.width, childSize.width);
			natural.height += childSize.height;
		}
		CGFloat dividers = visibleCount > 1
			? (visibleCount - 1) * [(NSSplitView *)view dividerThickness] : 0;
		natural.width += (padX + padRight);
		natural.height += dividers + padY;
	} break;
	default: break;
	}

	NSValue *imageLayoutSize =
		objc_getAssociatedObject(view, &kKeys[kImageLayoutSizeKey]);
	if (imageLayoutSize) {
		natural = imageLayoutSize.sizeValue;
		CGFloat scale = 1;
		if (constraint.widthMode != LuaMeasureUndefined
			&& natural.width > constraint.width && natural.width > 0) {
			scale = MIN(scale, constraint.width / natural.width);
		}
		if (constraint.heightMode != LuaMeasureUndefined
			&& natural.height > constraint.height && natural.height > 0) {
			scale = MIN(scale, constraint.height / natural.height);
		}
		natural.width *= MAX(0, scale);
		natural.height *= MAX(0, scale);
	} else if (layout_axis(view) == LayoutAxisNone) {
		/* A label with a minimum scale factor answers a narrower proposal
		 * with a smaller font before it is measured (SwiftUI Text). */
		if ([view isKindOfClass:LuaLabel.class] && ((LuaLabel *)view).minimumScaleFactor < 1)
			[(LuaLabel *)view fitFontToWidth:constraint.widthMode == LuaMeasureUndefined
				? CGFLOAT_MAX : MAX(0, constraint.width - padX - padRight)];
		NSView *buttonContent = objc_getAssociatedObject(view, &kKeys[kButtonContentKey]);
		/* These answer with their content's size, measured below. */
		BOOL measuresContent = buttonContent || [view isKindOfClass:NSGlassEffectView.class]
			|| [view isKindOfClass:NSGlassEffectContainerView.class] || [view isKindOfClass:LuaParagraphView.class];
		if (!measuresContent) natural = measure_leaf(view);
		if (constraint.widthMode != LuaMeasureUndefined)
			measure_lazy_collection(view, MAX(0, constraint.width - padX - padRight), &natural);
		if (buttonContent) natural = measure_view(buttonContent, constraint);
		NSView *scrollContent = objc_getAssociatedObject(view, &kKeys[kScrollContentKey]);
		if (scrollContent) {
			NSScrollView *scroll = (NSScrollView *)view;
			if (scroll.hasHorizontalScroller && !scroll.hasVerticalScroller) {
				if (constraint.widthMode != LuaMeasureUndefined)
					apply_scroll_container_widths(scrollContent, constraint.width);
				NSSize content = measure_view(scrollContent, (LuaLayoutConstraint){
					.widthMode = LuaMeasureUndefined, .heightMode = LuaMeasureUndefined });
				natural.height = [NSScrollView frameSizeForContentSize:content
					horizontalScrollerClass:scroll.horizontalScroller.class
					verticalScrollerClass:Nil borderType:scroll.borderType
					controlSize:scroll.horizontalScroller.controlSize
					scrollerStyle:scroll.scrollerStyle].height;
			} else if (scroll.hasVerticalScroller && isfinite(view_optional_dimension(view, &kKeys[kMaxHeightKey], INFINITY))) {
				/* A bounded scroll region prefers its document's height up to
				 * the cap. Its native fitting height only describes the frame
				 * decoration, which would hide the document behind a tiny clip. */
				CGFloat documentWidth = constraint.width;
				if (constraint.widthMode != LuaMeasureUndefined) {
					NSSize viewport = [NSScrollView contentSizeForFrameSize:NSMakeSize(documentWidth, 0)
						horizontalScrollerClass:scroll.hasHorizontalScroller ? scroll.horizontalScroller.class : Nil
						verticalScrollerClass:scroll.verticalScroller.class borderType:scroll.borderType
						controlSize:scroll.verticalScroller.controlSize scrollerStyle:scroll.scrollerStyle];
					documentWidth = viewport.width;
					apply_scroll_container_widths(scrollContent, documentWidth);
				}
				NSSize content = measure_view(scrollContent, (LuaLayoutConstraint){
					.width = documentWidth, .widthMode = constraint.widthMode == LuaMeasureUndefined ? LuaMeasureUndefined : LuaMeasureAtMost,
					.heightMode = LuaMeasureUndefined});
				natural.height = [NSScrollView frameSizeForContentSize:content
					horizontalScrollerClass:scroll.hasHorizontalScroller ? scroll.horizontalScroller.class : Nil
					verticalScrollerClass:scroll.verticalScroller.class borderType:scroll.borderType
					controlSize:scroll.verticalScroller.controlSize scrollerStyle:scroll.scrollerStyle].height;
			}
		}
		if ([view isKindOfClass:NSScrollView.class] && ((NSScrollView *)view).scrollDisabled
			&& [((NSScrollView *)view).documentView isKindOfClass:NSTableView.class]) {
			NSScrollView *scroll = (NSScrollView *)view;
			NSTableView *table = (NSTableView *)scroll.documentView;
			// Size to the final row count: an animated insert has not reached the
			// table yet, so extend by uniform rows past those it has laid out.
			NSInteger laidOut = table.numberOfRows;
			NSInteger rows = [table.dataSource respondsToSelector:@selector(numberOfRowsInTableView:)]
				? [table.dataSource numberOfRowsInTableView:table] : laidOut;
			CGFloat height = laidOut > 0 ? NSMaxY([table rectOfRow:laidOut - 1]) : 0;
			if (rows > laidOut)
				height += (rows - laidOut) * (table.rowHeight + table.intercellSpacing.height);
			// A content-sized empty list still needs a body for its native
			// loading overlay; otherwise the spinner lies outside a zero-height clip.
			NSProgressIndicator *spinner = objc_getAssociatedObject(scroll, &kKeys[kTableSpinnerKey]);
			if (spinner) height = MAX(height, spinner.frame.size.height + kLoadingTablePadding * 2);
			if (table.headerView) height += table.headerView.frame.size.height;
			natural.height = [NSScrollView frameSizeForContentSize:NSMakeSize(natural.width, height)
				horizontalScrollerClass:Nil verticalScrollerClass:Nil
				borderType:scroll.borderType controlSize:NSControlSizeRegular
				scrollerStyle:scroll.scrollerStyle].height;
		}
		if ([view isKindOfClass:NSBox.class] && ((NSBox *)view).boxType == NSBoxPrimary) {
			NSBox *box = (NSBox *)view;
			NSSize margins = box.contentViewMargins;
			NSSize content = measure_view(box.contentView, (LuaLayoutConstraint){
				MAX(0, constraint.width - margins.width * 2), 0, constraint.widthMode, LuaMeasureUndefined});
			natural = NSMakeSize(content.width + margins.width * 2, content.height + margins.height * 2);
		}
		if ([view isKindOfClass:NSGlassEffectView.class]) {
			natural = measure_view(((NSGlassEffectView *)view).contentView,
				constraint);
		}
		if ([view isKindOfClass:NSGlassEffectContainerView.class]) {
			natural = measure_view(((NSGlassEffectContainerView *)view).contentView,
				constraint);
		}
		/* Prose answers a width proposal with its height, as SwiftUI Text does. */
		if ([view isKindOfClass:LuaParagraphView.class])
			natural = [(LuaParagraphView *)view sizeForProposedWidth:
				constraint.widthMode == LuaMeasureUndefined ? CGFLOAT_MAX : constraint.width];
		if ([view isKindOfClass:LuaLabel.class]) {
			NSTextField *label = (NSTextField *)view;
			/* Match the native drawing mode to the negotiated line count. A
			 * multiline editing cell otherwise wraps an intrinsic-width label
			 * at its internal field margins and drops the final word. */
			((NSTextFieldCell *)label.cell).usesSingleLineMode = label.maximumNumberOfLines == 1
				|| constraint.widthMode == LuaMeasureUndefined || natural.width <= constraint.width;
		}
		if ([view isKindOfClass:NSTextField.class] && !((NSTextField *)view).isEditable
			&& constraint.widthMode != LuaMeasureUndefined && natural.width > constraint.width) {
			NSTextField *field = (NSTextField *)view;
			if (field.maximumNumberOfLines != 1 && constraint.width > 0) {
				// Measure in the same text-cell width AppKit draws into. Its
				// fitting width includes field insets absent from glyph advances.
				CGFloat textInsets = MAX(0, field.fittingSize.width - field.intrinsicContentSize.width);
				NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:field.attributedStringValue];
				NSLayoutManager *manager = [[NSLayoutManager alloc] init];
				NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(MAX(0, constraint.width - textInsets),
					constraint.heightMode == LuaMeasureUndefined ? CGFLOAT_MAX : constraint.height)];
				container.lineFragmentPadding = 0;
				NSParagraphStyle *paragraph = field.attributedStringValue.length
					? [field.attributedStringValue attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil;
				container.lineBreakMode = paragraph ? paragraph.lineBreakMode : field.lineBreakMode;
				container.maximumNumberOfLines = field.maximumNumberOfLines;
				[storage addLayoutManager:manager];
				[manager addTextContainer:container];
				[manager ensureLayoutForTextContainer:container];
				NSRect text = [manager usedRectForTextContainer:container];
				CGFloat scale = view.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor ?: 1;
				natural = NSMakeSize(ceil((text.size.width + textInsets) * scale) / scale, ceil(text.size.height * scale) / scale);
				/* The cell breaks lines its own way when it draws (it avoids a
				 * short last line, for one), so text that fits two lines in a
				 * plain text container can draw as three, and the third was
				 * clipped without an ellipsis. The label is as tall as the
				 * taller of the two answers. */
				if (field.cell.wraps) {
					NSSize drawn = [field.cell cellSizeForBounds:NSMakeRect(0, 0, constraint.width, CGFLOAT_MAX)];
					natural.height = MAX(natural.height, ceil(drawn.height * scale) / scale);
				}

				if (field.maximumNumberOfLines > 0) {
					/* Whole points, as LuaLabel's paragraph sets each line: a
					 * pixel-rounded 15.5 left two 16-point lines 31 points and
					 * the second never drew. */
					CGFloat lineHeight = ceil(field.font.ascender - field.font.descender + field.font.leading);
					natural.height = MIN(natural.height, lineHeight * field.maximumNumberOfLines);
				}
			}
		}
		if ([view isKindOfClass:LuaLabel.class] && ((LuaLabel *)view).reservesSpace) {
			NSTextField *field = (NSTextField *)view;
			if (field.maximumNumberOfLines > 0 && field.font)
				natural.height = ceil(field.font.ascender - field.font.descender + field.font.leading)
					* field.maximumNumberOfLines;
		}
	}

	CGFloat fixedWidth = view_fixed_width(view);
	CGFloat fixedHeight = view_fixed_height(view);
	if (objc_getAssociatedObject(view, &kKeys[kFixedWidthKey])) natural.width = fixedWidth;
	if (objc_getAssociatedObject(view, &kKeys[kFixedHeightKey])) natural.height = fixedHeight;

	natural.width = clamp_dimension(
		natural.width,
		view_optional_dimension(view, &kKeys[kMinWidthKey], 0),
		maxWidth);
	natural.height = clamp_dimension(
		natural.height,
		view_optional_dimension(view, &kKeys[kMinHeightKey], 0),
		view_optional_dimension(view, &kKeys[kMaxHeightKey], INFINITY));

	if (!objc_getAssociatedObject(view, &kKeys[kFixedWidthKey])) {
		natural.width = constrained_result(
			natural.width, constraint.width, constraint.widthMode);
	}
	if (!objc_getAssociatedObject(view, &kKeys[kFixedHeightKey])) {
		natural.height = constrained_result(
			natural.height, constraint.height, constraint.heightMode);
	}
	return fit_view_aspect(view, natural);
}

static void distribute_main_axis(NSArray<NSView *> *children, CGFloat *sizes,
								 CGFloat available, BOOL horizontal) {
	NSUInteger count = children.count;
	if (count == 0) return;

	CGFloat used = 0;
	for (NSUInteger i = 0; i < count; i++) {
		if (!is_hidden(children[i])) used += sizes[i];
	}
	CGFloat freeSpace = available - used;
	if (fabs(freeSpace) < kFlexEpsilon) return;

	BOOL growing = freeSpace > 0;
	BOOL *frozen = calloc(count, sizeof(BOOL));
	for (NSUInteger pass = 0; pass < count && fabs(freeSpace) >= kFlexEpsilon; pass++) {
		CGFloat totalWeight = 0;
		for (NSUInteger i = 0; i < count; i++) {
			if (frozen[i] || is_hidden(children[i])) continue;
			NSView *child = children[i];
			CGFloat weight = growing
				? view_flex_grow(child, horizontal)
				: view_flex_shrink(child, horizontal) * MAX(kMinLeafWidth, sizes[i]);
			totalWeight += weight;
		}
		if (totalWeight <= 0) break;

		CGFloat distributed = 0;
		BOOL hitBound = NO;
		for (NSUInteger i = 0; i < count; i++) {
			if (frozen[i] || is_hidden(children[i])) continue;
			NSView *child = children[i];
			CGFloat weight = growing
				? view_flex_grow(child, horizontal)
				: view_flex_shrink(child, horizontal) * MAX(kMinLeafWidth, sizes[i]);
			if (weight <= 0) continue;

			CGFloat delta = freeSpace * weight / totalWeight;
			CGFloat minimum = view_optional_dimension(child,
				horizontal ? &kKeys[kMinWidthKey] : &kKeys[kMinHeightKey], 0);
			CGFloat maximum = view_optional_dimension(child,
				horizontal ? &kKeys[kMaxWidthKey] : &kKeys[kMaxHeightKey], INFINITY);
			CGFloat proposed = sizes[i] + delta;
			CGFloat clamped = clamp_dimension(proposed, minimum, maximum);
			distributed += clamped - sizes[i];
			sizes[i] = clamped;
			if (fabs(clamped - proposed) >= kFlexEpsilon) {
				frozen[i] = YES;
				hitBound = YES;
			}
		}
		freeSpace -= distributed;
		if (!hitBound) break;
	}
	free(frozen);
}

static void apply_initial_split_proportions(NSSplitView *split) {
	NSArray<NSView *> *panes = split.arrangedSubviews;
	NSUInteger count = panes.count;
	CGFloat totalLength = split.vertical
		? split.bounds.size.width : split.bounds.size.height;
	if (count < 2 || totalLength <= 0) return;

	BOOL horizontalFlex = split.vertical;
	CGFloat divider = split.dividerThickness;
	CGFloat usableLength = MAX(0, totalLength - (count - 1) * divider);

	NSArray<NSNumber *> *configured =
		objc_getAssociatedObject(split, &kKeys[kSplitProportionsKey]);
	BOOL useConfigured = configured.count == count;

	/*
	 * Explicit proportions are applied once and then left to NSSplitView's
	 * native resizing (the user can freely drag dividers afterward).
	 */
	if (useConfigured) {
		if ([objc_getAssociatedObject(
				split, &kKeys[kSplitProportionsAppliedKey]) boolValue]) return;

		CGFloat totalWeight = 0;
		for (NSNumber *weight in configured) totalWeight += weight.doubleValue;
		if (totalWeight <= 0) return;

		CGFloat consumedWeight = 0;
		for (NSUInteger i = 0; i + 1 < count; i++) {
			consumedWeight += configured[i].doubleValue;
			CGFloat leadingLength = usableLength * consumedWeight / totalWeight;
			CGFloat position = split.vertical
				? leadingLength + i * divider
				: totalLength - leadingLength - i * divider;
			[split setPosition:position ofDividerAtIndex:(NSInteger)i];
		}
		objc_setAssociatedObject(
			split, &kKeys[kSplitProportionsAppliedKey], @YES,
			OBJC_ASSOCIATION_RETAIN);
		return;
	}

	/*
	 * No explicit proportions: derive initial (and on-resize) pane widths
	 * from child flex characteristics. Panes with flexGrow == 0 (including
	 * those with fixedWidth) retain their natural width; flexible panes split
	 * the remaining space proportionally by flexGrow.
	 *
	 * Holding priorities are set so that NSSplitView's native resize path
	 * also respects the same fixed-vs-flexible intent.
	 */
	for (NSUInteger i = 0; i < count; i++) {
		CGFloat fg = view_flex_grow(panes[i], horizontalFlex);
		[split setHoldingPriority:(fg > 0
			? NSLayoutPriorityDefaultLow
			: NSLayoutPriorityDefaultHigh) forSubviewAtIndex:i];
	}

	CGFloat fixedWidths[count];
	CGFloat flexWeights[count];
	CGFloat flexSum = 0;
	CGFloat fixedSum = 0;
	BOOL hasFlexible = NO;

	for (NSUInteger i = 0; i < count; i++) {
		NSView *child = panes[i];
		CGFloat fw = view_fixed_width(child);
		CGFloat fg = view_flex_grow(child, horizontalFlex);

		if (fg <= 0) {
			fixedWidths[i] = fw > 0
				? fw : MAX(kMinLeafWidth, child.frame.size.width);
			flexWeights[i] = 0;
			fixedSum += fixedWidths[i];
		} else {
			flexWeights[i] = fg;
			fixedWidths[i] = 0;
			flexSum += fg;
			hasFlexible = YES;
		}
	}

	CGFloat consumed = 0;
	if (hasFlexible && flexSum > 0) {
		CGFloat remaining = MAX(0, usableLength - fixedSum);
		for (NSUInteger i = 0; i + 1 < count; i++) {
			consumed += fixedWidths[i];
			if (flexWeights[i] > 0) {
				consumed += remaining * flexWeights[i] / flexSum;
			}
			CGFloat position = split.vertical
				? consumed + i * divider
				: totalLength - consumed - i * divider;
			[split setPosition:position ofDividerAtIndex:(NSInteger)i];
		}
	} else {
		for (NSUInteger i = 0; i + 1 < count; i++) {
			consumed += usableLength / count;
			CGFloat position = split.vertical
				? consumed + i * divider
				: totalLength - consumed - i * divider;
			[split setPosition:position ofDividerAtIndex:(NSInteger)i];
		}
	}
}

static void layout_recursive_impl(NSView *view, CGFloat width) {
	if (!view) return;

	LayoutAxis axis = layout_axis(view);
	CGFloat availableWidth = view.bounds.size.width > 0
		? view.bounds.size.width : width;
	CGFloat availableHeight = view.bounds.size.height;

	if (axis != LayoutAxisNone) {

		CGFloat padX = view_padding_edge(view, YES);
		CGFloat padRight = view_padding_edge(view, NO);
		CGFloat padTop = view_padding_top(view);
		CGFloat padBottom = view_padding_bottom(view);
		CGFloat stackSpacing = view_spacing(view);
		NSUInteger visibleCount = 0;
		for (NSView *child in view.subviews) if (!is_hidden(child)) visibleCount++;
		CGFloat contentW = availableWidth - (padX + padRight);
		CGFloat contentH = availableHeight - padTop - padBottom;
		NSString *alignment = view_alignment(view);

		axis = proposed_stack_axis(view, MAX(0, contentW));
		switch (axis) {
		case LayoutAxisFlow:
			layout_flow_children(view, MAX(0, contentW), YES);
			break;
		case LayoutAxisVStack: {
			NSUInteger count = view.subviews.count;
			if (count == 0) return;

			CGFloat spacing = visibleCount > 1 ? (visibleCount - 1) * stackSpacing : 0;
			CGFloat *heights = calloc(count, sizeof(CGFloat));
			NSMutableArray<NSValue *> *measured = [NSMutableArray arrayWithCapacity:count];
			for (NSUInteger i = 0; i < count; i++) {
				NSView *child = view.subviews[i];
				if (is_hidden(child)) {
					heights[i] = 0;
					[measured addObject:[NSValue valueWithSize:NSZeroSize]];
					continue;
				}
				NSSize size = measure_view(child, (LuaLayoutConstraint){
					.width = contentW,
					.height = 0,
					.widthMode = LuaMeasureAtMost,
					.heightMode = LuaMeasureUndefined,
				});
				NSNumber *basis = objc_getAssociatedObject(child, &kKeys[kFlexBasisKey]);
				CGFloat fixed = view_fixed_height(child);
				heights[i] = clamp_dimension(
					fixed > 0 ? fixed : (basis ? basis.doubleValue : size.height),
					view_optional_dimension(child, &kKeys[kMinHeightKey], 0),
					view_optional_dimension(child, &kKeys[kMaxHeightKey], INFINITY));
				[measured addObject:[NSValue valueWithSize:size]];
			}
			distribute_main_axis(view.subviews, heights,
				MAX(0, contentH - spacing), NO);
			CGFloat top = padBottom + contentH;

			for (NSUInteger i = 0; i < count; i++) {
				NSView *sv = view.subviews[i];
				if (is_hidden(sv)) continue;
				CGFloat childH = heights[i];
				NSSize natural = measured[i].sizeValue;
				CGFloat fw = view_fixed_width(sv);
				CGFloat childW = fw > 0 ? fw
					: (view_fills_cross_axis(sv, YES) ? contentW
						: MIN(natural.width, contentW));
				childW = clamp_dimension(
					childW,
					view_optional_dimension(sv, &kKeys[kMinWidthKey], 0),
					view_optional_dimension(sv, &kKeys[kMaxWidthKey], INFINITY));
				NSSize fitted = fit_view_aspect(sv, NSMakeSize(childW, childH));
				childW = fitted.width;
				childH = fitted.height;
				top -= childH;
				CGFloat childX = padX;
				if ([alignment isEqualToString:@"center"]) {
					childX = padX + (contentW - childW) / 2;
				} else if ([alignment isEqualToString:@"trailing"]) {
					childX = padX + contentW - childW;
				}
				sv.frame = NSMakeRect(childX, top, childW, childH);
				layout_recursive(sv, childW);
				top -= stackSpacing;
			}
			free(heights);
	} break;
		case LayoutAxisHStack: {
			NSUInteger count = view.subviews.count;
			if (count == 0) return;

			CGFloat spacing = visibleCount > 1 ? (visibleCount - 1) * stackSpacing : 0;
			CGFloat *widths = calloc(count, sizeof(CGFloat));
			NSSize *proposed = calloc(count, sizeof(NSSize));
			measure_horizontal_children(view, (LuaLayoutConstraint){
				.width = contentW, .widthMode = LuaMeasureAtMost,
				.height = contentH, .heightMode = LuaMeasureAtMost }, proposed);
			NSMutableArray<NSValue *> *measured = [NSMutableArray arrayWithCapacity:count];
			for (NSUInteger i = 0; i < count; i++) {
				NSView *child = view.subviews[i];
				if (is_hidden(child)) {
					widths[i] = 0;
					[measured addObject:[NSValue valueWithSize:NSZeroSize]];
					continue;
				}
				NSSize size = proposed[i];
				NSNumber *basis = objc_getAssociatedObject(child, &kKeys[kFlexBasisKey]);
				CGFloat fixed = view_fixed_width(child);
				widths[i] = clamp_dimension(
					fixed > 0 ? fixed : (basis ? basis.doubleValue : size.width),
					view_optional_dimension(child, &kKeys[kMinWidthKey], 0),
					view_optional_dimension(child, &kKeys[kMaxWidthKey], INFINITY));
				[measured addObject:[NSValue valueWithSize:size]];
			}
			distribute_main_axis(view.subviews, widths,
				MAX(0, contentW - spacing), YES);
			CGFloat x = padX;

			for (NSUInteger i = 0; i < count; i++) {
				NSView *sv = view.subviews[i];
				if (is_hidden(sv)) continue;
				CGFloat childW = widths[i];
				NSSize natural = measured[i].sizeValue;
				CGFloat fh = view_fixed_height(sv);
				CGFloat childH = fh > 0 ? fh
					: (view_fills_cross_axis(sv, NO) ? contentH
						: MIN(natural.height, contentH));
				childH = clamp_dimension(
					childH,
					view_optional_dimension(sv, &kKeys[kMinHeightKey], 0),
					view_optional_dimension(sv, &kKeys[kMaxHeightKey], INFINITY));
				NSSize fitted = fit_view_aspect(sv, NSMakeSize(childW, childH));
				childW = fitted.width;
				childH = fitted.height;
					CGFloat childY = padBottom;
					if ([alignment isEqualToString:@"center"]) {
						childY = padBottom + (contentH - childH) / 2;
					} else if ([alignment isEqualToString:@"top"]) {
						childY = padBottom + contentH - childH;
				}
				sv.frame = NSMakeRect(x, childY, childW, childH);
				layout_recursive(sv, childW);
				x += childW + stackSpacing;
			}
			free(widths);
			free(proposed);
	} break;
		case LayoutAxisZStack: {
			CGFloat units = view_fit_diameter(view);
			CGFloat shorter = MIN(contentW, contentH);
			for (NSView *sv in view.subviews) {
				if (is_hidden(sv)) continue;
				if (units > 0 && shorter > 0 && !view_fills_stack(sv)) set_unit_scale(sv, shorter / units);
				NSSize natural = measure_view(sv, (LuaLayoutConstraint){
					.width = contentW,
					.height = contentH,
					.widthMode = LuaMeasureAtMost,
					.heightMode = LuaMeasureAtMost,
				});
				CGFloat childW = view_fills_cross_axis(sv, YES)
					? contentW : MIN(natural.width, contentW);
				CGFloat childH = view_fills_cross_axis(sv, NO)
					? contentH : MIN(natural.height, contentH);
				if (view_fixed_width(sv) > 0) childW = view_fixed_width(sv);
				if (view_fixed_height(sv) > 0) childH = view_fixed_height(sv);
				NSSize fitted = fit_view_aspect(sv, NSMakeSize(childW, childH));
				childW = fitted.width;
				childH = fitted.height;
				CGFloat childX = padX + (contentW - childW) / 2;
				CGFloat childY = padBottom + (contentH - childH) / 2;
				NSString *position = alignment.lowercaseString;
				if ([position containsString:@"leading"]) childX = padX;
				if ([position containsString:@"trailing"]) childX = padX + contentW - childW;
				if ([position containsString:@"bottom"]) childY = padBottom;
				if ([position containsString:@"top"]) childY = padBottom + contentH - childH;
				sv.frame = frame_ignoring_safe_area(view, sv, NSMakeRect(childX, childY, childW, childH));
				layout_recursive(sv, sv.frame.size.width);
			}
			for (NSView *sv in view.subviews) {
				NSView *accessory = objc_getAssociatedObject(sv, &kKeys[kScrollOverlayAccessoryKey]);
				if (![sv isKindOfClass:NSScrollView.class] || accessory.superview != view) continue;
				NSScrollView *scroll = (NSScrollView *)sv;
				CGFloat bottom = MAX(0, MIN(NSHeight(scroll.bounds), NSMaxY(accessory.frame) - NSMinY(scroll.frame)));
				NSEdgeInsets insets = scroll.contentInsets;
				if (insets.bottom != bottom) {
					BOOL atTop = fabs(scroll.documentView.frame.size.height - scroll.contentSize.height
						- scroll.contentView.bounds.origin.y) < 1;
					insets.bottom = bottom;
					scroll.contentInsets = insets;
					if (atTop) objc_setAssociatedObject(scroll, &kKeys[kScrollAnchorKey], @"top", OBJC_ASSOCIATION_RETAIN);
					layout_recursive(scroll, scroll.frame.size.width);
				}
			}
		} break;
		case LayoutAxisHSplit: {
			NSUInteger count = view.subviews.count;
			if (count == 0) return;

			NSSplitView *split = (NSSplitView *)view;
			[split layoutSubtreeIfNeeded];
			apply_initial_split_proportions(split);
			for (NSView *pane in split.arrangedSubviews) {
				if (is_hidden(pane)) continue;
				layout_recursive(pane, pane.bounds.size.width);
			}
	} break;
	case LayoutAxisVSplit: {
			NSUInteger count = view.subviews.count;
			if (count == 0) return;

			NSSplitView *split = (NSSplitView *)view;
			[split layoutSubtreeIfNeeded];
			apply_initial_split_proportions(split);
			for (NSView *pane in split.arrangedSubviews) {
				if (is_hidden(pane)) continue;
				layout_recursive(pane, pane.bounds.size.width);
			}
	} break;
	default: break;
	}
	} else {
		if ([view isKindOfClass:LuaLabel.class]) {
			NSTextField *label = (NSTextField *)view;
			// Measurement visits several proposals; drawing must use the final one.
			BOOL singleLine = label.maximumNumberOfLines == 1
				|| measure_leaf(label).width <= view.bounds.size.width;
			((NSTextFieldCell *)label.cell).usesSingleLineMode = singleLine;
			((NSTextFieldCell *)label.cell).wraps = !singleLine;
			// usesSingleLineMode changes the cell's break mode to clipping.
			// Restore the declared paragraph mode when the label wraps again.
			if (!singleLine && label.attributedStringValue.length) {
				NSParagraphStyle *paragraph = [label.attributedStringValue
					attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
				if (paragraph) label.cell.lineBreakMode = paragraph.lineBreakMode;
			}
		}
		if (objc_getAssociatedObject(view, &kKeys[kNavigationControllerKey])) {
			view.needsLayout = YES;
			[view layoutSubtreeIfNeeded];
			return;
		}
		NSView *buttonContent = objc_getAssociatedObject(view, &kKeys[kButtonContentKey]);
		if (buttonContent) {
			buttonContent.frame = view.bounds;
			layout_recursive(buttonContent, buttonContent.bounds.size.width);
			return;
		}
		if ([view isKindOfClass:[NSTabView class]]) {
			/* AppKit owns the tab content rectangle. Once it has placed the
			 * selected view, lay out that view's declarative descendants. */
			LuaTabView *tabs = [view isKindOfClass:LuaTabView.class] ? (LuaTabView *)view : nil;
			tabs.contentLaidOut = NO;
			[view layoutSubtreeIfNeeded];
			NSView *selected = ((NSTabView *)view).selectedTabViewItem.view;
			if (selected && !tabs.contentLaidOut) layout_recursive(selected, selected.bounds.size.width);
			return;
		}
		if ([view isKindOfClass:NSBox.class] && ((NSBox *)view).boxType == NSBoxPrimary) {
			[view layoutSubtreeIfNeeded];
			NSView *content = ((NSBox *)view).contentView;
			layout_recursive(content, content.bounds.size.width);
			return;
		}
		if ([view isKindOfClass:NSGlassEffectView.class]) {
			NSGlassEffectView *glass = (NSGlassEffectView *)view;
			NSView *content = glass.contentView;
			content.frame = glass.bounds;
			layout_recursive(content, content.bounds.size.width);
			return;
		}
		if ([view isKindOfClass:NSGlassEffectContainerView.class]) {
			NSGlassEffectContainerView *container = (NSGlassEffectContainerView *)view;
			NSView *content = container.contentView;
			content.frame = container.bounds;
			layout_recursive(content, content.bounds.size.width);
			return;
		}
		if ([view isKindOfClass:[NSScrollView class]]) {
			NSScrollView *scroll = (NSScrollView *)view;
			[scroll tile];
			LuaTableViewSource *source =
				objc_getAssociatedObject(view, &kKeys[kTableSourceKey]);
			[source updateTableFrame];
			position_table_spinner((NSScrollView *)view);
			NSView *document = scroll.documentView;
			if (!source && document) {
				NSSize viewport = scroll.contentSize;
				NSRect previous = document.frame;
				NSValue *previousViewport = objc_getAssociatedObject(scroll, &kKeys[kScrollViewportSizeKey]);
				NSNumber *previousTopInset = objc_getAssociatedObject(scroll, &kKeys[kScrollTopInsetKey]);
				// AppKit has already adjusted the clip origin when tiling a resized
				// viewport. Pair that origin with the current height, not the old
				// height, or a resize is mistaken for a user scroll.
				CGFloat distanceFromTop = previousViewport ? MAX(0, previous.size.height
					- scroll.contentView.bounds.origin.y - viewport.height + previousTopInset.doubleValue) : 0;
				apply_scroll_container_widths(document, viewport.width);
				NSSize content = measure_view(document, (LuaLayoutConstraint){
					.width = viewport.width, .height = viewport.height,
					.widthMode = scroll.hasHorizontalScroller ? LuaMeasureUndefined : LuaMeasureAtMost,
					.heightMode = scroll.hasVerticalScroller ? LuaMeasureUndefined : LuaMeasureAtMost,
				});
				content.width = scroll.hasHorizontalScroller ? MAX(viewport.width, content.width) : viewport.width;
				content.height = scroll.hasVerticalScroller ? MAX(viewport.height + scroll.contentInsets.top, content.height) : viewport.height;
				document.frame = NSMakeRect(0, 0, content.width, content.height);
				layout_recursive(document, content.width);
				NSPoint origin = scroll.contentView.bounds.origin;
				if (!document.isFlipped) origin.y = MAX(0, content.height - viewport.height + scroll.contentInsets.top - distanceFromTop);
				NSString *anchor = objc_getAssociatedObject(scroll, &kKeys[kScrollAnchorKey]);
				if (anchor && content.height > 0 && viewport.height > 0) {
					CGFloat limit = MAX(0, content.height - viewport.height);
					if ([anchor isEqualToString:@"bottom"])
						origin.y = document.isFlipped ? limit + overlay_scroll_bottom_inset(scroll) : -overlay_scroll_bottom_inset(scroll);
					else if ([anchor isEqualToString:@"top"])
						origin.y = document.isFlipped ? -scroll.contentInsets.top : limit + scroll.contentInsets.top;
					objc_setAssociatedObject(scroll, &kKeys[kScrollAnchorKey], nil,
						OBJC_ASSOCIATION_RETAIN);
				}
				[scroll.contentView scrollToPoint:origin];
				objc_setAssociatedObject(scroll, &kKeys[kScrollViewportSizeKey],
					[NSValue valueWithSize:viewport], OBJC_ASSOCIATION_RETAIN);
				objc_setAssociatedObject(scroll, &kKeys[kScrollTopInsetKey],
					@(scroll.contentInsets.top), OBJC_ASSOCIATION_RETAIN);
				/* Revealing a non-overlay scroller changes the native viewport.
				 * Resolve that change before accepting document geometry. */
				[scroll tile];
				NSSize tiledViewport = scroll.contentSize;
				if (!NSEqualSizes(viewport, tiledViewport)) {
					layout_recursive(scroll, width);
					return;
				}
				[scroll reflectScrolledClipView:scroll.contentView];
				return;
			}
		}
		for (NSView *sv in view.subviews) {
			if (objc_getAssociatedObject(sv, &kKeys[kAxisKey])) {
				layout_recursive(sv, width);
			}
		}
	}
}

static void layout_recursive(NSView *view, CGFloat width) {
	LUA_OBJC_PERF_BEGIN("appkit.layout", signpost);
	if (layoutDepth++ == 0) layoutPass++;
	layout_recursive_impl(view, width);
	layoutDepth--;
	LUA_OBJC_PERF_END("appkit.layout", signpost);
}

/* AppKit's layout pass, run before each frame is drawn, applies layout
 * pending from Lua writes (see “Automatic invalidation”). */
static void layout_from_appkit(void) {
	if (layoutDepth == 0) flush_pending_layout();
}

static NSView *view_with_identifier(NSView *view, NSString *identifier) {
	if (identifier.length == 0) return nil;
	if ([view.accessibilityIdentifier isEqualToString:identifier]) return view;
	for (NSView *child in view.subviews) {
		NSView *found = view_with_identifier(child, identifier);
		if (found) return found;
	}
	return nil;
}

/* `anchor` names the viewport edge an identified view is brought to, as
 * SwiftUI's scrollTo(_:anchor:) does: "bottom" (the default) or "top". The
 * offset is clamped, so a view near the end of the document rests as far up
 * as the document allows. */
static void scroll_view_set_origin(NSScrollView *scroll, NSPoint origin, BOOL animated) {
	if (animated && (scroll.window.occlusionState & NSWindowOcclusionStateVisible)
		&& !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
		[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
			context.duration = kScrollToAnimationDuration;
			[[scroll.contentView animator] setBoundsOrigin:origin];
		} completionHandler:nil];
	} else {
		[scroll.contentView scrollToPoint:origin];
		[scroll reflectScrolledClipView:scroll.contentView];
	}
}

static void scroll_view_apply_target(NSScrollView *scroll, NSString *target, BOOL animated, BOOL top) {
	NSView *document = scroll.documentView;
	if (!document || target.length == 0) return;
	[scroll tile];
	CGFloat viewport = scroll.contentSize.height;
	CGFloat limit = MAX(0, document.frame.size.height - viewport);
	NSPoint origin = scroll.contentView.bounds.origin;
	if ([target isEqualToString:@"bottom"]) origin.y = document.isFlipped ? limit + overlay_scroll_bottom_inset(scroll) : -overlay_scroll_bottom_inset(scroll);
	else if ([target isEqualToString:@"top"]) origin.y = document.isFlipped ? -scroll.contentInsets.top : limit + scroll.contentInsets.top;
	else {
		NSView *match = view_with_identifier(document, target);
		if (!match) return;
		NSRect rect = [document convertRect:match.bounds fromView:match];
		CGFloat y = top
			? (document.isFlipped ? NSMinY(rect) : NSMaxY(rect) - viewport)
			: (document.isFlipped ? NSMaxY(rect) - viewport : NSMinY(rect));
		CGFloat bottom = overlay_scroll_bottom_inset(scroll);
		if (!top) y += document.isFlipped ? bottom : -bottom;
		origin.y = document.isFlipped ? MIN(limit + bottom, MAX(0, y))
			: MAX(-bottom, MIN(limit, y));
	}
	origin.x = 0;
	scroll_view_set_origin(scroll, origin, animated);
}

static int bridge_NSScrollView_scrollPage(lua_State *L) {
	NSScrollView *scroll = lua_objc_check_object(L, 1, [NSScrollView class], "ScrollView");
	const char *direction = luaL_checkstring(L, 2);
	BOOL forward = strcmp(direction, "forward") == 0;
	if (!forward && strcmp(direction, "back") != 0) return luaL_error(L, "expected forward or back");
	flush_pending_layout();
	[scroll tile];
	NSPoint origin = scroll.contentView.bounds.origin;
	CGFloat width = scroll.contentSize.width;
	CGFloat page = MAX(width - scroll.horizontalPageScroll, scroll.horizontalLineScroll);
	CGFloat end = MAX(0, scroll.documentView.frame.size.width - width);
	origin.x = MIN(end, MAX(0, origin.x + (forward ? page : -page)));
	scroll_view_set_origin(scroll, origin, lua_toboolean(L, 3));
	return 0;
}

static int bridge_NSScrollView_scrollTo(lua_State *L) {
	NSScrollView *scroll = lua_objc_check_object(L, 1, [NSScrollView class], "ScrollView");
	NSString *target = [NSString stringWithUTF8String:luaL_checkstring(L, 2)];
	BOOL animated = lua_toboolean(L, 3);
	BOOL top = strcmp(luaL_optstring(L, 4, "bottom"), "top") == 0;
	/* The target is measured in the layout the caller's writes imply, so a
	 * scroll issued right after new content arrives travels to where that
	 * content is. An edge target without animation is also kept for the
	 * next layout, which may be the first to give the viewport a size; an
	 * animated one must not be, or that layout would jump to its end. */
	flush_pending_layout();
	BOOL edge = [target isEqualToString:@"bottom"] || [target isEqualToString:@"top"];
	objc_setAssociatedObject(scroll, &kKeys[kScrollAnchorKey], edge && !animated ? target : nil,
		OBJC_ASSOCIATION_RETAIN);
	scroll_view_apply_target(scroll, target, animated, top);
	return 0;
}

static void toolbar_size_content(NSView *view) {
	NSSize size = measure_view(view, (LuaLayoutConstraint){
		.widthMode = LuaMeasureUndefined, .heightMode = LuaMeasureUndefined });
	[view invalidateIntrinsicContentSize];
	[view setFrameSize:size];
	layout_recursive(view, size.width);
}

// A nested stack's changed intrinsic size affects its siblings. Its layout
// owner is the nearest ancestor that is not a stack, scroll or group box,
// stopping at the pane geometry owned by NSSplitView. A stack sized in units
// (a scalable chart) also ends the walk: its size comes from the space it is
// offered, never from its content, so a change inside it moves nothing
// outside. Hovering a ring rewrites the labels on its hole; without this
// boundary each pointer move laid out the whole page.
static NSView *layout_owner(NSView *view) {
	while (view.superview && ![view.superview isKindOfClass:NSSplitView.class]) {
		if (layout_axis(view) == LayoutAxisZStack && view_fit_diameter(view) > 0) break;
		NSView *parent = view.superview;
		if (layout_axis(parent) == LayoutAxisNone && ![parent isKindOfClass:NSClipView.class]
			&& ![parent isKindOfClass:NSScrollView.class] && ![parent isKindOfClass:NSBox.class]) break;
		view = parent;
	}
	return view;
}

static void relayout_view(NSView *view, CGFloat width) {
	// A toolbar owns its item's placement, but content determines its size.
	// Recompute after title/subtitle mutations instead of retaining the old frame.
	for (NSToolbarItem *item in view.window.toolbar.items) {
		if (item.view != view) continue;
		NSSize size = measure_view(view, (LuaLayoutConstraint){
			.widthMode = LuaMeasureUndefined, .heightMode = LuaMeasureUndefined });
		[view invalidateIntrinsicContentSize];
		[view setFrameSize:size];
		width = size.width;
		break;
	}
	layout_recursive(view, width);
}

#pragma mark - Automatic invalidation

/* SwiftUI never asks an app to lay out. A Lua write that changes a view's
 * measured size marks it dirty, and one pass relayouts each dirty view's
 * owner before the next frame is drawn. Lua geometry reads flush first, so
 * code and tests observe the layout their writes imply without calling
 * layout().
 *
 * The pass runs inside AppKit's own layout: invalidation marks the nearest
 * stack as needing layout, and -[LuaStackView layout] flushes. macOS 26
 * drives layout, display and commit from its update cycle, which can draw a
 * frame between the write and the run loop going idle; a page mounted then
 * showed its views unplaced, stacked at their origins, until the next frame.
 * The run-loop observer remains for dirty views outside any stack. */
static NSHashTable<NSView *> *pendingLayout;
static BOOL flushingLayout;

static void flush_pending_layout(void) {
	if (flushingLayout || pendingLayout.count == 0) return;
	flushingLayout = YES;
	NSArray<NSView *> *dirty = pendingLayout.allObjects;
	[pendingLayout removeAllObjects];
	NSMutableOrderedSet<NSView *> *owners = [NSMutableOrderedSet orderedSet];
	for (NSView *view in dirty) [owners addObject:layout_owner(view)];
	for (NSView *owner in owners) {
		// An owner inside another dirty owner is laid out by that pass.
		BOOL nested = NO;
		for (NSView *other in owners) {
			if (other != owner && [owner isDescendantOf:other]) { nested = YES; break; }
		}
		if (!nested) relayout_view(owner, owner.bounds.size.width);
	}
	flushingLayout = NO;
}

static void invalidate_layout(NSView *view) {
	if (!view || flushingLayout) return;
	if (!pendingLayout) {
		pendingLayout = [NSHashTable weakObjectsHashTable];
		CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(NULL,
			kCFRunLoopBeforeWaiting, true, 0, ^(CFRunLoopObserverRef o, CFRunLoopActivity a) {
				flush_pending_layout();
			});
		CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
		CFRelease(observer);
	}
	[pendingLayout addObject:view];
	static Class stackClass;
	if (!stackClass) stackClass = NSClassFromString(@"LuaStackView");
	for (NSView *ancestor = view; ancestor; ancestor = ancestor.superview) {
		if (![ancestor isKindOfClass:stackClass]) continue;
		ancestor.needsLayout = YES;
		break;
	}
}

static int bridge_flush_layout(lua_State *L) {
	(void)L;
	flush_pending_layout();
	return 0;
}

// Test hook: the number of views awaiting the next layout pass.
static int bridge_pending_layout_count(lua_State *L) {
	lua_pushinteger(L, (lua_Integer)pendingLayout.count);
	return 1;
}

// Test hook: how many times layout has asked native controls for their size.
static int bridge_native_measurement_count(lua_State *L) {
	lua_pushinteger(L, (lua_Integer)nativeMeasurements);
	return 1;
}

// Test hook: runs AppKit's own layout pass over a window, as its update
// cycle does before drawing a frame.
static int bridge_appkit_layout(lua_State *L) {
	NSWindow *window = check_objc(L, 1);
	[window layoutIfNeeded];
	return 0;
}

// A layout pass satisfies every pending invalidation inside its root.
static void satisfy_pending_layout(NSView *root) {
	for (NSView *dirty in pendingLayout.allObjects) {
		if (dirty == root || [dirty isDescendantOf:root]) [pendingLayout removeObject:dirty];
	}
}

static int bridge_object_layout(lua_State *L) {
	id obj = check_objc(L, 1);
	CGFloat width = luaL_optnumber(L, 2, kLayoutDefaultWidth);

	NSView *view;
	if ([obj isKindOfClass:[NSWindow class]]) {
		NSWindow *window = (NSWindow *)obj;
		view = window.contentView;

		/* Workspace windows use NSSplitViewController.  layout_recursive
		 * does not cascade into split-view panes, so re-layout each pane
		 * individually at its current NSSplitView-assigned width. */
		if ([window.contentViewController
				isKindOfClass:[NSSplitViewController class]]) {
			NSSplitViewController *svc =
				(NSSplitViewController *)window.contentViewController;
			for (NSSplitViewItem *item in svc.splitViewItems) {
				NSView *pane = item.viewController.view;
				layout_recursive(pane, pane.bounds.size.width);
			}
			satisfy_pending_layout(view);
			return 0;
		}
	} else {
		view = (NSView *)obj;
		if (lua_isnoneornil(L, 2)) {
			view = layout_owner(view);
			width = view.bounds.size.width;
		}
	}
	relayout_view(view, width);
	satisfy_pending_layout(view);
	return 0;
}

static int bridge_NSWindow_sizeToFit(lua_State *L) {
	NSWindow *window = lua_objc_check_object(L, 1, [NSWindow class], "Window");
	CGFloat maximum = luaL_optnumber(L, 2, INFINITY);
	if (!lua_isnoneornil(L, 2))
		luaL_argcheck(L, isfinite(maximum) && maximum >= 0, 2, "maximum height must be finite and nonnegative");
	CGFloat width = window.contentView.bounds.size.width;
	NSView *content = window.contentView.subviews.count == 1
		? window.contentView.subviews.firstObject : window.contentView;
	NSSize size = measure_view(content, (LuaLayoutConstraint){
		.width = width, .widthMode = LuaMeasureExactly, .heightMode = LuaMeasureUndefined });
	[window setContentSize:NSMakeSize(width, MIN(ceil(size.height), floor(maximum)))];
	relayout_view(window.contentView, width);
	return 0;
}

static int bridge_object_set_content_size(lua_State *L) {
	id obj = check_objc(L, 1);
	CGFloat width = luaL_checknumber(L, 2);
	CGFloat height = luaL_checknumber(L, 3);
	const char *anchor = luaL_optstring(L, 4, "");

	if ([obj isKindOfClass:[NSWindow class]]) {
		NSWindow *w = (NSWindow *)obj;
		NSRect frame = w.frame;
		CGFloat top = NSMaxY(frame);
		NSRect contentRect = [w contentRectForFrameRect:frame];
		contentRect.size = NSMakeSize(width, height);
		NSRect newFrame = [w frameRectForContentRect:contentRect];
		if (strcmp(anchor, "top") == 0) {
			newFrame.origin.y = top - newFrame.size.height;
		}
		[w setFrame:newFrame display:YES animate:NO];
	} else {
		NSView *v = (NSView *)obj;
		v.frame = NSMakeRect(v.frame.origin.x, v.frame.origin.y, width, height);
	}
	return 0;
}

#pragma mark - Button, toggle, separator

/* Whether the layout engine arranges this view's children (a stack) rather
 * than measuring it as a leaf. The XML renderer pads leaves by wrapping them,
 * as SwiftUI's .padding wraps any view. */
static int bridge_has_layout_axis(lua_State *L) {
	NSView *view = check_view(L, 1);
	lua_pushboolean(L, layout_axis(view) != LayoutAxisNone);
	return 1;
}
