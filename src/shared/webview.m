#pragma mark - WebView

/* WKWebView for SwiftUI's WebView, on AppKit and UIKit. Navigation state
 * (URL, title, progress, back/forward) and loading and error events go to
 * one Lua callback as (event, value); lua/ui/webpage.lua turns them into an
 * observable WebPage and sends actions back through _webViewAction. */

#import <WebKit/WebKit.h>

@interface LuaWebView : WKWebView <WKNavigationDelegate, WKUIDelegate>
@property(nonatomic, strong) LuaReg *stateCallback;
@property(nonatomic) BOOL scrollDisabled;
@property(nonatomic) BOOL opensLinksExternally;
#if !TARGET_OS_IPHONE
@property(nonatomic) BOOL suspendsMediaWhenHidden;
@property(nonatomic) BOOL mediaSuspended;
@property(nonatomic, weak) NSWindowTabGroup *mediaTabGroup;
#endif
@end

/* Calls `reg` with the values `push` leaves on its stack. */
static void webview_call(LuaReg *reg, int count, const char *context, void (^push)(lua_State *L)) {
	if (!reg || !lua_reg_push(reg)) return;
	lua_State *L = reg.owner.L;
	push(L);
	if (lua_pcall(L, count, 0, 0) != LUA_OK) report_lua_error(L, context);
}

static BOOL webview_is_http_url(NSURL *url) {
	NSString *scheme = url.scheme.lowercaseString;
	return url.host.length > 0 && ([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]);
}

static void webview_open_external_url(NSURL *url) {
#if TARGET_OS_IPHONE
	[UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
#else
	[NSWorkspace.sharedWorkspace openURL:url];
#endif
}

@implementation LuaWebView
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
	self = [super initWithFrame:frame configuration:configuration];
	if (self) [self addObserver:self forKeyPath:@"estimatedProgress"
		options:NSKeyValueObservingOptionNew context:NULL];
	return self;
}
- (void)dealloc {
	[self removeObserver:self forKeyPath:@"estimatedProgress"];
#if !TARGET_OS_IPHONE
	if (_mediaTabGroup) [_mediaTabGroup removeObserver:self forKeyPath:@"selectedWindow"];
	[NSNotificationCenter.defaultCenter removeObserver:self];
#endif
}
#if !TARGET_OS_IPHONE
// WebKit lays a page out in whole points and leaves the rest of a fractional
// view blank: a white pixel beside a full-bleed video. Cover the fraction.
- (void)setFrameSize:(NSSize)size {
	[super setFrameSize:NSMakeSize(ceil(size.width), ceil(size.height))];
}
// WebKit hit-tests its own descendants. A fixed embed gives the wheel to its
// page while every other event continues through the normal WebKit hit test.
- (NSView *)hitTest:(NSPoint)point {
	NSView *hit = [super hitTest:point];
	if (hit && self.scrollDisabled && NSApp.currentEvent.type == NSEventTypeScrollWheel
		&& self.enclosingScrollView) return self;
	return hit;
}
/* Whether `event` is in the strip of a full-size-content window that belongs
 * to its title bar and toolbar. */
- (BOOL)isInTitlebar:(NSEvent *)event {
	NSWindow *window = self.window;
	return window.movable && (window.styleMask & NSWindowStyleMaskFullSizeContentView)
		&& !(window.styleMask & NSWindowStyleMaskFullScreen)
		&& event.locationInWindow.y >= NSMaxY(window.contentLayoutRect);
}
/* A page takes every press, so a window could not be moved by a title bar with
 * a web view under it. There a drag moves the window and a click is the page's:
 * which one it is shows when the mouse moves or comes up. */
- (void)mouseDown:(NSEvent *)event {
	if (![self isInTitlebar:event]) { [super mouseDown:event]; return; }
	const CGFloat slop = 3;
	NSPoint start = event.locationInWindow;
	for (;;) {
		NSEvent *next = [self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
			untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
		if (!next) return;
		if (next.type == NSEventTypeLeftMouseUp) {
			[super mouseDown:event];
			[NSApp postEvent:next atStart:YES];
			return;
		}
		NSPoint point = next.locationInWindow;
		if (hypot(point.x - start.x, point.y - start.y) >= slop) {
			[self.window performWindowDragWithEvent:event];
			return;
		}
	}
}
- (void)scrollWheel:(NSEvent *)event {
	NSScrollView *parent = self.enclosingScrollView;
	if (self.scrollDisabled && parent) [parent scrollWheel:event];
	else [super scrollWheel:event];
}
- (void)updateMediaVisibility {
	NSWindow *window = self.window;
	NSWindowTabGroup *group = window.tabGroup;
	if (group != self.mediaTabGroup) {
		if (self.mediaTabGroup) [self.mediaTabGroup removeObserver:self forKeyPath:@"selectedWindow"];
		self.mediaTabGroup = group;
		if (group) [group addObserver:self forKeyPath:@"selectedWindow"
			options:NSKeyValueObservingOptionNew context:NULL];
	}
	NSWindow *selected = group.selectedWindow;
	BOOL suspended = !window || !window.visible || window.miniaturized || NSApp.hidden
		|| self.isHiddenOrHasHiddenAncestor || (selected && selected != window);
	if (suspended == self.mediaSuspended) return;
	self.mediaSuspended = suspended;
	[self setAllMediaPlaybackSuspended:suspended completionHandler:nil];
}
- (void)windowVisibilityChanged:(__unused NSNotification *)notification {
	[self updateMediaVisibility];
	// AppKit finishes changing document-tab membership after posting window events.
	__weak LuaWebView *view = self;
	dispatch_async(dispatch_get_main_queue(), ^{ [view updateMediaVisibility]; });
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if (!self.suspendsMediaWhenHidden) return;
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	[center removeObserver:self];
	if (self.window) {
		for (NSNotificationName name in @[NSWindowDidChangeOcclusionStateNotification,
			NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
			NSWindowWillCloseNotification,
			NSWindowDidMiniaturizeNotification, NSWindowDidDeminiaturizeNotification,
			NSApplicationDidHideNotification, NSApplicationDidUnhideNotification]) {
			[center addObserver:self selector:@selector(windowVisibilityChanged:) name:name object:nil];
		}
	}
	[self updateMediaVisibility];
}
- (void)viewDidHide {
	[super viewDidHide];
	if (self.suspendsMediaWhenHidden) [self updateMediaVisibility];
}
- (void)viewDidUnhide {
	[super viewDidUnhide];
	if (self.suspendsMediaWhenHidden) [self updateMediaVisibility];
}
#else
- (void)setScrollDisabled:(BOOL)disabled {
	_scrollDisabled = disabled;
	self.scrollView.scrollEnabled = !disabled;
}
#endif
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
	change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
#if !TARGET_OS_IPHONE
	if ([keyPath isEqualToString:@"selectedWindow"]) { [self windowVisibilityChanged:nil]; return; }
#endif
	if ([keyPath isEqualToString:@"estimatedProgress"]) { [self publishState]; return; }
	[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (void)publishState {
	webview_call(self.stateCallback, 2, "WebView state callback", ^(lua_State *L) {
		lua_pushliteral(L, "state");
		lua_newtable(L);
		lua_pushstring(L, self.URL.absoluteString.UTF8String ?: ""); lua_setfield(L, -2, "url");
		lua_pushstring(L, self.title.UTF8String ?: ""); lua_setfield(L, -2, "title");
		lua_pushnumber(L, self.estimatedProgress); lua_setfield(L, -2, "progress");
		lua_pushboolean(L, self.canGoBack); lua_setfield(L, -2, "canGoBack");
		lua_pushboolean(L, self.canGoForward); lua_setfield(L, -2, "canGoForward");
	});
}
- (void)publishLoading:(BOOL)loading {
	webview_call(self.stateCallback, 2, "WebView state callback", ^(lua_State *L) {
		lua_pushliteral(L, "loading");
		lua_pushboolean(L, loading);
	});
}
- (void)webView:(__unused WKWebView *)webView
	decidePolicyForNavigationAction:(WKNavigationAction *)action
	decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
	NSURL *url = action.request.URL;
	if (self.opensLinksExternally && action.targetFrame.mainFrame
		&& action.navigationType == WKNavigationTypeLinkActivated && webview_is_http_url(url)) {
		decisionHandler(WKNavigationActionPolicyCancel);
		webview_open_external_url(url);
		return;
	}
	decisionHandler(WKNavigationActionPolicyAllow);
}
- (WKWebView *)webView:(__unused WKWebView *)webView
	createWebViewWithConfiguration:(__unused WKWebViewConfiguration *)configuration
	forNavigationAction:(WKNavigationAction *)action windowFeatures:(__unused WKWindowFeatures *)features {
	// WebKit sends target="_blank" and user-initiated window.open here.
	NSURL *url = action.request.URL;
	if (self.opensLinksExternally && !action.targetFrame && webview_is_http_url(url)) {
		webview_open_external_url(url);
	}
	return nil;
}
- (void)webView:(__unused WKWebView *)webView didStartProvisionalNavigation:(__unused WKNavigation *)navigation {
	[self publishLoading:YES];
}
- (void)webView:(__unused WKWebView *)webView didCommitNavigation:(__unused WKNavigation *)navigation {
	[self publishState];
}
- (void)webView:(__unused WKWebView *)webView didFinishNavigation:(__unused WKNavigation *)navigation {
	[self publishState];
	[self publishLoading:NO];
}
- (void)webView:(__unused WKWebView *)webView didFailNavigation:(__unused WKNavigation *)navigation withError:(NSError *)error {
	[self publishState];
	webview_call(self.stateCallback, 2, "WebView state callback", ^(lua_State *L) {
		lua_pushliteral(L, "error");
		lua_pushstring(L, error.localizedDescription.UTF8String ?: "Web page failed");
	});
}
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
	[self webView:webView didFailNavigation:navigation withError:error];
}
@end

// _webView(url, onState, allowsMediaAutoplay, allowsElementFullscreen, opensLinksExternally) -> view
static int bridge_webview(lua_State *L) {
	const char *url = luaL_checkstring(L, 1);
	luaL_checktype(L, 2, LUA_TFUNCTION);
	WKWebViewConfiguration *config = [WKWebViewConfiguration new];
	if (lua_toboolean(L, 3)) config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
	config.preferences.elementFullscreenEnabled = lua_toboolean(L, 4);
	BOOL opensLinksExternally = lua_toboolean(L, 5);
	if (opensLinksExternally) config.preferences.javaScriptCanOpenWindowsAutomatically = NO;
	LuaWebView *view = [[LuaWebView alloc] initWithFrame:CGRectZero configuration:config];
	view.stateCallback = lua_reg_create(L, 2, YES);
	view.navigationDelegate = view;
	view.opensLinksExternally = opensLinksExternally;
	if (opensLinksExternally) view.UIDelegate = view;
	NSURL *URL = *url ? [NSURL URLWithString:@(url)] : nil;
	if (URL) [view loadRequest:[NSURLRequest requestWithURL:URL]];
#if TARGET_OS_IPHONE
	push_objc(L, view, "uiview");
#else
	push_objc(L, view, "nsview");
#endif
	return 1;
}

// _webViewAction(view, action, ...): back, forward, reload, stop, load(url, headers),
// evaluateJavaScript(script, callback), find(query, backwards, caseSensitive,
// wraps, callback), setPageZoom(zoom), hideBackground and, on the Mac,
// setMagnification(scale) and allowsMagnification(enabled). iOS has no
// magnification control, so the latter is ignored there.
static int bridge_webview_action(lua_State *L) {
	LuaWebView *view = lua_objc_check_object(L, 1, [LuaWebView class], "WebView");
	const char *action = luaL_checkstring(L, 2);
	if (strcmp(action, "back") == 0) [view goBack];
	else if (strcmp(action, "forward") == 0) [view goForward];
	else if (strcmp(action, "reload") == 0) [view reload];
	else if (strcmp(action, "stop") == 0) [view stopLoading];
	else if (strcmp(action, "load") == 0) {
		NSURL *url = [NSURL URLWithString:@(luaL_checkstring(L, 3))];
		if (!url) return 0;
		NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
		if (!lua_isnoneornil(L, 4)) {
			luaL_checktype(L, 4, LUA_TTABLE);
			lua_pushnil(L);
			while (lua_next(L, 4)) {
				luaL_checktype(L, -2, LUA_TSTRING);
				luaL_checktype(L, -1, LUA_TSTRING);
				[request setValue:@(lua_tostring(L, -1)) forHTTPHeaderField:@(lua_tostring(L, -2))];
				lua_pop(L, 1);
			}
		}
		[view loadRequest:request];
	} else if (strcmp(action, "evaluateJavaScript") == 0) {
		NSString *script = @(luaL_checkstring(L, 3));
		LuaReg *callback = lua_isfunction(L, 4) ? lua_reg_create(L, 4, YES) : nil;
		[view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
			webview_call(callback, 2, "WebView JavaScript callback", ^(lua_State *state) {
				if (error) { lua_pushnil(state); lua_pushstring(state, error.localizedDescription.UTF8String ?: "JavaScript failed"); }
				else if ([result isKindOfClass:[NSString class]]) { lua_pushstring(state, [result UTF8String]); lua_pushnil(state); }
				else if ([result isKindOfClass:[NSNumber class]]) { lua_pushnumber(state, [result doubleValue]); lua_pushnil(state); }
				else { lua_pushnil(state); lua_pushnil(state); }
			});
		}];
	} else if (strcmp(action, "find") == 0) {
		NSString *query = @(luaL_checkstring(L, 3));
		WKFindConfiguration *config = [[WKFindConfiguration alloc] init];
		config.backwards = lua_toboolean(L, 4);
		config.caseSensitive = lua_toboolean(L, 5);
		config.wraps = lua_toboolean(L, 6);
		LuaReg *callback = lua_isfunction(L, 7) ? lua_reg_create(L, 7, YES) : nil;
		[view findString:query withConfiguration:config completionHandler:^(WKFindResult *result) {
			webview_call(callback, 1, "WebView find callback", ^(lua_State *state) {
				lua_pushboolean(state, result.matchFound);
			});
		}];
	} else if (strcmp(action, "setPageZoom") == 0) {
		CGFloat zoom = (CGFloat)luaL_checknumber(L, 3);
		if (zoom <= 0) return luaL_error(L, "page zoom must be positive");
		view.pageZoom = zoom;
	} else if (strcmp(action, "hideBackground") == 0) {
		// The page's own background shows through to the window's.
#if TARGET_OS_IPHONE
		view.opaque = NO;
		view.backgroundColor = UIColor.clearColor;
		view.scrollView.backgroundColor = UIColor.clearColor;
#else
		view.underPageBackgroundColor = NSColor.clearColor;
#endif
	} else if (strcmp(action, "allowsMagnification") == 0) {
#if !TARGET_OS_IPHONE
		view.allowsMagnification = lua_toboolean(L, 3);
#endif
#if !TARGET_OS_IPHONE
	} else if (strcmp(action, "setMagnification") == 0) {
		CGFloat scale = (CGFloat)luaL_checknumber(L, 3);
		if (scale <= 0) return luaL_error(L, "magnification must be positive");
		view.allowsMagnification = YES;
		view.magnification = scale;
#endif
	} else return luaL_error(L, "unknown WebView action: %s", action);
	return 0;
}

#define LUA_OBJC_WEBVIEW_FUNCTIONS \
	{"_webView", bridge_webview}, \
	{"_webViewAction", bridge_webview_action},

#if !TARGET_OS_IPHONE
/* _testWebViewPress(view, x, y, dx): presses at a window point, moves by `dx`
 * and releases. Returns who had it: "page", "window" or "none". Only the real
 * mouse can move a window, so both ends are recorded and not performed. */
static int bridge_test_webview_press(lua_State *L) {
	NSView *view = check_view(L, 1);
	NSPoint point = NSMakePoint(luaL_checknumber(L, 2), luaL_checknumber(L, 3));
	CGFloat dx = luaL_checknumber(L, 4);
	NSEvent *(^mouse)(NSEventType, CGFloat) = ^(NSEventType type, CGFloat offset) {
		return [NSEvent mouseEventWithType:type location:NSMakePoint(point.x + offset, point.y) modifierFlags:0
			timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:view.window.windowNumber context:nil
			eventNumber:0 clickCount:1 pressure:1];
	};
	__block const char *receiver = "none";
	Method page = class_getInstanceMethod(WKWebView.class, @selector(mouseDown:));
	Method window = class_getInstanceMethod(NSWindow.class, @selector(performWindowDragWithEvent:));
	IMP pageRecorder = imp_implementationWithBlock(^(id object, NSEvent *event) { receiver = "page"; });
	IMP windowRecorder = imp_implementationWithBlock(^(id object, NSEvent *event) { receiver = "window"; });
	IMP pageOriginal = method_setImplementation(page, pageRecorder);
	IMP windowOriginal = method_setImplementation(window, windowRecorder);
	@try {
		if (dx != 0) [NSApp postEvent:mouse(NSEventTypeLeftMouseDragged, dx) atStart:NO];
		[NSApp postEvent:mouse(NSEventTypeLeftMouseUp, dx) atStart:NO];
		[view mouseDown:mouse(NSEventTypeLeftMouseDown, 0)];
	} @finally {
		method_setImplementation(page, pageOriginal);
		method_setImplementation(window, windowOriginal);
		imp_removeBlock(pageRecorder);
		imp_removeBlock(windowRecorder);
		[NSApp discardEventsMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp beforeEvent:nil];
	}
	lua_pushstring(L, receiver);
	return 1;
}
#endif
