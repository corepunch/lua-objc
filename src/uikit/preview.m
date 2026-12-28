#pragma mark - Embedded controller viewport

/* SwiftUI `tabViewBottomAccessory`: iOS 26 floats the accessory in its own
 * Liquid Glass capsule above the tab bar, and moves it inline beside the
 * minimized bar while content scrolls. UIKit sizes the capsule, so the host
 * lays out the Lua content whenever the system changes that size. */
@interface LuaTabAccessoryHost : UIView
@property(nonatomic, strong) UIView *luaContent;
@end
@implementation LuaTabAccessoryHost
- (void)layoutSubviews {
	[super layoutSubviews];
	self.luaContent.frame = self.bounds;
	layout_recursive(self.luaContent, self.bounds.size.width);
}
@end

// A controller boundary keeps navigation and compact traits scoped to the preview.
// On the iPad the preview is a scaled phone with a bezel and phone traits; on a
// phone (`fullScreen`) the content fills the view and the device supplies the
// traits, so the app runs as it will ship.
@interface LuaPreviewView : UIView
@property(nonatomic, strong) UIViewController *content;
@property(nonatomic) BOOL landscape;
@property(nonatomic) CGFloat zoom;
@property(nonatomic) BOOL fullScreen;
@property(nonatomic) CGFloat landscapeAccessoryWidthFraction;
@property(nonatomic, copy) NSString *appearance;
@property(nonatomic, strong) UIView *deviceBody;
@property(nonatomic, strong) UIView *screen;
@property(nonatomic, strong) NSArray<UIView *> *sideButtons;
/* The host's bottom accessory (Lua content). It joins the content's own tab
 * bar as a UITabAccessory when the content is a tab bar controller, and
 * floats on glass above the content otherwise, the way Music keeps its
 * player over any screen. */
@property(nonatomic, strong) UIView *accessory;
@property(nonatomic, strong) LuaTabAccessoryHost *accessoryHost;
@property(nonatomic, strong) UITabAccessory *tabAccessory API_AVAILABLE(ios(26.0));
@property(nonatomic, strong) UIVisualEffectView *floatingAccessory;
- (void)updateTrim;
@end
@implementation LuaPreviewView
- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		_zoom = 1;
		// This is device artwork requested for the preview, not a replacement
		// for a UIKit control. The embedded controller remains fully interactive.
		_deviceBody = [UIView new];
		_deviceBody.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
			return traits.userInterfaceStyle == UIUserInterfaceStyleDark
				? [UIColor colorWithWhite:kPreviewDarkBodyWhite alpha:1] : UIColor.blackColor;
		}];
		_deviceBody.layer.cornerRadius = kPreviewScreenRadius + kPreviewBezel;
		_deviceBody.layer.cornerCurve = kCACornerCurveContinuous;
		_deviceBody.layer.borderWidth = kPreviewTrimWidth;
		[self addSubview:_deviceBody];
		// The side buttons stand off the body's edges, so they are its
		// subviews outside its bounds, drawn in the body's own colour.
		NSMutableArray<UIView *> *buttons = [NSMutableArray array];
		for (size_t i = 0; i < sizeof(kPreviewButtons) / sizeof(kPreviewButtons[0]); i++) {
			UIView *button = [UIView new];
			button.backgroundColor = _deviceBody.backgroundColor;
			button.layer.cornerRadius = kPreviewButtonRadius;
			button.layer.maskedCorners = kPreviewButtons[i].trailing
				? kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner
				: kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
			[_deviceBody addSubview:button];
			[buttons addObject:button];
		}
		_sideButtons = buttons;
		[self updateTrim];
		// A layer colour does not follow the appearance on its own.
		[self registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
			withHandler:^(LuaPreviewView *view, __unused UITraitCollection *previous) { [view updateTrim]; }];
		_screen = [UIView new];
		_screen.clipsToBounds = YES;
		_screen.layer.cornerRadius = kPreviewScreenRadius;
		_screen.layer.cornerCurve = kCACornerCurveContinuous;
		[_deviceBody addSubview:_screen];
	}
	return self;
}
- (void)updateTrim {
	_deviceBody.layer.borderColor = [UIColor.systemGrayColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
- (UIViewController *)parentController {
	UIResponder *responder = self.nextResponder;
	while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
	return (UIViewController *)responder;
}
- (void)setLandscape:(BOOL)landscape {
	_landscape = landscape;
	if (!_fullScreen) _content.traitOverrides.verticalSizeClass = landscape ? UIUserInterfaceSizeClassCompact : UIUserInterfaceSizeClassRegular;
	[self setNeedsLayout];
}
- (void)setZoom:(CGFloat)zoom { _zoom = MAX(0, MIN(1, zoom)); [self setNeedsLayout]; }
- (void)setAppearance:(NSString *)appearance {
	_appearance = [appearance copy];
	self.screen.overrideUserInterfaceStyle = [appearance isEqualToString:@"dark"] ? UIUserInterfaceStyleDark
		: [appearance isEqualToString:@"light"] ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;
}
- (UIView *)contentHost { return _fullScreen ? self : _screen; }
- (void)setLandscapeAccessoryWidthFraction:(CGFloat)value {
	_landscapeAccessoryWidthFraction = MIN(1, MAX(0, value));
	[self setNeedsLayout];
}
- (void)setFullScreen:(BOOL)fullScreen {
	_fullScreen = fullScreen;
	_deviceBody.hidden = fullScreen;
	self.backgroundColor = fullScreen ? UIColor.clearColor : UIColor.secondarySystemBackgroundColor;
	if (_content.view.superview) {
		[_content.view removeFromSuperview];
		[self.contentHost addSubview:_content.view];
	}
	[self setNeedsLayout];
}
- (void)setContent:(UIViewController *)content {
	[self uninstallAccessory];
	[_content willMoveToParentViewController:nil];
	[_content.view removeFromSuperview];
	[_content removeFromParentViewController];
	_content = content;
	if (!_fullScreen) {
		_content.traitOverrides.verticalSizeClass = _landscape ? UIUserInterfaceSizeClassCompact : UIUserInterfaceSizeClassRegular;
		_content.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassCompact;
		_content.traitOverrides.userInterfaceIdiom = UIUserInterfaceIdiomPhone;
	}
	[self attachContent];
	[self installAccessory];
}
- (void)attachContent {
	UIViewController *parent = [self parentController];
	if (!_content || !parent || _content.parentViewController) return;
	[parent addChildViewController:_content];
	[self.contentHost addSubview:_content.view];
	[_content didMoveToParentViewController:parent];
	[self setNeedsLayout];
}
- (void)setAccessory:(UIView *)accessory {
	[self uninstallAccessory];
	_accessory = accessory;
	_accessoryHost = nil;
	if (accessory) {
		_accessoryHost = [[LuaTabAccessoryHost alloc] initWithFrame:CGRectZero];
		_accessoryHost.luaContent = accessory;
		[_accessoryHost addSubview:accessory];
	}
	[self installAccessory];
}
- (void)uninstallAccessory {
	if (@available(iOS 26.0, *)) {
		if ([_content isKindOfClass:UITabBarController.class] && _tabAccessory
				&& ((UITabBarController *)_content).bottomAccessory == _tabAccessory)
			((UITabBarController *)_content).bottomAccessory = nil;
		_tabAccessory = nil;
	}
	if (_floatingAccessory) {
		_content.additionalSafeAreaInsets = UIEdgeInsetsZero;
		[_floatingAccessory removeFromSuperview];
		_floatingAccessory = nil;
	}
	[_accessoryHost removeFromSuperview];
}
- (void)installAccessory {
	if (!_accessoryHost || !_content) return;
	UIVisualEffectView *glass;
	if (@available(iOS 26.0, *)) {
		if ([_content isKindOfClass:UITabBarController.class]) {
			_tabAccessory = [[UITabAccessory alloc] initWithContentView:_accessoryHost];
			((UITabBarController *)_content).bottomAccessory = _tabAccessory;
			return;
		}
		UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
		effect.interactive = YES;
		glass = [[UIVisualEffectView alloc] initWithEffect:effect];
		glass.cornerConfiguration = UICornerConfiguration.capsuleConfiguration;
	} else {
		glass = [[UIVisualEffectView alloc] initWithEffect:
			[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
		glass.clipsToBounds = YES;
		glass.layer.cornerCurve = kCACornerCurveContinuous;
	}
	_accessoryHost.frame = glass.contentView.bounds;
	_accessoryHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[glass.contentView addSubview:_accessoryHost];
	_floatingAccessory = glass;
	[self addSubview:glass];
	[self setNeedsLayout];
}
/* The hosted controller lives as long as Lua holds it, not as long as this
 * view: when the workspace drops the preview (the rail shows another view)
 * the controller leaves with it, so a later preview can host it again and an
 * off-screen app stops drawing. */
- (void)detachContent {
	if (!_content.parentViewController) return;
	[_content willMoveToParentViewController:nil];
	[_content.view removeFromSuperview];
	[_content removeFromParentViewController];
}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	if (self.window) [self attachContent];
	else [self detachContent];
}
- (void)layoutSubviews {
	[super layoutSubviews];
	[self attachContent];
	if (_fullScreen) {
		_content.view.frame = self.bounds;
		if (_floatingAccessory) {
			CGFloat margin = kPreviewAccessoryMargin;
			CGFloat bottom = self.bounds.size.height - MAX(self.safeAreaInsets.bottom, margin);
			CGFloat width = MAX(0, CGRectGetWidth(self.bounds) - 2 * margin);
			if (_landscapeAccessoryWidthFraction > 0 && CGRectGetWidth(self.bounds) > CGRectGetHeight(self.bounds))
				width = MIN(width, CGRectGetWidth(self.bounds) * _landscapeAccessoryWidthFraction);
			_floatingAccessory.frame = CGRectMake(CGRectGetMidX(self.bounds) - width / 2,
				bottom - kPreviewAccessoryHeight, width, kPreviewAccessoryHeight);
			if (_floatingAccessory.clipsToBounds)
				_floatingAccessory.layer.cornerRadius = CGRectGetHeight(_floatingAccessory.bounds) / 2;
			[self bringSubviewToFront:_floatingAccessory];
			/* The content keeps clear of the capsule, as it keeps clear of a tab bar. */
			_content.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, kPreviewAccessoryHeight + margin, 0);
		}
		[_content.view setNeedsLayout];
		[_content.view layoutIfNeeded];
		return;
	}
	CGSize bodySize = CGSizeMake(kPreviewWidth + 2 * kPreviewBezel, kPreviewHeight + 2 * kPreviewBezel);
	/* The buttons widen the artwork, so the fit leaves room for them. */
	CGFloat artWidth = bodySize.width + 2 * kPreviewButtonDepth;
	CGFloat scale = MAX(0, MIN((self.bounds.size.width - 2 * kPreviewMargin) / (_landscape ? bodySize.height : artWidth),
		(self.bounds.size.height - 2 * kPreviewMargin) / (_landscape ? artWidth : bodySize.height)));
	scale *= self.zoom;
	self.deviceBody.bounds = (CGRect){CGPointZero, bodySize};
	CGFloat angle = _landscape ? M_PI_2 : 0;
	self.deviceBody.transform = CGAffineTransformRotate(CGAffineTransformMakeScale(scale, scale), angle);
	self.deviceBody.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	// Turn the hardware, keeping the live controller upright at its new logical size.
	self.screen.transform = CGAffineTransformMakeRotation(-angle);
	self.screen.bounds = CGRectMake(0, 0, _landscape ? kPreviewHeight : kPreviewWidth, _landscape ? kPreviewWidth : kPreviewHeight);
	self.screen.center = CGPointMake(bodySize.width / 2, bodySize.height / 2);
	[self.sideButtons enumerateObjectsUsingBlock:^(UIView *button, NSUInteger i, __unused BOOL *stop) {
		LuaPreviewButton spec = kPreviewButtons[i];
		button.frame = CGRectMake(spec.trailing ? bodySize.width : -kPreviewButtonDepth, spec.top,
			kPreviewButtonDepth, spec.length);
	}];
	_content.view.frame = self.screen.bounds;
	[_content.view setNeedsLayout];
	[_content.view layoutIfNeeded];
}
@end
static int bridge_preview(lua_State *L) {
	LuaPreviewView *view = [LuaPreviewView new];
	view.clipsToBounds = YES;
	view.backgroundColor = UIColor.secondarySystemBackgroundColor;
	push_objc(L, view, "uiview");
	return 1;
}
