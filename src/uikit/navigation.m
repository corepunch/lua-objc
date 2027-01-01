#pragma mark - UITabBarController bridge

@interface LuaTabBarControllerDelegate : NSObject <UITabBarControllerDelegate>
@property (nonatomic, strong) LuaReg *selection;
@end

@implementation LuaTabBarControllerDelegate
- (void)dealloc {
	[_selection dispose];
}

- (void)tabBarController:(UITabBarController *)tabBarController
		didSelectTab:(UITab *)selectedTab previousTab:(UITab *)previousTab {
	lua_State *L = lua_reg_live_state(_selection);
	if (!L) return;
	int top = lua_gettop(L);
	if (!lua_reg_push(_selection)) return;
	push_objc(L, tabBarController, "uiviewcontroller");
	lua_pushinteger(L, [tabBarController.tabs indexOfObject:selectedTab]);
	if (lua_pcall(L, 2, 0, 0) != LUA_OK) {
		fprintf(stderr, "tab selection error: %s\n", lua_tostring(L, -1));
		lua_pop(L, 1);
	}
	lua_settop(L, top);
}
@end

static char kTabBarDelegateKey;

/* The accessory host (LuaTabAccessoryHost) is shared with the preview, which
 * places the same kind of capsule over a hosted app (preview.m).
 * `accessoryHidden` is SwiftUI's `tabViewBottomAccessory(isEnabled:)`: the
 * accessory keeps its content and state while it is removed from the bar. */
@interface LuaTabBarController : UITabBarController
@property(nonatomic, strong) UITabAccessory *luaAccessory API_AVAILABLE(ios(26.0));
@property(nonatomic) BOOL accessoryHidden;
@end
@implementation LuaTabBarController
- (void)setAccessoryHidden:(BOOL)hidden {
	_accessoryHidden = hidden;
	if (@available(iOS 26.0, *)) {
		[self setBottomAccessory:hidden ? nil : self.luaAccessory
			animated:self.viewIfLoaded.window != nil && !UIAccessibilityIsReduceMotionEnabled()];
	}
}
@end

static int bridge_tabview_accessory(lua_State *L) {
	LuaTabBarController *tbc = lua_objc_check_object(L, 1, [LuaTabBarController class], "TabView");
	UIView *content = check_view(L, 2);
	if (@available(iOS 26.0, *)) {
		LuaTabAccessoryHost *host = [[LuaTabAccessoryHost alloc] initWithFrame:CGRectZero];
		host.luaContent = content;
		[host addSubview:content];
		tbc.luaAccessory = [[UITabAccessory alloc] initWithContentView:host];
		tbc.accessoryHidden = lua_toboolean(L, 3);
	}
	return 0;
}

static int bridge_tabview(lua_State *L) {
	LuaTabBarController *tbc = [[LuaTabBarController alloc] init];
	static const char *const behaviors[] = { "automatic", "never", "onScroll", "onScrollUp", "onScrollDown", NULL };
	int behavior = luaL_checkoption(L, 1, "automatic", behaviors);
	if (@available(iOS 26.0, *)) {
		static const UITabBarMinimizeBehavior nativeBehaviors[] = {
			UITabBarMinimizeBehaviorAutomatic, UITabBarMinimizeBehaviorNever,
			UITabBarMinimizeBehaviorOnScrollDown, UITabBarMinimizeBehaviorOnScrollUp,
			UITabBarMinimizeBehaviorOnScrollDown,
		};
		tbc.tabBarMinimizeBehavior = nativeBehaviors[behavior];
	}
	push_objc(L, tbc, "uiviewcontroller");
	return 1;
}

/* A page's back-button display mode applies to the previous page's item,
 * which UIKit renders as this page's back button. */
static char kPageBackButtonModeKey;

@interface LuaNavigationController : UINavigationController <UINavigationControllerDelegate>
@property(nonatomic, readonly) NSInteger depth;
@property(nonatomic, readonly) UIViewController *currentController;
@end
@implementation LuaNavigationController
- (NSInteger)depth { return self.viewControllers.count; }
/* The page decides the status bar: a page forced dark (a reader's Night
 * theme) needs light status text whatever the system appearance is. */
- (UIViewController *)childViewControllerForStatusBarStyle { return self.topViewController; }
- (UIViewController *)currentController { return self.topViewController; }
- (void)navigationController:(UINavigationController *)navigation willShowViewController:(UIViewController *)controller animated:(BOOL)animated {
	[navigation setNavigationBarHidden:[objc_getAssociatedObject(controller, &kNavigationBarHiddenKey) boolValue] animated:animated];
	if (controller.toolbarItems.count || !navigation.toolbarHidden)
		[navigation setToolbarHidden:controller.toolbarItems.count == 0 animated:animated];
	NSNumber *backMode = objc_getAssociatedObject(controller, &kPageBackButtonModeKey);
	NSUInteger index = [navigation.viewControllers indexOfObject:controller];
	if (backMode && index != NSNotFound && index > 0)
		navigation.viewControllers[index - 1].navigationItem.backButtonDisplayMode = backMode.integerValue;
}
@end

static int bridge_UIKitNavigation_stack(lua_State *L) {
	UIViewController *root = check_view_controller(L, 1);
	LuaNavigationController *nav = [[LuaNavigationController alloc] initWithRootViewController:root];
	BOOL hidden = lua_toboolean(L, 2);
	objc_setAssociatedObject(root, &kNavigationBarHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN);
	nav.navigationBarHidden = hidden;
	nav.delegate = nav;
	push_objc(L, nav, "uiviewcontroller");
	return 1;
}

static int bridge_UIKitNavigation_push(lua_State *L) {
	UINavigationController *nav = (UINavigationController *)check_objc(L, 1);
	UIViewController *controller = check_view_controller(L, 2);
	const char *title = luaL_optstring(L, 3, "");
	if (title && title[0]) controller.title = [NSString stringWithUTF8String:title];
	[nav pushViewController:controller animated:!UIAccessibilityIsReduceMotionEnabled()];
	return 0;
}

/* Navigation bars own their custom views' frames. A retained template can
 * start empty and gain content after the item is installed, so publish its
 * current fitting size and lay it out whenever UIKit sizes the item. */
@interface LuaToolbarItemHost : UIView
@property(nonatomic, strong) UIView *luaContent;
@property(nonatomic) CGFloat maximumWidth;
@end
@implementation LuaToolbarItemHost
- (CGSize)sizeThatFits:(CGSize)proposal {
	return measure_size(self.luaContent, CGSizeMake(MIN(proposal.width, self.maximumWidth), proposal.height));
}
- (CGSize)intrinsicContentSize {
	return [self sizeThatFits:CGSizeMake(self.maximumWidth, CGFLOAT_MAX)];
}
- (void)layoutSubviews {
	[super layoutSubviews];
	self.luaContent.frame = self.bounds;
	layout_recursive(self.luaContent, self.bounds.size.width);
}
@end

static UIView *page_toolbar_view(UIView *view, CGFloat maxWidth) {
	LuaToolbarItemHost *host = [[LuaToolbarItemHost alloc] initWithFrame:CGRectZero];
	host.luaContent = view;
	host.maximumWidth = maxWidth;
	[host addSubview:view];
	CGSize size = host.intrinsicContentSize;
	host.frame = CGRectMake(0, 0, size.width, size.height);
	[host setNeedsLayout];
	return host;
}

/* The bar above the keyboard for a page's `keyboard` toolbar items, set as
 * the editing input's inputAccessoryView. UIInputView supplies the keyboard's
 * system background. Items share one row: fixed-width items take their fitting width and items
 * that want more (maxWidth="infinity") split what remains. While every item
 * is hidden the input has no accessory at all. Showing or hiding the bar goes
 * through -reloadInputViews on the editing input, the documented way to
 * change input views; resizing a live accessory to zero instead leaves the
 * keyboard layout guide short by the old bar's height. */
@interface LuaKeyboardToolbar : UIInputView
@property(nonatomic, copy) NSArray<UIView *> *items;
/* The input that last asked for the bar; reloaded when visibility flips. */
@property(nonatomic, weak) UIResponder *input;
@property(nonatomic, readonly) BOOL hasVisibleItems;
- (void)sizeToItems;
@end
@implementation LuaKeyboardToolbar {
	BOOL _shown;
}
static void *kKeyboardToolbarHiddenContext = &kKeyboardToolbarHiddenContext;
- (instancetype)initWithItems:(NSArray<UIView *> *)items {
	self = [super initWithFrame:CGRectZero inputViewStyle:UIInputViewStyleKeyboard];
	if (!self) return nil;
	_items = [items copy];
	for (UIView *item in _items) {
		[self addSubview:item];
		[item addObserver:self forKeyPath:@"hidden" options:0 context:kKeyboardToolbarHiddenContext];
	}
	_shown = self.hasVisibleItems;
	return self;
}
- (void)dealloc {
	for (UIView *item in _items) [item removeObserver:self forKeyPath:@"hidden" context:kKeyboardToolbarHiddenContext];
}
- (BOOL)hasVisibleItems {
	for (UIView *item in _items) if (!item.hidden) return YES;
	return NO;
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
		change:(NSDictionary *)change context:(void *)context {
	if (context != kKeyboardToolbarHiddenContext) {
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
		return;
	}
	BOOL shown = self.hasVisibleItems;
	if (shown != _shown) {
		_shown = shown;
		if (shown) [self sizeToItems];
		if (_input.isFirstResponder) [_input reloadInputViews];
	}
	[self setNeedsLayout];
}
/* The bar has one fixed height for as long as it is attached, taken from its
 * items when it is shown. The keyboard layout guide takes the bar's height
 * at that moment and does not follow it afterwards: a bar that sized itself
 * later (a flexible height with an intrinsic size) covered the content above
 * the keyboard when it grew, and left the guide short when it shrank. */
- (void)sizeToItems {
	CGRect frame = self.frame;
	if (frame.size.width <= 0 && [_input isKindOfClass:UIView.class])
		frame.size.width = ((UIView *)_input).window.bounds.size.width;
	self.frame = frame;
	CGFloat height = 0;
	for (UIView *item in _items)
		if (!item.hidden) height = MAX(height, measure_size(item, CGSizeMake([self itemWidth], CGFLOAT_MAX)).height);
	frame.size.height = height;
	self.frame = frame;
}
- (CGFloat)itemWidth {
	UIScreen *screen = self.window.windowScene.screen;
	CGFloat width = self.bounds.size.width ?: self.window.bounds.size.width ?: screen.bounds.size.width;
	return MAX(0, width);
}
- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat available = [self itemWidth];
	NSMutableArray<UIView *> *visible = [NSMutableArray array];
	for (UIView *item in _items) if (!item.hidden) [visible addObject:item];
	if (visible.count == 0) return;
	available -= (visible.count - 1) * kKeyboardToolbarSpacing;
	CGFloat fixed = 0;
	NSUInteger flexible = 0;
	CGSize sizes[visible.count];
	for (NSUInteger index = 0; index < visible.count; index++) {
		sizes[index] = measure_size(visible[index], CGSizeMake(available, CGFLOAT_MAX));
		if (sizes[index].width >= available) flexible++;
		else fixed += sizes[index].width;
	}
	CGFloat share = flexible ? MAX(0, available - fixed) / flexible : 0;
	CGFloat x = 0;
	for (NSUInteger index = 0; index < visible.count; index++) {
		CGFloat width = sizes[index].width >= available ? share : sizes[index].width;
		CGFloat y = floor((self.bounds.size.height - sizes[index].height) / 2);
		visible[index].frame = CGRectMake(x, y, width, sizes[index].height);
		layout_recursive(visible[index], width);
		x += width + kKeyboardToolbarSpacing;
	}
}
@end

/* The bar for an input that is about to edit, or nil while it shows nothing. */
static UIView *keyboard_toolbar_for_input(LuaKeyboardToolbar *toolbar, UIResponder *input) {
	BOOL newInput = toolbar.input != input;
	toolbar.input = input;
	if (!toolbar.hasVisibleItems) return nil;
	if (newInput || toolbar.frame.size.height <= 0) [toolbar sizeToItems];
	return toolbar;
}

static void uikit_reload_keyboard_toolbar(UIViewController *controller) {
	LuaKeyboardToolbar *toolbar = objc_getAssociatedObject(controller, &kKeyboardToolbarKey);
	if (toolbar.input.isFirstResponder) [toolbar.input reloadInputViews];
}

/* SwiftUI .toolbar placements for a navigation destination. `principal`
 * becomes the title view; leading placements sit beside the back button;
 * `keyboard` items ride above the keyboard (LuaKeyboardToolbar). */
static NSArray<UIMenuElement *> *page_menu_elements(lua_State *L, int index) {
	int list = lua_absindex(L, index);
	NSMutableArray *elements = [NSMutableArray array];
	for (NSInteger i = 1, n = luaL_len(L, list); i <= n; i++) {
		lua_rawgeti(L, list, i);
		int item = lua_gettop(L);
		lua_getfield(L, item, "title");
		NSString *title = @(luaL_optstring(L, -1, ""));
		lua_getfield(L, item, "items");
		if (lua_istable(L, -1)) {
			[elements addObject:[UIMenu menuWithTitle:title image:nil identifier:nil options:UIMenuOptionsDisplayInline
				children:page_menu_elements(L, -1)]];
		} else {
			lua_getfield(L, item, "systemImage");
			const char *symbol = luaL_optstring(L, -1, "");
			lua_getfield(L, item, "action");
			LuaReg *callback = lua_reg_opt(L, -1);
			UIAction *action = [UIAction actionWithTitle:title image:symbol[0] ? [UIImage systemImageNamed:@(symbol)] : nil
				identifier:nil handler:^(__unused UIAction *sender) {
					lua_State *state = lua_reg_live_state(callback);
					if (state && lua_reg_push(callback)) lua_objc_pcall(state, 0, 0, "toolbar menu");
				}];
			lua_getfield(L, item, "checked");
			if (lua_toboolean(L, -1)) action.state = UIMenuElementStateOn;
			lua_getfield(L, item, "disabled");
			if (!callback || lua_toboolean(L, -1)) action.attributes = UIMenuElementAttributesDisabled;
			[elements addObject:action];
		}
		lua_settop(L, item - 1);
	}
	return elements;
}

static int bridge_UIKitNavigation_page_toolbar(lua_State *L) {
	UIViewController *controller = check_view_controller(L, 1);
	luaL_checktype(L, 2, LUA_TTABLE);
	UINavigationItem *navigationItem = controller.navigationItem;
	NSMutableArray<UIBarButtonItem *> *leading = [NSMutableArray array];
	NSMutableArray<UIBarButtonItem *> *trailing = [NSMutableArray array];
	NSMutableArray<UIBarButtonItem *> *bottom = [NSMutableArray array];
	NSMutableArray<UIView *> *keyboard = [NSMutableArray array];
	lua_Integer count = luaL_len(L, 2);
	for (lua_Integer i = 1; i <= count; i++) {
		lua_rawgeti(L, 2, i);
		int item = lua_gettop(L);
		lua_getfield(L, item, "placement");
		NSString *placement = lua_isstring(L, -1) ? @(lua_tostring(L, -1)) : @"automatic";
		lua_getfield(L, item, "view");
		UIView *view = lua_isnil(L, -1) ? nil : check_view(L, -1);
		lua_getfield(L, item, "icon");
		NSString *icon = lua_isstring(L, -1) ? @(lua_tostring(L, -1)) : @"";
		lua_getfield(L, item, "label");
		NSString *label = lua_isstring(L, -1) ? @(lua_tostring(L, -1)) : @"";
		lua_getfield(L, item, "action");
		LuaReg *action = lua_isfunction(L, -1) ? lua_reg_create(L, -1, YES) : nil;
		lua_getfield(L, item, "systemItem");
		NSString *systemItem = lua_isstring(L, -1) ? @(lua_tostring(L, -1)) : nil;
		if ([placement isEqualToString:@"keyboard"]) {
			if (!view) return luaL_error(L, "a keyboard ToolbarItem requires one view child");
			[keyboard addObject:view];
		} else if ([placement isEqualToString:@"principal"]) {
			if (view) navigationItem.titleView = page_toolbar_view(view, kNavigationTitleMaxWidth);
		} else {
			UIBarButtonItem *barItem;
			if (systemItem.length) {
				UIBarButtonSystemItem kind;
				if ([systemItem isEqualToString:@"flexibleSpace"]) kind = UIBarButtonSystemItemFlexibleSpace;
				else if ([systemItem isEqualToString:@"done"]) kind = UIBarButtonSystemItemDone;
				else if ([systemItem isEqualToString:@"cancel"]) kind = UIBarButtonSystemItemCancel;
				else return luaL_error(L, "systemItem must be 'done' or 'cancel'");
				barItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:kind
					target:[LuaButtonTarget shared] action:@selector(onAction:)];
				if (action) objc_setAssociatedObject(barItem, &kCallbackKey, action, OBJC_ASSOCIATION_RETAIN);
			} else if (view) {
				barItem = [[UIBarButtonItem alloc] initWithCustomView:page_toolbar_view(view, kNavigationTitleMaxWidth)];
			} else {
				UIImage *image = icon.length ? [UIImage systemImageNamed:icon] : nil;
				barItem = image
					? [[UIBarButtonItem alloc] initWithImage:image style:UIBarButtonItemStylePlain
						target:[LuaButtonTarget shared] action:@selector(onAction:)]
					: [[UIBarButtonItem alloc] initWithTitle:label style:UIBarButtonItemStylePlain
						target:[LuaButtonTarget shared] action:@selector(onAction:)];
				if (action) objc_setAssociatedObject(barItem, &kCallbackKey, action, OBJC_ASSOCIATION_RETAIN);
			}
			barItem.accessibilityLabel = label.length ? label : nil;
			lua_getfield(L, item, "id");
			if (lua_isstring(L, -1)) barItem.accessibilityIdentifier = @(lua_tostring(L, -1));
			lua_getfield(L, item, "disabled");
			barItem.enabled = !lua_toboolean(L, -1);
			lua_getfield(L, item, "tint");
			if (lua_isstring(L, -1)) barItem.tintColor = lua_objc_uikit_system_color(lua_tostring(L, -1));
			lua_getfield(L, item, "prominent");
			// Filled glass keeps a label readable over photos. Earlier bars are opaque.
			if (@available(iOS 26.0, *)) {
				if (lua_toboolean(L, -1)) barItem.style = UIBarButtonItemStyleProminent;
			}
			lua_getfield(L, item, "menuItems");
			if (lua_istable(L, -1)) {
				barItem.target = nil;
				barItem.action = NULL;
				barItem.menu = [UIMenu menuWithChildren:page_menu_elements(L, -1)];
			}
			BOOL isLeading = [placement isEqualToString:@"topBarLeading"]
				|| [placement isEqualToString:@"navigation"]
				|| [placement isEqualToString:@"cancellationAction"];
			if ([placement isEqualToString:@"bottomBar"]) [bottom addObject:barItem];
			else [isLeading ? leading : trailing addObject:barItem];
		}
		lua_settop(L, item - 1);
	}
	navigationItem.leftItemsSupplementBackButton = YES;
	navigationItem.leftBarButtonItems = leading;
	navigationItem.rightBarButtonItems = trailing;
	if (bottom.count || controller.toolbarItems.count) {
		controller.toolbarItems = bottom;
		if (controller.navigationController.topViewController == controller)
			[controller.navigationController setToolbarHidden:bottom.count == 0 animated:NO];
	}
	objc_setAssociatedObject(controller, &kKeyboardToolbarKey,
		keyboard.count ? [[LuaKeyboardToolbar alloc] initWithItems:keyboard] : nil, OBJC_ASSOCIATION_RETAIN);

	if (lua_istable(L, 3)) {
		lua_getfield(L, 3, "backButtonDisplayMode");
		const char *backMode = lua_tostring(L, -1);
		if (backMode) {
			UINavigationItemBackButtonDisplayMode mode;
			if (strcmp(backMode, "minimal") == 0) mode = UINavigationItemBackButtonDisplayModeMinimal;
			else if (strcmp(backMode, "generic") == 0) mode = UINavigationItemBackButtonDisplayModeGeneric;
			else if (strcmp(backMode, "default") == 0) mode = UINavigationItemBackButtonDisplayModeDefault;
			else return luaL_error(L, "backButtonDisplayMode must be 'default', 'generic', or 'minimal'");
			objc_setAssociatedObject(controller, &kPageBackButtonModeKey, @(mode), OBJC_ASSOCIATION_RETAIN);
		}
		lua_pop(L, 1);
	}
	return 0;
}

static int bridge_UIKitNavigation_pop(lua_State *L) {
	UINavigationController *nav = (UINavigationController *)check_objc(L, 1);
	[nav popViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled()];
	return 0;
}

@interface LuaNavigationLinkTarget : NSObject
@property (nonatomic, weak) UINavigationController *navigation;
@property (nonatomic, strong) UIViewController *destination;
@end

@implementation LuaNavigationLinkTarget
- (void)onAction:(id)sender {
	if (self.navigation && self.destination)
		[self.navigation pushViewController:self.destination animated:NO];
}
@end

static int bridge_UIKitNavigation_link(lua_State *L) {
	UINavigationController *navigation =
		(UINavigationController *)check_objc(L, 1);
	UIViewController *destination = check_view_controller(L, 2);
	const char *title = luaL_optstring(L, 3, "");
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	[button setTitle:[NSString stringWithUTF8String:title]
		forState:UIControlStateNormal];
	LuaNavigationLinkTarget *target = [[LuaNavigationLinkTarget alloc] init];
	target.navigation = navigation;
	target.destination = destination;
	[button addTarget:target action:@selector(onAction:)
		forControlEvents:UIControlEventTouchUpInside];
	objc_setAssociatedObject(button, &kCallbackKey, target,
		OBJC_ASSOCIATION_RETAIN);
	[button sizeToFit];
	push_objc(L, button, "uiview");
	return 1;
}

/* Tabs use the iOS 18+ UITab API so a `search` role becomes a UISearchTab:
 * iOS 26 separates it from the other tabs as its own Liquid Glass button,
 * and keeps it beside the minimized bar while content scrolls. */
static int bridge_UIKitTabView_addTab(lua_State *L) {
	UITabBarController *tbc = lua_objc_check_object(L, 1, [UITabBarController class], "TabView");
	UIViewController *vc = check_view_controller(L, 2);
	NSString *title = @(luaL_optstring(L, 3, ""));
	NSString *systemImage = @(luaL_optstring(L, 4, ""));
	BOOL search = strcmp(luaL_optstring(L, 5, ""), "search") == 0;
	UIViewController *(^provider)(UITab *) = ^UIViewController *(UITab *tab) { return vc; };
	UITab *tab = search
		? [[UISearchTab alloc] initWithViewControllerProvider:provider]
		: [[UITab alloc] initWithTitle:title
			image:systemImage.length ? [UIImage systemImageNamed:systemImage] : nil
			identifier:[NSString stringWithFormat:@"tab.%lu", (unsigned long)tbc.tabs.count]
			viewControllerProvider:provider];
	if (search && title.length) tab.title = title;
	tbc.tabs = [(tbc.tabs ?: @[]) arrayByAddingObject:tab];
	push_objc(L, vc, "uiviewcontroller");
	return 1;
}

static int bridge_UIKitTabView_selectTab(lua_State *L) {
	UITabBarController *tbc = lua_objc_check_object(L, 1, [UITabBarController class], "TabView");
	NSInteger index = (NSInteger)luaL_checkinteger(L, 2);
	if (index >= 0 && index < (NSInteger)tbc.tabs.count) tbc.selectedTab = tbc.tabs[index];
	return 0;
}

static int bridge_UIKitTabView_onChange(lua_State *L) {
	id obj = check_objc(L, 1);
	UITabBarController *tbc = (UITabBarController *)obj;
	LuaReg *callback = lua_reg_opt(L, 2);

	LuaTabBarControllerDelegate *existing = objc_getAssociatedObject(
		tbc, &kTabBarDelegateKey);
	if (existing) {
		tbc.delegate = nil;
		objc_setAssociatedObject(tbc, &kTabBarDelegateKey, nil,
			OBJC_ASSOCIATION_RETAIN);
	}

	if (callback) {
		LuaTabBarControllerDelegate *delegate =
			[[LuaTabBarControllerDelegate alloc] init];
		delegate.selection = callback;
		tbc.delegate = delegate;
		objc_setAssociatedObject(tbc, &kTabBarDelegateKey,
			delegate, OBJC_ASSOCIATION_RETAIN);
	}
	return 0;
}

static int bridge_pop_to_page(lua_State *L) {
	UINavigationController *nav = (UINavigationController *)check_view_controller(L, 1);
	UIViewController *page = check_view_controller(L, 2);
	if (![nav.viewControllers containsObject:page]) return luaL_error(L, "page is not on this navigation stack");
	[nav popToViewController:page animated:!UIAccessibilityIsReduceMotionEnabled()];
	return 0;
}

static int bridge_content_height(lua_State *L) {
	UIViewController *controller = check_view_controller(L, 1);
	UIWindow *window = controller.view.window ?: LRTApplicationWindow();
	CGFloat height = window.safeAreaLayoutGuide.layoutFrame.size.height;
	UINavigationController *nav = controller.navigationController;
	if (nav && !nav.navigationBarHidden) height -= nav.navigationBar.bounds.size.height;
	lua_pushnumber(L, height);
	return 1;
}
