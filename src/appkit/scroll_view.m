typedef NS_ENUM(NSInteger, LuaScrollGestureTarget) {
	LuaScrollGestureUndecided,
	LuaScrollGestureSelf,
	LuaScrollGestureParent,
};

@interface LuaScrollView : NSScrollView
/* SwiftUI scrollTargetBehavior; recorded for parity, since Mac wheel and
 * trackpad scrolling stays continuous as it does in SwiftUI on macOS. */
@property(nonatomic, copy) NSString *scrollTargetBehavior;
@property(nonatomic) BOOL ignoresTitlebarWithSidebar;
/* SwiftUI `.toolbarBackground(color, for: .windowToolbar)`: while the window's
 * toolbar covers the top of this view, the strip under it has this color, so
 * content scrolls away beneath it and not behind the toolbar's symbols. */
@property(nonatomic, strong) NSColor *toolbarBackground;
/* SwiftUI `.toolbarColorScheme`: how the toolbar's own glass and symbols are
 * drawn while it is over that strip. */
@property(nonatomic, copy) NSString *toolbarColorScheme;
@property(nonatomic, strong) NSBox *titlebarStrip;
@property(nonatomic) LuaScrollGestureTarget gestureTarget;
@property(nonatomic, strong) NSEvent *pendingScrollBegin;
/* Called when less than one more viewport is left below what is shown: once,
 * and again only after the document's height changes. */
@property(nonatomic, strong) LuaReg *reachEndReg;
@property(nonatomic) CGFloat measuredHeight;
@property(nonatomic) BOOL reachedEnd;
@end
@implementation LuaScrollView
@synthesize toolbarColorScheme = _toolbarColorScheme;
- (BOOL)canExtendBesideSidebar {
	NSWindow *window = self.window;
	if (!window.titlebarAppearsTransparent || window.titleVisibility != NSWindowTitleHidden
		|| window.tabGroup.isTabBarVisible) return NO;
	// Collapsing the sidebar moves the window controls over the document.
	NSSplitViewController *split = (NSSplitViewController *)window.contentViewController;
	return [split isKindOfClass:NSSplitViewController.class] && split.splitViewItems.count >= 2
		&& !split.splitViewItems.firstObject.isCollapsed
		&& [self isDescendantOf:split.splitViewItems[1].viewController.view];
}
- (void)layout {
	// Removing a top inset can clamp the clip origin immediately. Measure
	// before that happens so the same inset isn't subtracted twice.
	BOOL besideSidebar = self.ignoresTitlebarWithSidebar && self.window;
	NSPoint origin = NSZeroPoint;
	if (besideSidebar) {
		origin = self.contentView.bounds.origin;
		BOOL adjust = ![self canExtendBesideSidebar];
		if (self.automaticallyAdjustsContentInsets != adjust) {
			self.automaticallyAdjustsContentInsets = adjust;
			if (!adjust) {
				NSEdgeInsets insets = self.contentInsets;
				insets.top = 0;
				self.contentInsets = insets;
			}
		}
	}
	[super layout];
	[self reportReachedEnd];
	[self updateTitlebarStrip];
	// AppKit can resolve the toolbar inset after a new document has already
	// been measured. Reconcile its reading position in that native layout pass.
	NSNumber *measuredInset = objc_getAssociatedObject(self, &kKeys[kScrollTopInsetKey]);
	CGFloat inset = self.contentInsets.top;
	if (measuredInset && measuredInset.doubleValue != inset && !self.documentView.isFlipped) {
		if (!besideSidebar) origin = self.contentView.bounds.origin;
		origin.y += inset - measuredInset.doubleValue;
		objc_setAssociatedObject(self, &kKeys[kScrollTopInsetKey], @(inset), OBJC_ASSOCIATION_RETAIN);
		[self.contentView scrollToPoint:origin];
	}
}
- (void)setToolbarBackground:(NSColor *)color {
	_toolbarBackground = color;
	[self updateTitlebarStrip];
}
- (NSString *)toolbarColorScheme { return _toolbarColorScheme ?: @"system"; }
- (void)setToolbarColorScheme:(NSString *)scheme {
	color_scheme_appearance(scheme);
	_toolbarColorScheme = [scheme copy];
	if (self.titlebarStrip) [self colorToolbarOf:self.window with:scheme];
}
- (void)colorToolbarOf:(NSWindow *)window with:(NSString *)scheme {
	if ([window isKindOfClass:LuaWindow.class]) ((LuaWindow *)window).toolbarColorScheme = scheme;
}
/* The toolbar is this view's only while its strip is shown. */
- (void)removeTitlebarStrip {
	if (!self.titlebarStrip) return;
	[self.titlebarStrip removeFromSuperview];
	self.titlebarStrip = nil;
	if (_toolbarColorScheme) [self colorToolbarOf:self.window with:@"system"];
}
- (void)updateTitlebarStrip {
	if (!self.toolbarBackground && !self.titlebarStrip) return;
	CGFloat height = self.contentInsets.top;
	BOOL shown = self.toolbarBackground && self.window && !self.hiddenOrHasHiddenAncestor && height > 0;
	if (shown && !self.titlebarStrip) {
		NSBox *strip = [[NSBox alloc] initWithFrame:NSZeroRect];
		strip.boxType = NSBoxCustom;
		strip.borderWidth = 0;
		self.titlebarStrip = strip;
		if (_toolbarColorScheme) [self colorToolbarOf:self.window with:_toolbarColorScheme];
	}
	NSBox *strip = self.titlebarStrip;
	if (shown) {
		strip.fillColor = self.toolbarBackground;
		NSRect bounds = self.bounds;
		strip.frame = NSMakeRect(0, self.isFlipped ? 0 : NSMaxY(bounds) - height, NSWidth(bounds), height);
		if (self.subviews.lastObject != strip) [self addSubview:strip positioned:NSWindowAbove relativeTo:nil];
	} else {
		[self removeTitlebarStrip];
	}
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
	[super viewWillMoveToWindow:window];
	if (window != self.window) [self removeTitlebarStrip];
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	[self updateTitlebarStrip];
}
- (void)viewDidHide {
	[super viewDidHide];
	[self updateTitlebarStrip];
}
- (void)viewDidUnhide {
	[super viewDidUnhide];
	[self updateTitlebarStrip];
}
- (void)dealloc {
	[_reachEndReg dispose];
}
// AppKit calls this after every scroll and every change of the document's size.
- (void)reflectScrolledClipView:(NSClipView *)clip {
	[super reflectScrolledClipView:clip];
	[self reportReachedEnd];
}
- (void)reportReachedEnd {
	if (!self.reachEndReg) return;
	NSView *document = self.documentView;
	NSRect visible = self.contentView.documentVisibleRect;
	CGFloat height = document.frame.size.height;
	if (height <= 0 || visible.size.height <= 0) return;
	if (height != self.measuredHeight) {
		self.measuredHeight = height;
		self.reachedEnd = NO;
	}
	CGFloat below = document.isFlipped ? height - NSMaxY(visible) : NSMinY(visible);
	if (self.reachedEnd || below > visible.size.height) return;
	self.reachedEnd = YES;
	// The callback adds content, which must not happen inside a layout pass.
	__weak LuaScrollView *weakSelf = self;
	dispatch_async(dispatch_get_main_queue(), ^{
		LuaReg *reg = weakSelf.reachEndReg;
		lua_State *L = lua_reg_live_state(reg);
		if (L && lua_reg_push(reg)) lua_objc_pcall(L, 0, 0, "scroll view end");
	});
}
- (void)scrollWheel:(NSEvent *)event {
	NSScrollView *parent = self.enclosingScrollView;
	if (!parent) {
		[super scrollWheel:event];
		return;
	}

	NSSize document = self.documentView.frame.size;
	NSSize viewport = self.contentView.bounds.size;
	CGFloat vertical = fabs(event.scrollingDeltaY);
	CGFloat horizontal = fabs(event.scrollingDeltaX);
	BOOL verticalRange = document.height > viewport.height + 0.5;
	BOOL horizontalRange = document.width > viewport.width + 0.5;
	NSEventPhase phase = event.phase;
	NSEventPhase momentum = event.momentumPhase;
	BOOL phased = (phase | momentum) != NSEventPhaseNone;
	BOOL beginning = (phase & (NSEventPhaseMayBegin | NSEventPhaseBegan)) != 0;
	if (!phased || beginning) {
		self.gestureTarget = LuaScrollGestureUndecided;
		self.pendingScrollBegin = nil;
	}
	// Trackpads sometimes send a zero-delta begin. Deliver it to the
	// same scroller as the first meaningful delta, not the hovered shelf.
	if (beginning && vertical == 0 && horizontal == 0) {
		self.pendingScrollBegin = event;
		return;
	}

	LuaScrollGestureTarget target = self.gestureTarget;
	if (target == LuaScrollGestureUndecided) {
		// Trackpads report small cross-axis deltas even for straight swipes.
		// Use the dominant axis; exact diagonals prefer an available local axis.
		BOOL canScroll = vertical > horizontal ? verticalRange
			: horizontal > vertical ? horizontalRange : verticalRange || horizontalRange;
		target = canScroll ? LuaScrollGestureSelf : LuaScrollGestureParent;
		if (phased && (vertical != 0 || horizontal != 0)) self.gestureTarget = target;
	}
	NSEvent *pending = self.pendingScrollBegin;
	self.pendingScrollBegin = nil;
	// Preserve the target through finger-up, which can be followed by momentum.
	if ((phase & NSEventPhaseCancelled) || (momentum & (NSEventPhaseEnded | NSEventPhaseCancelled)))
		self.gestureTarget = LuaScrollGestureUndecided;

	if (target == LuaScrollGestureParent) {
		if (pending) [parent scrollWheel:pending];
		[parent scrollWheel:event];
	} else {
		if (pending) [super scrollWheel:pending];
		[super scrollWheel:event];
	}
}
- (void)setFrameSize:(NSSize)size {
	// Unflipped stack documents read from the top. Preserve that reading position
	// across native viewport resizing before the declarative layout measures again.
	NSView *document = self.documentView;
	BOOL preserve = document && !document.isFlipped
		&& objc_getAssociatedObject(self, &kKeys[kScrollViewportSizeKey]);
	NSNumber *previousTopInset = objc_getAssociatedObject(self, &kKeys[kScrollTopInsetKey]);
	CGFloat distance = MAX(0, document.frame.size.height
		- self.contentView.bounds.origin.y - self.contentSize.height + previousTopInset.doubleValue);
	[super setFrameSize:size];
	if (preserve) {
		[self tile];
		NSPoint origin = self.contentView.bounds.origin;
		origin.y = MAX(0, document.frame.size.height - self.contentSize.height + self.contentInsets.top - distance);
		[self.contentView scrollToPoint:origin];
	}
}
@end

static int bridge_NSScrollView_onReachEnd(lua_State *L) {
	LuaScrollView *scroll = (LuaScrollView *)check_view(L, 1);
	if (![scroll isKindOfClass:LuaScrollView.class]) return luaL_error(L, "onReachEnd requires a ScrollView");
	[scroll.reachEndReg dispose];
	scroll.reachEndReg = lua_reg_opt(L, 2);
	return 0;
}

// AppKit requires a window to animate wheel scrolling. For headless tests,
// dispatch a real event and record which scroller reaches AppKit's implementation.
static int bridge_test_scroll_wheel(lua_State *L) {
	NSView *view = check_view(L, 1);
	int32_t vertical = (int32_t)luaL_checkinteger(L, 2);
	int32_t horizontal = (int32_t)luaL_optinteger(L, 3, 0);
	CGScrollEventUnit unit = lua_toboolean(L, 4) ? kCGScrollEventUnitLine : kCGScrollEventUnitPixel;
	CGEventRef cgEvent = CGEventCreateScrollWheelEvent(NULL, unit,
		2, vertical, horizontal);
	CGEventSetIntegerValueField(cgEvent, kCGScrollWheelEventScrollPhase, luaL_optinteger(L, 5, 0));
	CGEventSetIntegerValueField(cgEvent, kCGScrollWheelEventMomentumPhase, luaL_optinteger(L, 6, 0));
	NSEvent *event = [NSEvent eventWithCGEvent:cgEvent];
	CFRelease(cgEvent);
	__block NSScrollView *receiver = nil;
	Method method = class_getInstanceMethod(NSScrollView.class, @selector(scrollWheel:));
	IMP recorder = imp_implementationWithBlock(^(NSScrollView *scroll, NSEvent *wheel) {
		receiver = scroll;
	});
	IMP original = method_setImplementation(method, recorder);
	@try {
		[view scrollWheel:event];
	} @finally {
		method_setImplementation(method, original);
		imp_removeBlock(recorder);
	}
	push_objc(L, receiver, "nsview");
	return 1;
}
