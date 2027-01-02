#pragma mark - Scene hosting

__attribute__((weak)) UIWindow *LRTApplicationWindow(void) {
	return nil;
}

@interface LuaHostingController : UIViewController
@property (nonatomic, strong) UIView *luaRoot;
/* `landscape` or `portrait` from the window's `orientation`; nil allows
 * every orientation the app's Info.plist does. */
@property (nonatomic, copy) NSString *orientation;
@property (nonatomic) BOOL statusBarHidden;
@property (nonatomic, strong) LuaReg *disappearCallback;
@property (nonatomic) BOOL keyboardWasVisible;
@property (nonatomic) CGFloat keyboardRootHeight;
@end

static void uikit_scroll_mark_keyboard(UIView *view);
static void uikit_reload_keyboard_toolbar(UIViewController *controller);

/* A view or a layout guide, as the sides of a hosted page. */
@protocol LuaHorizontalEdges
@property(readonly, strong) NSLayoutXAxisAnchor *leadingAnchor;
@property(readonly, strong) NSLayoutXAxisAnchor *trailingAnchor;
@end

@implementation LuaHostingController
- (BOOL)prefersStatusBarHidden {
	return self.statusBarHidden || [super prefersStatusBarHidden];
}
- (BOOL)prefersInterfaceOrientationLocked {
	return self.orientation.length > 0;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
	if ([self.orientation isEqualToString:@"landscape"]) return UIInterfaceOrientationMaskLandscape;
	if ([self.orientation isEqualToString:@"portrait"]) return UIInterfaceOrientationMaskPortrait;
	return [super supportedInterfaceOrientations];
}

- (BOOL)ignoresTopSafeArea {
	NSString *safeArea = self.luaRoot.ignoresSafeArea;
	return [safeArea isEqualToString:@"top"]
		|| [safeArea isEqualToString:@"all"]
		|| [safeArea isEqualToString:@"edges"];
}

- (void)updateHostSafeAreaPadding {
	CGFloat topInset = [self ignoresTopSafeArea] ? 0 : self.view.safeAreaInsets.top;
	objc_setAssociatedObject(self.luaRoot, &kHostSafeAreaTopKey, @(topInset),
		OBJC_ASSOCIATION_RETAIN);
	[self updateBottomSafeAreaPaddingInView:self.luaRoot];
}

- (void)updateBottomSafeAreaPaddingInView:(UIView *)view {
	if (view.safeAreaInsetBottom) {
		// The keyboard guide shortens the hosted root when the keyboard is up.
		// Its inset belongs only below a root that reaches the view bottom.
		BOOL keyboardVisible = CGRectGetMaxY(self.luaRoot.frame)
			< CGRectGetMaxY(self.view.bounds) - kHostLayoutEdgeTolerance;
		CGFloat bottomInset = keyboardVisible ? view.keyboardBottomInset
			: MAX(self.view.safeAreaInsets.bottom, view.minimumBottomInset);
		UITabBar *tabBar = self.tabBarController.tabBar;
		if (tabBar && !tabBar.hidden && tabBar.window == self.view.window) {
			CGRect tabFrame = [tabBar.superview convertRect:tabBar.frame toView:self.view];
			// The hosted root already ends where the external tab bar begins.
			if (CGRectGetMinY(tabFrame) >= CGRectGetMaxY(self.luaRoot.frame) - kHostLayoutEdgeTolerance)
				bottomInset = 0;
		}
		objc_setAssociatedObject(view, &kHostSafeAreaBottomKey,
			@(bottomInset), OBJC_ASSOCIATION_RETAIN);
		/* Concentric with the display's corners: match the device's own bottom
		 * inset (the home indicator), never a tab bar's, which is far taller. */
		if (view.matchBottomHorizontalInset) {
			CGFloat deviceInset = MAX(self.view.window.safeAreaInsets.bottom, view.minimumBottomInset);
			view.paddingHorizontal = keyboardVisible ? view.horizontalInset
				: MAX(view.horizontalInset, MIN(bottomInset, deviceInset));
		}
	}
	for (UIView *child in view.subviews) {
		[self updateBottomSafeAreaPaddingInView:child];
	}
}

/* A page that overrides its appearance re-derives the status bar style,
 * which follows the page's resolved trait collection. */
- (void)setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)style {
	[super setOverrideUserInterfaceStyle:style];
	[self setNeedsStatusBarAppearanceUpdate];
	[self.navigationController setNeedsStatusBarAppearanceUpdate];
	[self.tabBarController setNeedsStatusBarAppearanceUpdate];
}

- (instancetype)initWithLuaView:(UIView *)view {
	self = [super initWithNibName:nil bundle:nil];
	_luaRoot = view;
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.systemBackgroundColor;
	if (!self.luaRoot) return;
	[self.view addSubview:self.luaRoot];
	self.luaRoot.translatesAutoresizingMaskIntoConstraints = NO;
	self.view.keyboardLayoutGuide.usesBottomSafeArea = NO;
	// The Lua root owns the full window so safe-area regions keep the app
	// background. Insets are handed to the layout engine once, including
	// when the keyboard is hidden. A sidebar floats over the content beside
	// it and reports its width as a side inset, which nothing may sit under.
	id<LuaHorizontalEdges> sides = self.splitViewController
		? (id<LuaHorizontalEdges>)self.view.safeAreaLayoutGuide : (id<LuaHorizontalEdges>)self.view;
	[NSLayoutConstraint activateConstraints:@[
		[self.luaRoot.topAnchor constraintEqualToAnchor:self.view.topAnchor],
		[self.luaRoot.leadingAnchor constraintEqualToAnchor:sides.leadingAnchor],
		[self.luaRoot.trailingAnchor constraintEqualToAnchor:sides.trailingAnchor],
		[self.luaRoot.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
	]];
}

- (void)viewSafeAreaInsetsDidChange {
	[super viewSafeAreaInsetsDidChange];
	[self updateHostSafeAreaPadding];
	[self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	/* The keyboard guide has already shortened the root. Mark opted-in
	 * transcripts before layout so the latest line stays in view. A keyboard
	 * toolbar that appears while typing shortens the root once more, and the
	 * latest line stays in view then too. */
	CGFloat rootHeight = CGRectGetHeight(self.luaRoot.bounds);
	BOOL keyboardVisible = rootHeight > 0
		&& CGRectGetMaxY(self.luaRoot.frame)
			< CGRectGetMaxY(self.view.bounds) - kHostLayoutEdgeTolerance;
	if (keyboardVisible && (!self.keyboardWasVisible
			|| rootHeight < self.keyboardRootHeight - kHostLayoutEdgeTolerance))
		uikit_scroll_mark_keyboard(self.luaRoot);
	self.keyboardWasVisible = keyboardVisible;
	self.keyboardRootHeight = rootHeight;
	[self updateHostSafeAreaPadding];
	layout_recursive(self.luaRoot, self.luaRoot.bounds.size.width);
	[self registerContentScrollView];
}

/* The page's primary vertical scroll view is its content scroll view, as a
 * SwiftUI ScrollView is: iOS 26 then draws the scroll edge effect under the
 * navigation and tab bars, and collapses a large title while it scrolls. */
static UIScrollView *uikit_primary_scroll_view(UIView *view) {
	if ([view isKindOfClass:UIScrollView.class] && !view.hidden) {
		UIScrollView *scroll = (UIScrollView *)view;
		if (!(scroll.alwaysBounceHorizontal && !scroll.alwaysBounceVertical)) return scroll;
		return nil;
	}
	for (UIView *child in view.subviews) {
		UIScrollView *found = uikit_primary_scroll_view(child);
		if (found) return found;
	}
	return nil;
}

- (void)registerContentScrollView {
	UIScrollView *scroll = uikit_primary_scroll_view(self.luaRoot);
	if ([self contentScrollViewForEdge:NSDirectionalRectEdgeTop] == scroll) return;
	[self setContentScrollView:scroll forEdge:NSDirectionalRectEdgeTop | NSDirectionalRectEdgeBottom];
}

/* Retire the accessory before ending editing: otherwise UIKit keeps its
 * height in the keyboard layout guide after the page has left. Restore it
 * on appearance so navigating back (including a cancelled pop) can edit. */
- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	/* Back from the content to a sidebar that fills the screen. */
	if (self.splitViewController)
		uikit_sync_sidebar_selection(self.viewIfLoaded, self.splitViewController.collapsed);
	objc_setAssociatedObject(self, &kKeyboardToolbarSuppressedKey, nil, OBJC_ASSOCIATION_RETAIN);
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	objc_setAssociatedObject(self, &kKeyboardToolbarSuppressedKey, @YES, OBJC_ASSOCIATION_RETAIN);
	uikit_reload_keyboard_toolbar(self);
	[self.view endEditing:YES];
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	if (!self.isMovingFromParentViewController && !self.isBeingDismissed) return;
	LuaReg *callback = self.disappearCallback;
	self.disappearCallback = nil;
	if (!callback) return;
	lua_State *L = lua_reg_live_state(callback);
	if (L && lua_reg_push(callback))
		lua_objc_pcall(L, 0, 0, "hosting controller disappear");
	[callback dispose];
}

- (void)dealloc {
	[_disappearCallback dispose];
}
@end

static UIViewController *check_view_controller(lua_State *L, int idx) {
	ObjCRef *ref = luaL_testudata(L, idx, "uiviewcontroller");
	if (ref) {
		id obj = (__bridge id)ref->ptr;
		if ([obj isKindOfClass:[UIViewController class]]) return obj;
	}
	id obj = check_objc(L, idx);
	if ([obj isKindOfClass:[UIViewController class]]) return obj;
	if ([obj isKindOfClass:[UIView class]]) {
		return [[LuaHostingController alloc] initWithLuaView:(UIView *)obj];
	}
	luaL_typeerror(L, idx, "uiviewcontroller or uiview");
	return nil;
}

static int bridge_hosting_controller(lua_State *L) {
	BOOL hidesNavigationBar = lua_toboolean(L, 3);
	id obj = check_objc(L, 1);
	if ([obj isKindOfClass:[UIViewController class]]) {
		objc_setAssociatedObject(obj, &kNavigationBarHiddenKey,
			@(hidesNavigationBar), OBJC_ASSOCIATION_RETAIN);
		push_objc(L, obj, "uiviewcontroller");
		return 1;
	}
	if (![obj isKindOfClass:[UIView class]]) {
		luaL_typeerror(L, 1, "uiview or uiviewcontroller");
	}
	UIView *view = (UIView *)obj;
	LuaHostingController *vc =
		[[LuaHostingController alloc] initWithLuaView:view];
	objc_setAssociatedObject(vc, &kNavigationBarHiddenKey,
		@(hidesNavigationBar), OBJC_ASSOCIATION_RETAIN);
	if (lua_isfunction(L, 2))
		vc.disappearCallback = lua_reg_create(L, 2, YES);
	push_objc(L, vc, "uiviewcontroller");
	return 1;
}

static int bridge_install_scene(lua_State *L) {
	UIViewController *root = check_view_controller(L, 1);
	const char *title = luaL_optstring(L, 2, "");
	const char *orientation = luaL_optstring(L, 3, NULL);
	UIWindow *window = LRTApplicationWindow();
	if (!window) {
		return luaL_error(L, "UIKit.Window requires an attached UIWindowScene");
	}
	if ([root isKindOfClass:LuaHostingController.class]) {
		((LuaHostingController *)root).statusBarHidden = lua_toboolean(L, 4);
		((LuaHostingController *)root).orientation = orientation ? @(orientation) : nil;
	}
	window.rootViewController = root;
	window.accessibilityLabel = @(title);
	[window makeKeyAndVisible];
	/* A locked orientation turns the screen now, not at the next rotation. */
	if (orientation) {
		[root setNeedsUpdateOfSupportedInterfaceOrientations];
		if (@available(iOS 26.0, *)) [root setNeedsUpdateOfPrefersInterfaceOrientationLocked];
		UIInterfaceOrientationMask mask = root.supportedInterfaceOrientations;
		[window.windowScene requestGeometryUpdateWithPreferences:
			[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask] errorHandler:nil];
	}
	push_objc(L, window, "uiwindow");
	return 1;
}
