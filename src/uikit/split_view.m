#pragma mark - Window with a sidebar (UISplitViewController)

/* The sidebar and the content side by side where there is room, and one
 * screen at a time where there is not: the sidebar first, the content pushed
 * over it by `showContent`. UIKit decides which from the size class. */
@interface LuaSplitViewController : UISplitViewController <UISplitViewControllerDelegate>
@property(nonatomic, strong) UIViewController *sidebarRoot;
@property(nonatomic) BOOL contentChosen;
@property(nonatomic, strong) NSNumber *appliedCollapse;
@end

@implementation LuaSplitViewController
- (UISplitViewControllerColumn)splitViewController:(UISplitViewController *)split
		topColumnForCollapsingToProposedTopColumn:(UISplitViewControllerColumn)proposed {
	return self.contentChosen ? UISplitViewControllerColumnSecondary : UISplitViewControllerColumnPrimary;
}

/* Beside the content the sidebar shows UIKit's own sidebar material; alone it
 * is an ordinary page. */
- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	if (self.appliedCollapse && self.appliedCollapse.boolValue == self.collapsed) return;
	self.appliedCollapse = @(self.collapsed);
	self.sidebarRoot.view.backgroundColor = self.collapsed ? UIColor.systemBackgroundColor : UIColor.clearColor;
	uikit_sync_sidebar_selection(self.sidebarRoot.view, self.collapsed);
}
@end

static int bridge_split_view(lua_State *L) {
	UINavigationController *sidebar = lua_objc_check_object(L, 1, UINavigationController.class, "sidebar");
	UINavigationController *content = lua_objc_check_object(L, 2, UINavigationController.class, "content");
	LuaSplitViewController *split = [[LuaSplitViewController alloc]
		initWithStyle:UISplitViewControllerStyleDoubleColumn];
	split.sidebarRoot = sidebar.viewControllers.firstObject;
	split.delegate = split;
	split.preferredDisplayMode = UISplitViewControllerDisplayModeOneBesideSecondary;
	split.preferredSplitBehavior = UISplitViewControllerSplitBehaviorTile;
	if (lua_isnumber(L, 3)) {
		CGFloat width = lua_tonumber(L, 3);
		split.maximumPrimaryColumnWidth = width;
		split.preferredPrimaryColumnWidth = width;
	}
	[split setViewController:sidebar forColumn:UISplitViewControllerColumnPrimary];
	[split setViewController:content forColumn:UISplitViewControllerColumnSecondary];
	push_objc(L, split, "uiviewcontroller");
	return 1;
}

static int bridge_show_content(lua_State *L) {
	UIWindow *window = lua_objc_check_object(L, 1, UIWindow.class, "showContent");
	LuaSplitViewController *split = (LuaSplitViewController *)window.rootViewController;
	if (![split isKindOfClass:LuaSplitViewController.class])
		return luaL_error(L, "showContent requires a window with a sidebar");
	split.contentChosen = YES;
	if (split.collapsed) [split showColumn:UISplitViewControllerColumnSecondary];
	return 0;
}
