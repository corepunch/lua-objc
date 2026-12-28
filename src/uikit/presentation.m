#pragma mark - UIKit presentation bridge

static UIViewController *lua_uikit_presenter(void) {
	UIWindow *window = LRTApplicationWindow();
	UIViewController *presenter = window.rootViewController;
	while (presenter.presentedViewController)
		presenter = presenter.presentedViewController;
	return presenter;
}

/* A sheet the user drags away (or the system dismisses) ends without a Lua
 * call; the delegate reports it so the sheet's scope can close as it does
 * after `dismiss`. A programmatic dismissal does not reach this delegate. */
@interface LuaSheetDismissDelegate : NSObject <UIAdaptivePresentationControllerDelegate>
@property(nonatomic, strong) LuaReg *callback;
@end
@implementation LuaSheetDismissDelegate
- (void)presentationControllerDidDismiss:(__unused UIPresentationController *)presentationController {
	LuaReg *callback = self.callback;
	self.callback = nil;
	if (!callback) return;
	lua_State *L = lua_reg_live_state(callback);
	if (L && lua_reg_push(callback)) lua_objc_pcall(L, 0, 0, "sheet dismissed");
	[callback dispose];
}
- (void)dealloc { [_callback dispose]; }
@end
static char kSheetDismissDelegateKey;

static int bridge_UIKitPresentation_presentSheet(lua_State *L) {
	UIViewController *sheet = check_view_controller(L, 1);
	UIViewController *presenter = lua_uikit_presenter();
	if (!presenter) return luaL_error(L, "no UIKit presenter is installed");
	LuaReg *dismissed = lua_reg_opt(L, 3);
	if (dismissed) {
		LuaSheetDismissDelegate *delegate = [LuaSheetDismissDelegate new];
		delegate.callback = dismissed;
		objc_setAssociatedObject(sheet, &kSheetDismissDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN);
	}

	static const char *styles[] = { "pageSheet", "formSheet", NULL };
	int style = 0;
	if (lua_istable(L, 2)) {
		lua_getfield(L, 2, "presentationStyle");
		style = luaL_checkoption(L, -1, "pageSheet", styles);
		lua_pop(L, 1);
	}
	sheet.modalPresentationStyle = style == 1 ? UIModalPresentationFormSheet : UIModalPresentationPageSheet;
	if (lua_istable(L, 2)) {
		lua_getfield(L, 2, "title");
		if (!lua_isnoneornil(L, -1))
			sheet.title = [NSString stringWithUTF8String:luaL_checkstring(L, -1)];
		lua_pop(L, 1);
	}
	[presenter presentViewController:sheet animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
	sheet.presentationController.delegate = objc_getAssociatedObject(sheet, &kSheetDismissDelegateKey);
	UISheetPresentationController *presentation = sheet.sheetPresentationController;
	if (presentation && lua_istable(L, 2)) {
		lua_getfield(L, 2, "detents");
		if (lua_istable(L, -1)) {
			NSMutableArray<UISheetPresentationControllerDetent *> *detents =
				[NSMutableArray array];
			for (lua_Integer i = 1; i <= luaL_len(L, -1); i++) {
				lua_rawgeti(L, -1, i);
				const char *name = luaL_checkstring(L, -1);
				if (strcmp(name, "medium") == 0)
					[detents addObject:UISheetPresentationControllerDetent.mediumDetent];
				else if (strcmp(name, "large") == 0)
					[detents addObject:UISheetPresentationControllerDetent.largeDetent];
				lua_pop(L, 1);
			}
			if (detents.count > 0) presentation.detents = detents;
		}
		lua_pop(L, 1);
		/* Apple Maps' sheet: content stays interactive beneath the sheet
		 * up to this detent, and UIKit dims it only above. */
		lua_getfield(L, 2, "largestUndimmedDetent");
		if (lua_isstring(L, -1)) {
			const char *name = lua_tostring(L, -1);
			if (strcmp(name, "medium") == 0)
				presentation.largestUndimmedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium;
			else if (strcmp(name, "large") == 0)
				presentation.largestUndimmedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;
		}
		lua_pop(L, 1);
		lua_getfield(L, 2, "dragIndicator");
		if (lua_isboolean(L, -1))
			presentation.prefersGrabberVisible = lua_toboolean(L, -1);
		else if (lua_isstring(L, -1))
			presentation.prefersGrabberVisible = strcmp(lua_tostring(L, -1), "hidden") != 0;
		else
			presentation.prefersGrabberVisible = YES;
		lua_pop(L, 1);
	}
	push_objc(L, sheet, "uiviewcontroller");
	return 1;
}

static int bridge_UIKitPresentation_dismiss(lua_State *L) {
	UIViewController *presenter = lua_uikit_presenter();
	if (presenter.presentingViewController)
		[presenter dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
	return 0;
}

static int bridge_UIKitPresentation_confirm(lua_State *L) {
	const char *title = luaL_optstring(L, 1, "Confirm");
	const char *message = luaL_optstring(L, 2, "");
	const char *primary = luaL_optstring(L, 3, "OK");
	const char *cancel = luaL_optstring(L, 4, "Cancel");
	LuaReg *callback = lua_reg_opt(L, 5);

	UIViewController *presenter = lua_uikit_presenter();
	if (!presenter) return luaL_error(L, "no UIKit presenter is installed");
	UIAlertController *alert = [UIAlertController
		alertControllerWithTitle:[NSString stringWithUTF8String:title]
		message:[NSString stringWithUTF8String:message]
		preferredStyle:UIAlertControllerStyleAlert];
	UIAlertAction *primaryAction = [UIAlertAction
		actionWithTitle:[NSString stringWithUTF8String:primary]
		style:cancel && cancel[0] ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
		handler:^(__unused UIAlertAction *action) {
			lua_State *callL = lua_reg_live_state(callback);
			if (callL && lua_reg_push(callback))
				lua_objc_pcall(callL, 0, 0, "confirm");
			[callback dispose];
		}];
	[alert addAction:primaryAction];
	if (cancel && cancel[0]) {
		[alert addAction:[UIAlertAction
			actionWithTitle:[NSString stringWithUTF8String:cancel]
			style:UIAlertActionStyleCancel handler:nil]];
	}
	[presenter presentViewController:alert animated:NO completion:nil];
	return 0;
}

/* Present the real system print panel, not a share sheet. Keep the shared
 * controller reserved until cancellation or print completion. */
static BOOL lua_uikit_printing;
static int bridge_UIKitPresentation_printHTML(lua_State *L) {
	size_t length = 0;
	const char *bytes = luaL_checklstring(L, 1, &length);
	const char *title = luaL_optstring(L, 2, "Document");
	if (!NSThread.isMainThread || !length || length > 4 * 1024 * 1024 ||
		lua_uikit_printing || !UIPrintInteractionController.isPrintingAvailable) {
		lua_pushboolean(L, NO);
		return 1;
	}
	UIView *host = lua_uikit_presenter().viewIfLoaded;
	NSString *html = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
	UIPrintInteractionController *controller = UIPrintInteractionController.sharedPrintController;
	if (!host.window || !html || !controller) {
		lua_pushboolean(L, NO);
		return 1;
	}

	UIPrintInfo *info = UIPrintInfo.printInfo;
	info.jobName = [NSString stringWithUTF8String:title] ?: @"Document";
	info.outputType = UIPrintInfoOutputGrayscale;
	controller.printInfo = info;
	controller.printFormatter = [[UIMarkupTextPrintFormatter alloc] initWithMarkupText:html];
	BOOL animated = !UIAccessibilityIsReduceMotionEnabled();
	UIPrintInteractionCompletionHandler completion = ^(UIPrintInteractionController *sender, __unused BOOL completed, NSError *error) {
		if (error) NSLog(@"Printing failed: %@", error.localizedDescription);
		sender.printFormatter = nil;
		lua_uikit_printing = NO;
	};
	lua_uikit_printing = YES;
	BOOL shown;
	if (host.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
		CGRect anchor = CGRectMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds), 1, 1);
		shown = [controller presentFromRect:anchor inView:host animated:animated completionHandler:completion];
	} else {
		shown = [controller presentAnimated:animated completionHandler:completion];
	}
	if (!shown) {
		controller.printFormatter = nil;
		lua_uikit_printing = NO;
	}
	lua_pushboolean(L, shown);
	return 1;
}

/* Foundation's coordinated uploading read makes the ZIP; the system activity
 * controller owns destinations, presentation, and completion. */
static int bridge_UIKitPresentation_shareFiles(lua_State *L) {
	NSArray *items = lua_to_objc_value(L, 1);
	NSString *name = @(luaL_optstring(L, 2, "Project"));
	if (![items isKindOfClass:NSArray.class] || !items.count)
		return luaL_error(L, "shareFiles requires a nonempty file list");
	if (!document_relative_name_valid(name) || name.pathComponents.count != 1)
		return luaL_error(L, "archive name must be a filename");
	UIViewController *presenter = lua_uikit_presenter();
	if (!presenter) return luaL_error(L, "no UIKit presenter is installed");
	for (NSDictionary *item in items) {
		if (![item isKindOfClass:NSDictionary.class] || (![item[@"text"] isKindOfClass:NSString.class] && !document_relative_name_valid(item[@"source"]))
			|| !document_relative_name_valid(item[@"name"]))
			return luaL_error(L, "shareFiles paths must be safe relative names");
	}
	NSFileManager *manager = NSFileManager.defaultManager;
	NSURL *temporary = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
	NSURL *folder = [temporary URLByAppendingPathComponent:name isDirectory:YES];
	NSError *error = nil;
	[manager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error];
	for (NSDictionary *item in items) {
		if (error) break;
		NSURL *source = item[@"source"] ? [NSURL fileURLWithPath:[LUA_OBJC_DOCUMENT_ROOT() stringByAppendingPathComponent:item[@"source"]]] : nil;
		NSURL *destination = [folder URLByAppendingPathComponent:item[@"name"]];
		[manager createDirectoryAtURL:destination.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error];
		if (!error) {
			if ([item[@"text"] isKindOfClass:NSString.class])
				[item[@"text"] writeToURL:destination atomically:YES encoding:NSUTF8StringEncoding error:&error];
			else [manager copyItemAtURL:source toURL:destination error:&error];
		}
	}
	NSURL *archive = [temporary URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
	if (!error) {
		NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] init];
		__block NSError *copyError = nil;
		[coordinator coordinateReadingItemAtURL:folder options:NSFileCoordinatorReadingForUploading error:&error
			byAccessor:^(NSURL *uploadURL) { [manager copyItemAtURL:uploadURL toURL:archive error:&copyError]; }];
		if (!error) error = copyError;
	}
	if (error) {
		[manager removeItemAtURL:temporary error:nil];
		lua_pushnil(L);
		lua_pushstring(L, error.localizedDescription.UTF8String);
		return 2;
	}
	UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[archive] applicationActivities:nil];
	activity.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed,
		__unused NSArray *returned, __unused NSError *activityError) {
		[manager removeItemAtURL:temporary error:nil];
	};
	UIPopoverPresentationController *popover = activity.popoverPresentationController;
	if (popover) {
		popover.sourceView = presenter.view;
		popover.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds),
			kActivityPopoverAnchorSide, kActivityPopoverAnchorSide);
		popover.permittedArrowDirections = 0;
	}
	[presenter presentViewController:activity animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
	lua_pushboolean(L, true);
	return 1;
}

// The native picker supplies temporary copies. Return only bounded UTF-8 text;
// projects never gain access to the host's filesystem or security-scoped URLs.
@interface LuaTextDocumentPickerDelegate : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, strong) LuaReg *callback;
@end
@implementation LuaTextDocumentPickerDelegate
- (void)complete:(NSArray *)files error:(NSString *)error {
	lua_State *L = lua_reg_live_state(self.callback);
	if (L && lua_reg_push(self.callback)) {
		if (files) push_objc_value(L, files); else lua_pushnil(L);
		if (error) lua_pushstring(L, error.UTF8String); else lua_pushnil(L);
		lua_objc_pcall(L, 2, 0, "import text files");
	}
	[self.callback dispose];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	if (urls.count > kTextImportMaxFiles) { [self complete:nil error:@"Attach up to four text files"]; return; }
	NSMutableArray *files = [NSMutableArray array];
	for (NSURL *url in urls) {
		NSNumber *size = nil;
		[url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
		if (!size || size.unsignedLongLongValue > kTextImportMaxBytes) {
			[self complete:nil error:@"Each attachment must be under 128 KB"]; return;
		}
		NSError *error = nil;
		NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
		if (!text) { [self complete:nil error:@"Choose UTF-8 text or source files"]; return; }
		[files addObject:@{@"name": url.lastPathComponent, @"text": text}];
	}
	[self complete:files error:nil];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self complete:nil error:nil]; }
- (void)dealloc { [_callback dispose]; }
@end
static int bridge_UIKitPresentation_importTextFiles(lua_State *L) {
	LuaTextDocumentPickerDelegate *delegate = [LuaTextDocumentPickerDelegate new];
	delegate.callback = lua_reg_opt(L, 1);
	UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
		initForOpeningContentTypes:@[UTTypeText, UTTypeSourceCode, UTTypeData] asCopy:YES];
	picker.allowsMultipleSelection = YES;
	picker.delegate = delegate;
	objc_setAssociatedObject(picker, &kDocumentPickerDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	UIViewController *presenter = lua_uikit_presenter();
	if (!presenter) return luaL_error(L, "no UIKit presenter is installed");
	[presenter presentViewController:picker animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
	return 0;
}

static int bridge_pull_to_refresh(lua_State *L) {
	UIScrollView *scroll = (UIScrollView *)check_view(L, 1);
	if (![scroll isKindOfClass:UIScrollView.class]) return luaL_error(L, "expected a scroll view");
	LuaReg *callback = lua_reg_opt(L, 2);
	if (!callback) { [scroll.refreshControl endRefreshing]; return 0; }
	UIRefreshControl *refresh = [UIRefreshControl new];
	[refresh addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
		lua_State *state = lua_reg_live_state(callback);
		if (state && lua_reg_push(callback)) lua_objc_pcall(state, 0, 0, "refresh");
	}] forControlEvents:UIControlEventValueChanged];
	scroll.alwaysBounceVertical = YES;
	scroll.refreshControl = refresh;
	return 0;
}

// Zoom the displayed UIImage. This retains edits and orientation without
// requesting a second copy of an iCloud asset.
@interface LuaImageViewer : UIViewController <UIScrollViewDelegate>
@property(nonatomic, strong) UIImageView *picture;
@property(nonatomic) CGFloat maximumZoomScale;
@end

@implementation LuaImageViewer
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;
	UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
	scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[self.view addSubview:scroll];
	self.picture.frame = scroll.bounds;
	self.picture.contentMode = UIViewContentModeScaleAspectFit;
	self.picture.autoresizingMask = scroll.autoresizingMask;
	[scroll addSubview:self.picture];
	scroll.maximumZoomScale = self.maximumZoomScale;
	scroll.delegate = self;

	UIButton *done = [UIButton buttonWithType:UIButtonTypeClose];
	[done addTarget:self action:@selector(close:) forControlEvents:UIControlEventTouchUpInside];
	done.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:done];
	[NSLayoutConstraint activateConstraints:@[
		[done.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:kImageViewerInset.top],
		[done.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-kImageViewerInset.right]
	]];
}
- (void)close:(UIButton *)sender { [self dismissViewControllerAnimated:YES completion:nil]; }
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return self.picture; }
@end

static int bridge_zoom_image(lua_State *L) {
	UIImageView *source = lua_objc_check_object(L, 1, UIImageView.class, "Image");
	CGFloat limit = luaL_checknumber(L, 2);
	luaL_argcheck(L, isfinite(limit) && limit >= 1, 2, "maximum zoom must be at least one");
	UIViewController *presenter = lua_uikit_presenter();
	if (!source.image || !source.window || ![source isDescendantOfView:presenter.view]) return 0;
	LuaImageViewer *viewer = [LuaImageViewer new];
	viewer.picture = [[UIImageView alloc] initWithImage:source.image];
	viewer.maximumZoomScale = limit;
	[presenter presentViewController:viewer animated:YES completion:nil];
	return 0;
}
