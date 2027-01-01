/* Native constructors exported by the UIKit module. */

static int bridge_UIKit_hapticsAvailable(lua_State *L) {
	lua_pushboolean(L, UIImpactFeedbackGenerator.class != nil);
	return 1;
}
static int bridge_UIKit_reduceMotionEnabled(lua_State *L) {
	lua_pushboolean(L, UIAccessibilityIsReduceMotionEnabled());
	return 1;
}
static void uikit_impact_feedback(UIImpactFeedbackStyle value, CGFloat intensity) {
	// Keep the same generator warm throughout a pulse train. Recreating it
	// for each impact discards preparation between closely spaced requests.
	static NSMutableDictionary<NSNumber *, UIImpactFeedbackGenerator *> *generators;
	if (!generators) generators = [NSMutableDictionary dictionary];
	UIImpactFeedbackGenerator *generator = generators[@(value)];
	if (!generator) {
		generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:value];
		generators[@(value)] = generator;
	}
	intensity = MIN(1.0, MAX(0.0, intensity));
	[generator impactOccurredWithIntensity:intensity];
	[generator prepare];
}

static int bridge_UIKit_hapticImpact(lua_State *L) {
	const char *style = luaL_optstring(L, 1, "medium");
	UIImpactFeedbackStyle value = UIImpactFeedbackStyleMedium;
	if (strcmp(style, "light") == 0) value = UIImpactFeedbackStyleLight;
	else if (strcmp(style, "soft") == 0) value = UIImpactFeedbackStyleSoft;
	else if (strcmp(style, "rigid") == 0) value = UIImpactFeedbackStyleRigid;
	else if (strcmp(style, "heavy") == 0) value = UIImpactFeedbackStyleHeavy;
	uikit_impact_feedback(value, luaL_optnumber(L, 2, 1.0));
	return 0;
}

static int bridge_UIKit_hapticSelection(lua_State *L) {
	UISelectionFeedbackGenerator *generator = [[UISelectionFeedbackGenerator alloc] init];
	[generator prepare]; [generator selectionChanged];
	return 0;
}
static int bridge_UIKit_hapticNotification(lua_State *L) {
	const char *kind = luaL_optstring(L, 1, "success");
	UINotificationFeedbackType value = UINotificationFeedbackTypeSuccess;
	if (strcmp(kind, "warning") == 0) value = UINotificationFeedbackTypeWarning;
	else if (strcmp(kind, "error") == 0) value = UINotificationFeedbackTypeError;
	UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
	[generator prepare]; [generator notificationOccurred:value];
	return 0;
}

@interface LuaMaterialView : UIVisualEffectView
@property (nonatomic, strong) UIView *luaContent;
@property (nonatomic) CGSize minimumContentSize;
@end

@implementation LuaMaterialView
- (void)layoutSubviews {
	[super layoutSubviews];
	self.luaContent.frame = self.contentView.bounds;
	layout_recursive(self.luaContent, self.contentView.bounds.size.width);
}
@end

static int bridge_UIKitControls_materialView(lua_State *L) {
	const char *material = luaL_optstring(L, 1, "regular");
	UIView *content = check_view(L, 2);
	UIBlurEffectStyle style = UIBlurEffectStyleSystemMaterial;
	if (strcmp(material, "thick") == 0)
		style = UIBlurEffectStyleSystemThickMaterial;
	else if (strcmp(material, "thin") == 0)
		style = UIBlurEffectStyleSystemThinMaterial;
	LuaMaterialView *view = [[LuaMaterialView alloc]
		initWithEffect:[UIBlurEffect effectWithStyle:style]];
	view.luaContent = content;
	[view.contentView addSubview:content];
	objc_setAssociatedObject(view, &kVisualEffectContentKey, content,
		OBJC_ASSOCIATION_RETAIN);
	push_objc(L, view, "uiview");
	return 1;
}

@interface LuaGlassEffectView : UIVisualEffectView
@end

@implementation LuaGlassEffectView
- (void)setCornerRadius:(CGFloat)value {
	CGFloat radius = MAX(0, value);
	objc_setAssociatedObject(self, &kCornerRadiusKey, @(radius), OBJC_ASSOCIATION_RETAIN);
	// Glass owns the material's shape. The ordinary UIView cornerRadius alias
	// also masks content, which is a different modifier from glassEffect.
	if (@available(iOS 26.0, *)) {
		self.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:
			[UICornerRadius fixedRadius:radius]];
	} else {
		self.layer.cornerRadius = radius;
		self.clipsToBounds = YES;
	}
}
@end

static int bridge_UIKitControls_glassEffect(lua_State *L) {
	UIView *content = check_view(L, 1);
	const char *styleName = luaL_optstring(L, 2, "regular");
	CGFloat cornerRadius = luaL_optnumber(L, 3, 0);
	BOOL interactive = lua_toboolean(L, 4);
	if (strcmp(styleName, "regular") != 0 && strcmp(styleName, "clear") != 0)
		return luaL_error(L, "glass style must be 'regular' or 'clear'");
	BOOL clear = strcmp(styleName, "clear") == 0;
	LuaGlassEffectView *view;
	if (@available(iOS 26.0, *)) {
		UIGlassEffect *effect = [UIGlassEffect effectWithStyle:clear
			? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
		effect.interactive = interactive;
		view = [[LuaGlassEffectView alloc] initWithEffect:effect];
		if (lua_isnoneornil(L, 3)) view.cornerConfiguration = UICornerConfiguration.capsuleConfiguration;
	} else {
		UIBlurEffect *effect = [UIBlurEffect effectWithStyle:clear
			? UIBlurEffectStyleSystemUltraThinMaterial : UIBlurEffectStyleSystemMaterial];
		view = [[LuaGlassEffectView alloc] initWithEffect:effect];
	}
	if (!lua_isnoneornil(L, 3)) view.cornerRadius = cornerRadius;
	content.frame = view.contentView.bounds;
	content.autoresizingMask = UIViewAutoresizingFlexibleWidth
		| UIViewAutoresizingFlexibleHeight;
	[view.contentView addSubview:content];
	objc_setAssociatedObject(view, &kVisualEffectContentKey, content,
		OBJC_ASSOCIATION_RETAIN);
	[view sizeToFit];
	push_objc(L, view, "uiview");
	return 1;
}

static int bridge_UIKitControls_glassEffectContainer(lua_State *L) {
	UIView *content = check_view(L, 1);
	CGFloat spacing = (CGFloat)luaL_optnumber(L, 2, 0);
	if (spacing < 0) return luaL_error(L, "glass container spacing must be nonnegative");
	UIVisualEffect *effect = nil;
	if (@available(iOS 26.0, *)) {
		UIGlassContainerEffect *container = [[UIGlassContainerEffect alloc] init];
		container.spacing = spacing;
		effect = container;
	}
	UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:effect];
	content.frame = view.contentView.bounds;
	content.autoresizingMask = UIViewAutoresizingFlexibleWidth
		| UIViewAutoresizingFlexibleHeight;
	[view.contentView addSubview:content];
	objc_setAssociatedObject(view, &kVisualEffectContentKey, content,
		OBJC_ASSOCIATION_RETAIN);
	[view sizeToFit];
	push_objc(L, view, "uiview");
	return 1;
}

static int bridge_UIKitControls_datePicker(lua_State *L) {
	UIDatePicker *picker = [[UIDatePicker alloc] initWithFrame:CGRectZero];
	picker.datePickerMode = UIDatePickerModeDate;
	picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
	if (!lua_isnoneornil(L, 1))
		picker.date = [NSDate dateWithTimeIntervalSince1970:luaL_checknumber(L, 1)];
	if (!lua_isnoneornil(L, 2)) {
		lua_reg_store(picker, &kCallbackKey, lua_reg_create(L, 2, YES));
		[picker addTarget:[LuaButtonTarget shared] action:@selector(onAction:)
			forControlEvents:UIControlEventValueChanged];
	}
	[picker sizeToFit];
	push_objc(L, picker, "uiview");
	return 1;
}

static int bridge_UIKitControls_colorPicker(lua_State *L) {
	UIColorWell *well = [[UIColorWell alloc] initWithFrame:CGRectZero];
	if (!lua_isnoneornil(L, 1))
		well.selectedColor = lua_objc_uikit_system_color(luaL_checkstring(L, 1));
	if (!lua_isnoneornil(L, 2)) {
		lua_reg_store(well, &kCallbackKey, lua_reg_create(L, 2, YES));
		[well addTarget:[LuaButtonTarget shared] action:@selector(onAction:)
			forControlEvents:UIControlEventValueChanged];
	}
	[well sizeToFit];
	push_objc(L, well, "uiview");
	return 1;
}

@interface LuaLinkTarget : NSObject
@property (nonatomic, strong) NSURL *url;
@end

@implementation LuaLinkTarget
- (void)onAction:(id)sender {
	if (self.url) [[UIApplication sharedApplication] openURL:self.url
		options:@{} completionHandler:nil];
}
@end

@interface LuaPickerDataSource : NSObject <UIPickerViewDataSource, UIPickerViewDelegate>
@property (nonatomic, copy) NSArray<NSString *> *options;
@end

@implementation LuaPickerDataSource
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 1; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component {
	return self.options.count;
}
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row
	forComponent:(NSInteger)component {
	return self.options[(NSUInteger)row];
}
- (void)pickerView:(UIPickerView *)pickerView didSelectRow:(NSInteger)row
	inComponent:(NSInteger)component {
	LuaReg *reg = objc_getAssociatedObject(pickerView, &kCallbackKey);
	lua_State *L = lua_reg_live_state(reg);
	if (!L || !lua_reg_push(reg)) return;
	lua_pushinteger(L, row);
	lua_objc_pcall(L, 1, 0, "picker");
}
@end

@interface LuaLayoutView : UIView
@end

@implementation LuaLayoutView
// SwiftUI's stack content shape is the union of its children: visible content
// such as Text or Image claims the touch even without its own interaction,
// while a nested stack contributes only its content, never its padding.
static BOOL layout_content_contains(UIView *view, CGPoint point) {
	for (UIView *child in view.subviews.reverseObjectEnumerator) {
		if (child.hidden || child.alpha < 0.01 || objc_getAssociatedObject(child, &kHitTestingDisabledKey)) continue;
		CGPoint local = [child convertPoint:point fromView:view];
		if (![child pointInside:local withEvent:nil]) continue;
		if (![child isKindOfClass:LuaLayoutView.class] || layout_content_contains(child, local)) return YES;
	}
	return NO;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
	UIView *target = [super hitTest:point withEvent:event];
	// A stack has no surface of its own. Empty padding in an overlay must
	// let touches reach siblings behind it, while explicit gestures, a
	// background fill, and the stack's content still claim the touch.
	if (target != self || self.gestureRecognizers.count) return target;
	if (CGColorGetAlpha(self.backgroundColor.CGColor) > 0) return self;
	return layout_content_contains(self, point) ? self : nil;
}
@end

static int bridge_UIKitControls_vstack(lua_State *L) {

	UIView *obj = [[LuaLayoutView alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(obj, &kAxisKey, @"vstack", OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_hstack(lua_State *L) {

	UIView *obj = [[LuaLayoutView alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(obj, &kAxisKey, @"hstack", OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_flowStack(lua_State *L) {

	UIView *obj = [[LuaLayoutView alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(obj, &kAxisKey, @"flow", OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_zstack(lua_State *L) {
	UIView *obj = [[LuaLayoutView alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(obj, &kAxisKey, @"zstack", OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

@interface LuaUIKitScrollView : UIScrollView
@property (nonatomic, strong) UIView *luaContent;
@property (nonatomic) CGSize minimumContentSize;
@property (nonatomic, copy) NSString *scrollTargetBehavior;
@end

/* SwiftUI scrollTargetBehavior(.viewAligned): a released drag settles with a
 * child of the content stack at the content's leading padding, advancing at
 * least one child in the direction of a flick, as App Store cards do.
 * `.paging` is UIScrollView's own paging by the visible width. */
@interface LuaScrollTargetDelegate : NSObject <UIScrollViewDelegate>
@end
@implementation LuaScrollTargetDelegate
- (void)scrollViewWillEndDragging:(UIScrollView *)scroll withVelocity:(CGPoint)velocity
		targetContentOffset:(inout CGPoint *)target {
	if (![scroll isKindOfClass:LuaUIKitScrollView.class]) return;
	LuaUIKitScrollView *owner = (LuaUIKitScrollView *)scroll;
	if (![owner.scrollTargetBehavior isEqualToString:@"viewAligned"]) return;
	UIView *content = owner.luaContent;
	CGFloat limit = MAX(0, scroll.contentSize.width - scroll.bounds.size.width);
	CGFloat inset = view_padding_edge(content, YES);
	CGFloat current = scroll.contentOffset.x, proposed = target->x;
	CGFloat nearest = proposed, nearestDistance = CGFLOAT_MAX;
	CGFloat forward = limit, backward = 0;
	BOOL hasForward = NO, hasBackward = NO;
	for (UIView *child in content.subviews) {
		if (child.hidden) continue;
		CGFloat offset = MIN(limit, MAX(0, child.frame.origin.x - inset));
		if (fabs(offset - proposed) < nearestDistance) { nearest = offset; nearestDistance = fabs(offset - proposed); }
		if (offset > current + 1 && (!hasForward || offset < forward)) { forward = offset; hasForward = YES; }
		if (offset < current - 1 && (!hasBackward || offset > backward)) { backward = offset; hasBackward = YES; }
	}
	if (velocity.x > kScrollTargetFlickVelocity && hasForward) nearest = MAX(nearest, forward);
	else if (velocity.x < -kScrollTargetFlickVelocity && hasBackward) nearest = MIN(nearest, backward);
	target->x = nearest;
}
@end

@implementation LuaUIKitScrollView
- (void)safeAreaInsetsDidChange {
	[super safeAreaInsetsDidChange];
	[self setNeedsLayout];
}
- (void)setScrollTargetBehavior:(NSString *)behavior {
	_scrollTargetBehavior = [behavior copy];
	BOOL aligned = [behavior isEqualToString:@"viewAligned"];
	self.pagingEnabled = [behavior isEqualToString:@"paging"];
	self.decelerationRate = aligned ? UIScrollViewDecelerationRateFast : UIScrollViewDecelerationRateNormal;
	LuaScrollTargetDelegate *delegate = aligned ? [[LuaScrollTargetDelegate alloc] init] : nil;
	objc_setAssociatedObject(self, &kScrollTargetDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN);
	self.delegate = delegate;
}
- (void)layoutSubviews {
	[super layoutSubviews];
	if (!self.luaContent) return;
	self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
	self.contentInset = UIEdgeInsetsZero;
	CGSize viewport = self.bounds.size;
	// A vertical feed may also contain width-relative cards. Resolve their
	// aspect ratios before measuring the scroll content's natural height.
	apply_scroll_container_widths(self.luaContent, viewport.width);
	CGFloat topInset = view_padding_top(self);
	if (self.scrollOverlayAccessory) topInset += MAX(0, self.safeAreaInsets.top);
	CGFloat bottomInset = self.alwaysBounceVertical ? uikit_scroll_bottom_inset(self) : 0;
	self.scrollIndicatorInsets = UIEdgeInsetsMake(0, 0, bottomInset, 0);
	CGSize measured = measure_size(self.luaContent, CGSizeMake(
		self.alwaysBounceHorizontal ? CGFLOAT_MAX : viewport.width,
		self.alwaysBounceVertical ? CGFLOAT_MAX : viewport.height));
	CGFloat minimumHeight = MAX(measured.height, self.minimumContentSize.height);
	CGSize content = CGSizeMake(
		self.alwaysBounceHorizontal ? MAX(viewport.width, MAX(measured.width, self.minimumContentSize.width)) : viewport.width,
		self.alwaysBounceVertical ? MAX(viewport.height, topInset + minimumHeight + bottomInset) : viewport.height);
	self.luaContent.frame = CGRectMake(0, topInset, content.width,
		MAX(minimumHeight, content.height - topInset - bottomInset));
	layout_recursive(self.luaContent, content.width);
	self.contentSize = content;
	NSString *anchor = objc_getAssociatedObject(self, &kScrollAnchorKey);
	if (anchor && self.bounds.size.height > 0 && self.contentSize.height > 0) {
		objc_setAssociatedObject(self, &kScrollAnchorKey, nil, OBJC_ASSOCIATION_RETAIN);
		CGFloat limit = MAX(0, self.contentSize.height - self.bounds.size.height);
		CGFloat y = [anchor isEqualToString:@"top"] ? 0 : limit;
		if ([anchor isEqualToString:@"bottom"] || [anchor isEqualToString:@"top"])
			self.contentOffset = CGPointMake(0, y);
	}
}
@end

@interface UIScrollView (LuaKeyboardScroll)
@property(nonatomic) BOOL scrollOnKeyboard;
@end
@implementation UIScrollView (LuaKeyboardScroll)
- (BOOL)scrollOnKeyboard {
	return [objc_getAssociatedObject(self, &kScrollOnKeyboardKey) boolValue];
}
- (void)setScrollOnKeyboard:(BOOL)value {
	objc_setAssociatedObject(self, &kScrollOnKeyboardKey, @(value), OBJC_ASSOCIATION_RETAIN);
}
@end

static UIView *uikit_view_with_identifier(UIView *view, NSString *identifier) {
	if (identifier.length == 0) return nil;
	if ([view.accessibilityIdentifier isEqualToString:identifier]) return view;
	for (UIView *child in view.subviews) {
		UIView *found = uikit_view_with_identifier(child, identifier);
		if (found) return found;
	}
	return nil;
}

static void uikit_scroll_mark_keyboard(UIView *view) {
	if ([view isKindOfClass:[UIScrollView class]] && ((UIScrollView *)view).scrollOnKeyboard)
		objc_setAssociatedObject(view, &kScrollAnchorKey, @"bottom", OBJC_ASSOCIATION_RETAIN);
	for (UIView *child in view.subviews) uikit_scroll_mark_keyboard(child);
}

static int bridge_uikit_scroll_to(lua_State *L) {
	UIScrollView *scroll = lua_objc_check_object(L, 1, [UIScrollView class], "ScrollView");
	NSString *target = [NSString stringWithUTF8String:luaL_checkstring(L, 2)];
	BOOL animated = lua_toboolean(L, 3);
	/* The viewport edge an identified view is brought to, as SwiftUI's
	 * scrollTo(_:anchor:): "bottom" (the default) or "top". */
	BOOL top = strcmp(luaL_optstring(L, 4, "bottom"), "top") == 0;
	/* Measure the target in the layout the caller's writes imply, so a scroll
	 * issued right after new content arrives travels to where it is. */
	uikit_layout_if_needed(scroll);
	[scroll layoutIfNeeded];
	CGFloat limit = MAX(0, scroll.contentSize.height - scroll.bounds.size.height);
	CGFloat y = scroll.contentOffset.y;
	if ([target isEqualToString:@"bottom"]) y = limit;
	else if ([target isEqualToString:@"top"]) y = 0;
	else if ([scroll isKindOfClass:[LuaUIKitScrollView class]]) {
		UIView *content = ((LuaUIKitScrollView *)scroll).luaContent;
		UIView *match = uikit_view_with_identifier(content, target);
		if (!match) return 0;
		CGRect rect = [match convertRect:match.bounds toView:scroll];
		y = top ? CGRectGetMinY(rect) - (scroll.scrollOverlayAccessory ? scroll.safeAreaInsets.top : 0)
			: CGRectGetMaxY(rect) - scroll.bounds.size.height
				+ (scroll.scrollOverlayAccessory ? uikit_scroll_bottom_inset(scroll) : 0);
		y = MIN(MAX(0, y), limit);
	} else {
		return 0;
	}
	/* An edge target without animation is kept for the next layout, which may
	 * be the first to size the viewport. An animated one must not be: the
	 * layout passes of the animation would jump to its end. */
	BOOL edge = [target isEqualToString:@"bottom"] || [target isEqualToString:@"top"];
	objc_setAssociatedObject(scroll, &kScrollAnchorKey, edge && !animated ? target : nil, OBJC_ASSOCIATION_RETAIN);
	[scroll setContentOffset:CGPointMake(0, y) animated:animated];
	return 0;
}

static int bridge_UIKitControls_scrollView(lua_State *L) {
	UIView *content = check_view(L, 1);
	CGFloat contentWidth = (CGFloat)luaL_optnumber(L, 2, 0);
	CGFloat contentHeight = (CGFloat)luaL_optnumber(L, 3, 0);
	BOOL horizontal = lua_toboolean(L, 4);
	BOOL vertical = lua_toboolean(L, 5);
	LuaUIKitScrollView *scroll = [[LuaUIKitScrollView alloc] initWithFrame:CGRectZero];
	if (!lua_isnoneornil(L, 6)) {
		static const char *const styles[] = { "automatic", "soft", "hard", NULL };
		int style = luaL_checkoption(L, 6, NULL, styles);
		if (@available(iOS 26.0, *)) {
			scroll.topEdgeEffect.style = @[ UIScrollEdgeEffectStyle.automaticStyle,
				UIScrollEdgeEffectStyle.softStyle, UIScrollEdgeEffectStyle.hardStyle ][style];
		}
	}
	/* Safe-area placement is owned by LuaHostingController. Automatic UIKit
	 * adjustment would add the same inset again to the root scroll content. */
	scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
	scroll.contentInset = UIEdgeInsetsZero;
	scroll.scrollIndicatorInsets = UIEdgeInsetsZero;
	scroll.luaContent = content;
	scroll.minimumContentSize = CGSizeMake(contentWidth, contentHeight);
	scroll.alwaysBounceHorizontal = horizontal;
	scroll.alwaysBounceVertical = vertical;
	/* A horizontal shelf is a row of buttons: deliver touches at once so a
	 * quick tap opens the card, while a horizontal drag still scrolls. */
	if (horizontal && !vertical) {
		scroll.delaysContentTouches = NO;
		/* A shelf scrolls sideways within the page; iOS 26 edge effects belong
		 * to the page's own scroll view under the bars, never to a shelf. */
		if (@available(iOS 26.0, *)) {
			scroll.topEdgeEffect.hidden = YES;
			scroll.bottomEdgeEffect.hidden = YES;
			scroll.leftEdgeEffect.hidden = YES;
			scroll.rightEdgeEffect.hidden = YES;
		}
	}
	scroll.showsHorizontalScrollIndicator = horizontal;
	scroll.showsVerticalScrollIndicator = vertical;
	[scroll addSubview:content];
	CGRect frame = content.frame;
	if (contentWidth > 0) frame.size.width = contentWidth;
	if (contentHeight > 0) frame.size.height = contentHeight;
	content.frame = frame;
	objc_setAssociatedObject(scroll, &kScrollContentKey, content,
		OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(scroll, &kFlexibleKey, @YES,
		OBJC_ASSOCIATION_RETAIN);
	push_objc(L, scroll, "uiview");
	return 1;
}

static int bridge_UIKitControls_hsplit(lua_State *L) {

	UIView *obj = [[UIView alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(obj, &kAxisKey, @"hsplit", OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(obj, &kFlexibleKey, @YES, OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_spacer(lua_State *L) {

	UIView *obj = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
	objc_setAssociatedObject(obj, &kFlexibleKey, @YES, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(obj, &kFlexBasisKey, @0, OBJC_ASSOCIATION_RETAIN);
	/* SwiftUI's Spacer is empty space: it never claims a touch, so a stack
	 * laid over other content (a floating bar above an app) passes touches
	 * in its spacers through to what lies beneath. */
	obj.userInteractionEnabled = NO;
	objc_setAssociatedObject(obj, &kHitTestingDisabledKey, @YES, OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

// UITextInputTraits are forwarded by UIKit and are not reliably KVC-settable.
// Expose a semantic editing mode on the exported controls instead.
static void set_verbatim_input(id<UITextInputTraits> input, BOOL verbatim) {
	input.inlinePredictionType = verbatim ? UITextInlinePredictionTypeNo : UITextInlinePredictionTypeDefault;
	input.autocorrectionType = verbatim ? UITextAutocorrectionTypeNo : UITextAutocorrectionTypeDefault;
	input.autocapitalizationType = verbatim ? UITextAutocapitalizationTypeNone : UITextAutocapitalizationTypeSentences;
	input.smartQuotesType = verbatim ? UITextSmartQuotesTypeNo : UITextSmartQuotesTypeDefault;
	input.smartDashesType = verbatim ? UITextSmartDashesTypeNo : UITextSmartDashesTypeDefault;
	input.spellCheckingType = verbatim ? UITextSpellCheckingTypeNo : UITextSpellCheckingTypeDefault;
}

/* SwiftUI `ToolbarItemPlacement.keyboard`: a text input inside a page with
 * keyboard toolbar items shows them above the keyboard while it edits. The
 * page's view controller owns the bar (see `_pageToolbar`); the input finds
 * it up the responder chain when UIKit asks for its accessory. */
@class LuaKeyboardToolbar;
static UIView *keyboard_toolbar_for_input(LuaKeyboardToolbar *toolbar, UIResponder *input);
static UIView *page_keyboard_toolbar(UIResponder *input) {
	for (UIResponder *responder = input; responder; responder = responder.nextResponder) {
		LuaKeyboardToolbar *toolbar = objc_getAssociatedObject(responder, &kKeyboardToolbarKey);
		if (toolbar) {
			if ([objc_getAssociatedObject(responder, &kKeyboardToolbarSuppressedKey) boolValue]) return nil;
			return keyboard_toolbar_for_input(toolbar, input);
		}
	}
	return nil;
}

@interface LuaTextField : UITextField
@property(nonatomic) BOOL verbatim;
@end
@implementation LuaTextField
- (void)setVerbatim:(BOOL)value { _verbatim = value; set_verbatim_input(self, value); }
- (UIView *)inputAccessoryView { return super.inputAccessoryView ?: page_keyboard_toolbar(self); }
@end

@interface LuaTextView : UITextView
@property(nonatomic) BOOL verbatim;
@property(nonatomic, copy) NSString *placeholder;
@end
/* SwiftUI `TextField(axis: .vertical)` prompt: UITextView has no
 * placeholder, so an empty editor shows a label in the editor's font and
 * the system placeholder color where the first glyph would sit. */
@implementation LuaTextView {
	UILabel *_placeholderLabel;
}
- (void)setVerbatim:(BOOL)value { _verbatim = value; set_verbatim_input(self, value); }
- (UIView *)inputAccessoryView { return super.inputAccessoryView ?: page_keyboard_toolbar(self); }
- (void)setPlaceholder:(NSString *)value {
	_placeholder = [value copy];
	if (!_placeholderLabel) {
		_placeholderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		_placeholderLabel.textColor = UIColor.placeholderTextColor;
		_placeholderLabel.isAccessibilityElement = NO;
		[self addSubview:_placeholderLabel];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(placeholderTextChanged)
			name:UITextViewTextDidChangeNotification object:self];
	}
	_placeholderLabel.text = _placeholder;
	[self placeholderTextChanged];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)placeholderTextChanged {
	_placeholderLabel.hidden = !_placeholder.length || self.text.length > 0;
	[self setNeedsLayout];
}
- (void)setText:(NSString *)text { [super setText:text]; [self placeholderTextChanged]; }
- (void)setFont:(UIFont *)font { [super setFont:font]; [self setNeedsLayout]; }
- (void)layoutSubviews {
	[super layoutSubviews];
	if (!_placeholderLabel) return;
	_placeholderLabel.font = self.font;
	UIEdgeInsets inset = self.textContainerInset;
	CGFloat padding = self.textContainer.lineFragmentPadding;
	CGFloat width = MAX(0, self.bounds.size.width - inset.left - inset.right - 2 * padding);
	CGSize size = [_placeholderLabel sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
	_placeholderLabel.frame = CGRectMake(inset.left + padding, inset.top, MIN(width, size.width), size.height);
}
@end

static int bridge_UIKitControls_textField(lua_State *L) {
	const char *text = luaL_optstring(L, 1, "");
	UITextField *obj = [[LuaTextField alloc] initWithFrame:CGRectZero];
	obj.text = [NSString stringWithUTF8String:text];
	push_objc(L, obj, "uiview");
	return 1;
}

@interface LuaSearchTextField : UISearchTextField
@end

@implementation LuaSearchTextField
- (CGSize)intrinsicContentSize {
	// A standalone field's native fitting height is more compact than a search bar.
	CGSize size = [super intrinsicContentSize];
	size.height = MAX(size.height, kSearchFieldMinimumHeight);
	return size;
}
@end

static int bridge_UIKitControls_searchField(lua_State *L) {
	const char *text = luaL_optstring(L, 1, "");
	const char *placeholder = luaL_optstring(L, 2, "Search");
	UISearchTextField *obj = [[LuaSearchTextField alloc] initWithFrame:CGRectZero];
	obj.text = [NSString stringWithUTF8String:text];
	obj.placeholder = [NSString stringWithUTF8String:placeholder];
	[obj sizeToFit];
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_textEditor(lua_State *L) {
	const char *text = luaL_optstring(L, 1, "");
	UITextView *obj = [[LuaTextView alloc] initWithFrame:CGRectZero];
	obj.text = [NSString stringWithUTF8String:text];
	obj.editable = lua_isnoneornil(L, 2) ? YES : lua_toboolean(L, 2);
	obj.selectable = lua_isnoneornil(L, 3) ? YES : lua_toboolean(L, 3);
	if (!lua_isnoneornil(L, 4) && !lua_toboolean(L, 4))
		obj.backgroundColor = UIColor.clearColor;
	obj.scrollEnabled = YES;
	obj.font = [UIFont systemFontOfSize:17.0];
	[obj sizeToFit];
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_accessibility_text_size(lua_State *L) {
	lua_pushboolean(L, UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory));
	return 1;
}

static int bridge_scale_label(lua_State *L) {
	UILabel *label = lua_objc_check_object(L, 1, UILabel.class, "Label");
	static const char *const styles[] = {"body", "headline", "subheadline", "largeTitle", "title2",
		"footnote", "caption", "callout", NULL};
	UIFontTextStyle textStyle = @[UIFontTextStyleBody, UIFontTextStyleHeadline, UIFontTextStyleSubheadline,
		UIFontTextStyleLargeTitle, UIFontTextStyleTitle2, UIFontTextStyleFootnote, UIFontTextStyleCaption1,
		UIFontTextStyleCallout][luaL_checkoption(L, 2, NULL, styles)];
	label.font = lua_toboolean(L, 4)
		? [[UIFontMetrics metricsForTextStyle:textStyle] scaledFontForFont:label.font]
		: [UIFont preferredFontForTextStyle:textStyle];
	label.adjustsFontForContentSizeCategory = YES;
	if (lua_toboolean(L, 3)) label.accessibilityTraits |= UIAccessibilityTraitHeader;
	return 0;
}

static int bridge_unavailable_view(lua_State *L) {
	BOOL loading = lua_toboolean(L, 4);
	UIContentUnavailableConfiguration *config = loading ?
		UIContentUnavailableConfiguration.loadingConfiguration : UIContentUnavailableConfiguration.emptyConfiguration;
	config.text = @(luaL_checkstring(L, 1));
	if (!lua_isnoneornil(L, 2)) config.secondaryText = @(luaL_checkstring(L, 2));
	if (!loading && !lua_isnoneornil(L, 3)) config.image = [UIImage systemImageNamed:@(luaL_checkstring(L, 3))];
	push_objc(L, [[UIContentUnavailableView alloc] initWithConfiguration:config], "uiview");
	return 1;
}

static int bridge_UIKitControls_label(lua_State *L) {
	const char *text = luaL_optstring(L, 1, "");
	UILabel *obj = [[UILabel alloc] initWithFrame:CGRectZero];
	obj.text = [NSString stringWithUTF8String:text];
	/* SwiftUI Text is single-line unless the caller requests a line limit. */
	obj.numberOfLines = 0;
	obj.lineBreakMode = NSLineBreakByWordWrapping;
	[obj sizeToFit];
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_separator(lua_State *L) {
	const char *orientation = luaL_optstring(L, 1, "horizontal");
	BOOL vertical = strcmp(orientation, "vertical") == 0;
	UIView *obj = [[UIView alloc] initWithFrame:CGRectZero];
	obj.backgroundColor = UIColor.separatorColor;
	objc_setAssociatedObject(obj, vertical ? &kFixedWidthKey : &kFixedHeightKey,
		@(kSeparatorThickness),
		OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(obj, vertical ? &kFillHeightKey : &kFillWidthKey, @YES,
		OBJC_ASSOCIATION_RETAIN);
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_progressIndicator(lua_State *L) {
	UIActivityIndicatorView *obj =
		[[UIActivityIndicatorView alloc] initWithFrame:CGRectZero];
	[obj startAnimating];
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_progressView(lua_State *L) {
	CGFloat progress = (CGFloat)luaL_optnumber(L, 1, 0);
	UIProgressView *obj = [[UIProgressView alloc]
		initWithProgressViewStyle:UIProgressViewStyleDefault];
	obj.progress = MIN(MAX(progress, 0.0), 1.0);
	[obj sizeToFit];
	push_objc(L, obj, "uiview");
	return 1;
}

@interface LuaPageControlView : UIView
@property(nonatomic, strong) UIPageControl *control;
@end

@implementation LuaPageControlView
- (void)layoutSubviews {
	[super layoutSubviews];
	self.control.frame = self.bounds;
}
@end

static int bridge_UIKitControls_pageControl(lua_State *L) {
	NSInteger pages = (NSInteger)luaL_optinteger(L, 1, 0);
	LuaPageControlView *view = [[LuaPageControlView alloc] initWithFrame:CGRectMake(0, 0, 88, 32)];
	view.backgroundColor = UIColor.clearColor;
	view.control = [[UIPageControl alloc] initWithFrame:view.bounds];
	view.control.numberOfPages = MAX(0, pages);
	view.control.currentPage = (NSInteger)luaL_optinteger(L, 2, 0);
	view.control.pageIndicatorTintColor = [UIColor colorWithWhite:0.8 alpha:0.8];
	view.control.currentPageIndicatorTintColor = UIColor.whiteColor;
	[view addSubview:view.control];
	push_objc(L, view, "uiview");
	return 1;
}

@interface LuaGradientView : UIView
@property(nonatomic, strong) CAGradientLayer *gradient;
@property(nonatomic) CGPoint radialAnchor;
@property(nonatomic) CGPoint radialOffset;
@property(nonatomic) CGFloat radius;
/* Semantic stops, kept so the layer's CGColors follow the appearance. */
@property(nonatomic, copy) NSArray<UIColor *> *colors;
- (void)resolveColors;
@end

@implementation LuaGradientView
// A fill has no intrinsic content; its previous frame is never a new ideal size.
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeZero; }
- (void)layoutSubviews {
	[super layoutSubviews];
	self.gradient.frame = self.bounds;
	CGSize size = self.bounds.size;
	if (self.radius > 0 && size.width > 0 && size.height > 0) {
		CGPoint center = CGPointMake(self.radialAnchor.x + self.radialOffset.x / size.width,
			self.radialAnchor.y + self.radialOffset.y / size.height);
		self.gradient.startPoint = center;
		self.gradient.endPoint = CGPointMake(center.x + self.radius / size.width, center.y + self.radius / size.height);
	}
	/* A layer takes its corner from the view, but a sublayer is not clipped
	 * by it; the gradient carries the same corner. */
	self.gradient.cornerRadius = self.layer.cornerRadius;
	self.gradient.cornerCurve = self.layer.cornerCurve;
}
- (void)resolveColors {
	if (!self.colors) return;
	NSMutableArray *resolved = [NSMutableArray arrayWithCapacity:self.colors.count];
	for (UIColor *color in self.colors) {
		[resolved addObject:(id)[color resolvedColorWithTraitCollection:self.traitCollection].CGColor];
	}
	self.gradient.colors = resolved;
}
@end

/* SwiftUI gradients: semantic
 * stops between two unit points, top-left origin. */
static int bridge_UIKitControls_linearGradientColors(lua_State *L) {
	LuaGradientView *view = (LuaGradientView *)check_view(L, 1);
	luaL_checktype(L, 2, LUA_TTABLE);
	NSMutableArray<UIColor *> *colors = [NSMutableArray array];
	lua_Integer count = luaL_len(L, 2);
	if (count < 2) return luaL_error(L, "LinearGradient colors needs at least two colors");
	for (lua_Integer index = 1; index <= count; index++) {
		lua_geti(L, 2, index);
		[colors addObject:lua_objc_uikit_system_color(luaL_checkstring(L, -1))];
		lua_pop(L, 1);
	}
	view.colors = colors;
	view.gradient.locations = nil;
	if (lua_istable(L, 7)) {
		luaL_argcheck(L, luaL_len(L, 7) == count, 7, "each color needs a gradient location");
		NSMutableArray<NSNumber *> *locations = [NSMutableArray arrayWithCapacity:count];
		for (lua_Integer i = 1; i <= count; i++) {
			lua_geti(L, 7, i);
			double value = luaL_checknumber(L, -1);
			lua_pop(L, 1);
			luaL_argcheck(L, value >= locations.lastObject.doubleValue && value <= 1, 7,
				"expected ordered gradient locations in 0...1");
			[locations addObject:@(value)];
		}
		view.gradient.locations = locations;
	}
	CGPoint start = CGPointMake(luaL_checknumber(L, 3), luaL_checknumber(L, 4));
	CGPoint end = CGPointMake(luaL_checknumber(L, 5), luaL_checknumber(L, 6));
	if (!lua_isnoneornil(L, 8)) {
		CGFloat radius = luaL_checknumber(L, 8);
		luaL_argcheck(L, isfinite(radius) && radius > 0, 8, "expected a positive radius");
		view.gradient.type = kCAGradientLayerRadial;
		view.radius = radius;
		view.radialAnchor = start;
		view.radialOffset = end;
	} else {
		view.gradient.startPoint = start;
		view.gradient.endPoint = end;
	}
	[view resolveColors];
	return 0;
}

static int bridge_UIKitControls_linearGradient(lua_State *L) {
	CGFloat topAlpha = (CGFloat)luaL_optnumber(L, 1, 0);
	CGFloat middleAlpha = (CGFloat)luaL_optnumber(L, 2, 0.5);
	CGFloat middleLocation = (CGFloat)luaL_optnumber(L, 3, 0.6);
	CGFloat bottomAlpha = (CGFloat)luaL_optnumber(L, 4, 0.82);
	LuaGradientView *view = [[LuaGradientView alloc] initWithFrame:CGRectZero];
	CAGradientLayer *gradient = [CAGradientLayer layer];
	gradient.colors = @[(id)[UIColor colorWithWhite:0 alpha:topAlpha].CGColor,
		(id)[UIColor colorWithWhite:0 alpha:topAlpha].CGColor,
		(id)[UIColor colorWithWhite:0 alpha:middleAlpha].CGColor,
		(id)[UIColor colorWithWhite:0 alpha:bottomAlpha].CGColor];
	gradient.locations = @[@0.0, @0.3, @(middleLocation), @1.0];
	gradient.startPoint = CGPointMake(0.5, 0);
	gradient.endPoint = CGPointMake(0.5, 1);
	view.gradient = gradient;
	[view.layer addSublayer:gradient];
	view.userInteractionEnabled = NO;
	[view registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
		withHandler:^(LuaGradientView *changed, UITraitCollection *previous) {
			(void)previous;
			[changed resolveColors];
		}];
	push_objc(L, view, "uiview");
	return 1;
}

static int bridge_UIKitControls_button(lua_State *L) {
	const char *title = luaL_checkstring(L, 1);
	UIView *content = lua_isnoneornil(L, 7) ? nil : check_view(L, 7);
	UIFont *font = lua_isnoneornil(L, 6) ? nil : lua_to_objc_value(L, 6);
	BOOL has_callback = !lua_isnoneornil(L, 2);
	const char *style = luaL_optstring(L, 3, "default");
	const char *systemImage = luaL_optstring(L, 4, "");
	const char *role = luaL_optstring(L, 5, "");
	CGFloat symbolSize = (CGFloat)luaL_optnumber(L, 8, 0);
	const char *foregroundStyle = luaL_optstring(L, 9, "");
	const char *weightName = luaL_optstring(L, 10, "regular");
	const char *controlSize = luaL_optstring(L, 11, "");
	/* SwiftUI .controlSize maps onto the configuration's system sizes. */
	UIButtonConfigurationSize buttonSize = UIButtonConfigurationSizeMedium;
	if (strcmp(controlSize, "mini") == 0) buttonSize = UIButtonConfigurationSizeMini;
	else if (strcmp(controlSize, "small") == 0) buttonSize = UIButtonConfigurationSizeSmall;
	else if (strcmp(controlSize, "large") == 0) buttonSize = UIButtonConfigurationSizeLarge;
	else if (controlSize[0] && strcmp(controlSize, "regular") != 0)
		return luaL_error(L, "button controlSize must be mini, small, regular, or large");
	LuaReg *callback = has_callback ? lua_reg_create(L, 2, YES) : nil;

	UIButton *obj = [UIButton buttonWithType:UIButtonTypeSystem];
	NSString *buttonTitle = [NSString stringWithUTF8String:title];
	UIButtonConfiguration *configuration = nil;
	if (strcmp(style, "bordered") == 0) {
		configuration = [UIButtonConfiguration borderedButtonConfiguration];
		configuration.baseForegroundColor = UIColor.tintColor;
	} else if (strcmp(style, "borderedProminent") == 0) {
		configuration = [UIButtonConfiguration borderedProminentButtonConfiguration];
	} else if (strcmp(style, "glass") == 0) {
		if (@available(iOS 26.0, *)) configuration = [UIButtonConfiguration glassButtonConfiguration];
		else configuration = [UIButtonConfiguration borderedButtonConfiguration];
	} else if (strcmp(style, "glassProminent") == 0) {
		if (@available(iOS 26.0, *)) configuration = [UIButtonConfiguration prominentGlassButtonConfiguration];
		else configuration = [UIButtonConfiguration borderedProminentButtonConfiguration];
		/* SwiftUI .glassProminent: white type on glass filled with the tint. */
		configuration.baseForegroundColor = UIColor.whiteColor;
	} else if (strcmp(style, "default") == 0 || strcmp(style, "plain") == 0
		|| strcmp(style, "link") == 0) {
		configuration = [UIButtonConfiguration plainButtonConfiguration];
		configuration.contentInsets = NSDirectionalEdgeInsetsZero;
		configuration.baseForegroundColor = strcmp(style, "default") == 0
			? UIColor.tintColor : UIColor.labelColor;
		obj.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
	} else if (systemImage[0] || role[0]) {
		configuration = [UIButtonConfiguration plainButtonConfiguration];
	}
	if (configuration) {
		configuration.title = buttonTitle;
		// Configured buttons rebuild their title label; keep typography on the
		// configuration so state changes retain the requested font.
		if (font) configuration.attributedTitle = [[NSAttributedString alloc]
			initWithString:buttonTitle attributes:@{NSFontAttributeName:font}];
		if (systemImage[0])
			configuration.image = [UIImage systemImageNamed:
				[NSString stringWithUTF8String:systemImage]];
		if (symbolSize > 0)
			configuration.preferredSymbolConfigurationForImage =
				[UIImageSymbolConfiguration configurationWithPointSize:symbolSize
					weight:lua_objc_uikit_symbol_weight(weightName) scale:UIImageSymbolScaleMedium];
		// "accent" stays dynamic: the button has no ancestor to take a tint from yet.
		if (foregroundStyle[0])
			configuration.baseForegroundColor = lua_objc_uikit_system_color(foregroundStyle);
		if (controlSize[0]) configuration.buttonSize = buttonSize;
		if (!lua_isnoneornil(L, 12)) configuration.imagePadding = luaL_checknumber(L, 12);
		if (strcmp(role, "destructive") == 0) {
			if (strcmp(style, "borderedProminent") == 0) {
				configuration.baseBackgroundColor = UIColor.systemRedColor;
				configuration.baseForegroundColor = UIColor.whiteColor;
			} else {
				configuration.baseForegroundColor = UIColor.systemRedColor;
			}
		}
		obj.configuration = configuration;
	} else {
		[obj setTitle:buttonTitle forState:UIControlStateNormal];
		if (font) obj.titleLabel.font = font;
	}
	[obj sizeToFit];
	if (content) {
		content.userInteractionEnabled = NO;
		[obj addSubview:content];
		objc_setAssociatedObject(obj, &kButtonContentKey, content, OBJC_ASSOCIATION_RETAIN);
	}
	if (callback) {
		lua_reg_store(obj, &kCallbackKey, callback);
		[obj addTarget:[LuaButtonTarget shared] action:@selector(onAction:) forControlEvents:UIControlEventTouchUpInside];
	}
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_link(lua_State *L) {
	const char *title = luaL_checkstring(L, 1);
	const char *urlString = luaL_checkstring(L, 2);
	const char *symbol = luaL_optstring(L, 3, "");
	NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:urlString]];
	if (!url) return luaL_error(L, "Link URL is invalid");

	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	UIButtonConfiguration *configuration =
		[UIButtonConfiguration plainButtonConfiguration];
	configuration.title = [NSString stringWithUTF8String:title];
	if (symbol[0]) configuration.image = [UIImage systemImageNamed:@(symbol)];
	button.configuration = configuration;
	button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
	LuaLinkTarget *target = [[LuaLinkTarget alloc] init];
	target.url = url;
	[button addTarget:target action:@selector(onAction:)
		forControlEvents:UIControlEventTouchUpInside];
	objc_setAssociatedObject(button, &kCallbackKey, target,
		OBJC_ASSOCIATION_RETAIN);
	[button sizeToFit];
	push_objc(L, button, "uiview");
	return 1;
}

@interface LuaMenuStore : NSObject
@property (nonatomic, strong) NSArray<LuaReg *> *callbacks;
@end

@implementation LuaMenuStore
- (void)dealloc {
	for (LuaReg *reg in self.callbacks) [reg dispose];
}
@end

static int bridge_UIKitControls_menu(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	const char *buttonTitle = luaL_optstring(L, 2, "Menu");
	const char *systemImage = luaL_optstring(L, 3, "");
	const char *style = luaL_optstring(L, 4, "plain");
	CGFloat symbolSize = (CGFloat)luaL_optnumber(L, 5, kMenuSymbolPointSize);
	const char *imagePath = luaL_optstring(L, 6, "");
	/* With artwork, a corner radius makes the button a tile the artwork
	 * fills, as an app icon fills its rounded square, instead of a capsule
	 * with a thumbnail beside the title. */
	CGFloat tileRadius = (CGFloat)luaL_optnumber(L, 7, 0);
	if (strcmp(style, "plain") != 0 && strcmp(style, "glass") != 0)
		return luaL_error(L, "menu style must be 'plain' or 'glass'");
	if (symbolSize <= 0) return luaL_error(L, "menu symbolSize must be positive");
	/* <Separator /> divides the menu into sections. UIKit has no separator
	 * element; SwiftUI's Divider in a Menu becomes inline UIMenu groups. */
	NSMutableArray<UIMenuElement *> *sections = [NSMutableArray array];
	NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
	NSMutableArray<LuaReg *> *regs = [NSMutableArray array];
	NSInteger count = (NSInteger)luaL_len(L, 1);
	for (NSInteger i = 1; i <= count; i++) {
		lua_rawgeti(L, 1, i);
		lua_getfield(L, -1, "separator");
		BOOL separator = lua_toboolean(L, -1);
		lua_pop(L, 1);
		if (separator) {
			if (elements.count > 0) {
				[sections addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil
					options:UIMenuOptionsDisplayInline children:[elements copy]]];
				[elements removeAllObjects];
			}
			lua_pop(L, 1);
			continue;
		}
		lua_getfield(L, -1, "checked");
		BOOL checked = lua_toboolean(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, -1, "title");
		const char *title = luaL_optstring(L, -1, "");
		lua_pop(L, 1);
		lua_getfield(L, -1, "systemImage");
		const char *symbol = luaL_optstring(L, -1, "");
		lua_pop(L, 1);
		lua_getfield(L, -1, "imagePath");
		const char *imagePath = luaL_optstring(L, -1, "");
		lua_pop(L, 1);
		lua_getfield(L, -1, "role");
		const char *role = luaL_optstring(L, -1, "");
		lua_pop(L, 1);
		lua_getfield(L, -1, "action");
		LuaReg *itemReg = nil;
		if (lua_isfunction(L, -1)) {
			itemReg = lua_reg_create(L, -1, YES);
			[regs addObject:itemReg];
		} else {
			lua_pop(L, 1);
		}
		UIImage *itemImage = imagePath[0]
			? [UIImage imageWithContentsOfFile:[NSString stringWithUTF8String:imagePath]] : nil;
		if (itemImage) itemImage = [itemImage imageByPreparingThumbnailOfSize:
			CGSizeMake(kMenuArtworkPointSize, kMenuArtworkPointSize)];
		if (!itemImage && symbol[0]) itemImage = [UIImage systemImageNamed:[NSString stringWithUTF8String:symbol]];
		UIAction *action = [UIAction actionWithTitle:[NSString stringWithUTF8String:title]
			image:itemImage
			identifier:nil
			handler:^(__unused UIAction *selected) {
				if (!itemReg) return;
				lua_State *callL = lua_reg_live_state(itemReg);
				if (!callL || !lua_reg_push(itemReg)) return;
				lua_objc_pcall(callL, 0, 0, "menu");
			}];
		if (!itemReg) action.attributes = UIMenuElementAttributesDisabled;
		if (strcmp(role, "destructive") == 0)
			action.attributes |= UIMenuElementAttributesDestructive;
		if (checked) action.state = UIMenuElementStateOn;
		[elements addObject:action];
		lua_pop(L, 1);
	}

	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	UIButtonConfiguration *configuration = nil;
	if (strcmp(style, "glass") == 0) {
		if (@available(iOS 26.0, *)) configuration = [UIButtonConfiguration glassButtonConfiguration];
		else configuration = [UIButtonConfiguration borderedButtonConfiguration];
	} else {
		configuration = [UIButtonConfiguration plainButtonConfiguration];
	}
	configuration.title = [NSString stringWithUTF8String:buttonTitle];
	configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
	configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
	UIImage *buttonImage = imagePath[0]
		? [UIImage imageWithContentsOfFile:[NSString stringWithUTF8String:imagePath]] : nil;
	if (buttonImage && tileRadius > 0) {
		UIBackgroundConfiguration *background = UIBackgroundConfiguration.clearConfiguration;
		background.image = buttonImage;
		background.imageContentMode = UIViewContentModeScaleAspectFill;
		background.cornerRadius = tileRadius;
		configuration.background = background;
		configuration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
		buttonImage = nil;
		imagePath = "";
	}
	if (buttonImage) buttonImage = [buttonImage imageByPreparingThumbnailOfSize:
		CGSizeMake(kMenuArtworkPointSize, kMenuArtworkPointSize)];
	if (!buttonImage && systemImage[0] && !configuration.background.image) buttonImage = [UIImage systemImageNamed:
		[NSString stringWithUTF8String:systemImage]];
	if (buttonImage) {
		configuration.image = buttonImage;
		if (!imagePath[0]) configuration.preferredSymbolConfigurationForImage =
			[UIImageSymbolConfiguration configurationWithPointSize:symbolSize
				weight:UIImageSymbolWeightRegular scale:UIImageSymbolScaleMedium];
	}
	button.configuration = configuration;
	if (sections.count > 0 && elements.count > 0)
		[sections addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil
			options:UIMenuOptionsDisplayInline children:elements]];
	button.menu = [UIMenu menuWithTitle:@"" children:sections.count > 0 ? sections : elements];
	button.showsMenuAsPrimaryAction = YES;
	LuaMenuStore *store = [[LuaMenuStore alloc] init];
	store.callbacks = regs;
	objc_setAssociatedObject(button, &kTableSourceKey, store,
		OBJC_ASSOCIATION_RETAIN);
	[button sizeToFit];
	push_objc(L, button, "uiview");
	return 1;
}

static int bridge_UIKitControls_toggle(lua_State *L) {
	const char *label = luaL_checkstring(L, 1);
	BOOL is_on = (BOOL)lua_toboolean(L, 2);
	LuaReg *callback = lua_reg_opt(L, 3);

	UISwitch *obj = [[UISwitch alloc] initWithFrame:CGRectZero];
	obj.on = is_on;
	obj.accessibilityLabel = [NSString stringWithUTF8String:label];
	[obj sizeToFit];
	if (callback) {
		lua_reg_store(obj, &kCallbackKey, callback);
		[obj addTarget:[LuaButtonTarget shared] action:@selector(onAction:) forControlEvents:UIControlEventValueChanged];
	}
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_slider(lua_State *L) {
	CGFloat minimum = luaL_optnumber(L, 1, 0);
	CGFloat maximum = luaL_optnumber(L, 2, 1);
	CGFloat value = luaL_optnumber(L, 3, minimum);
	LuaReg *callback = lua_reg_opt(L, 4);

	UISlider *obj = [[UISlider alloc] initWithFrame:CGRectZero];
	obj.minimumValue = minimum;
	obj.maximumValue = MAX(minimum, maximum);
	obj.value = MIN(MAX(value, minimum), obj.maximumValue);
	[obj sizeToFit];
	if (callback) {
		lua_reg_store(obj, &kCallbackKey, callback);
		[obj addTarget:[LuaButtonTarget shared]
			action:@selector(onAction:)
			forControlEvents:UIControlEventValueChanged];
	}
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_stepper(lua_State *L) {
	CGFloat minimum = luaL_optnumber(L, 1, 0);
	CGFloat maximum = luaL_optnumber(L, 2, 100);
	CGFloat value = luaL_optnumber(L, 3, minimum);
	CGFloat step = luaL_optnumber(L, 4, 1);
	LuaReg *callback = lua_reg_opt(L, 5);

	UIStepper *obj = [[UIStepper alloc] initWithFrame:CGRectZero];
	obj.minimumValue = minimum;
	obj.maximumValue = MAX(minimum, maximum);
	obj.stepValue = MAX(0, step);
	obj.value = MIN(MAX(value, minimum), obj.maximumValue);
	[obj sizeToFit];
	if (callback) {
		lua_reg_store(obj, &kCallbackKey, callback);
		[obj addTarget:[LuaButtonTarget shared]
			action:@selector(onAction:)
			forControlEvents:UIControlEventValueChanged];
	}
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_UIKitControls_picker(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	NSInteger count = (NSInteger)luaL_len(L, 1);
	if (count < 1) return luaL_error(L, "Picker options must not be empty");
	NSMutableArray<NSString *> *options = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
	for (NSInteger i = 1; i <= count; i++) {
		lua_rawgeti(L, 1, i);
		const char *value = luaL_checkstring(L, -1);
		[options addObject:[NSString stringWithUTF8String:value]];
		lua_pop(L, 1);
	}
	NSInteger selected = luaL_optinteger(L, 2, 0);
	selected = MIN(MAX(selected, 0), count - 1);
	const char *style = luaL_optstring(L, 4, "automatic");
	LuaReg *callback = lua_reg_opt(L, 3);
	if (strcmp(style, "segmented") == 0) {
		UISegmentedControl *segmented = [[UISegmentedControl alloc]
			initWithItems:options];
		segmented.selectedSegmentIndex = selected;
		if (callback) {
			/* Every picker style reports the zero-based index it selected, as
			 * the menu and wheel styles do and as AppKit's Picker does. */
			lua_reg_store(segmented, &kCallbackKey, callback);
			__weak UISegmentedControl *weakSegmented = segmented;
			[segmented addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
				lua_State *callL = lua_reg_live_state(callback);
				if (!callL || !weakSegmented || !lua_reg_push(callback)) return;
				lua_pushinteger(callL, weakSegmented.selectedSegmentIndex);
				lua_objc_pcall(callL, 1, 0, "picker");
			}] forControlEvents:UIControlEventValueChanged];
		}
		[segmented sizeToFit];
		push_objc(L, segmented, "uiview");
		return 1;
	}
	if (strcmp(style, "wheel") != 0 && strcmp(style, "menu") != 0
		&& strcmp(style, "automatic") != 0)
		return luaL_error(L, "Picker style must be segmented, menu, wheel, or automatic");
	if (strcmp(style, "menu") == 0 || strcmp(style, "automatic") == 0) {
		NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
		for (NSInteger i = 0; i < count; i++) {
			NSInteger index = i;
			UIAction *action = [UIAction actionWithTitle:options[i] image:nil
				identifier:nil handler:^(__unused UIAction *selectedAction) {
					lua_State *callL = lua_reg_live_state(callback);
					if (!callL || !lua_reg_push(callback)) return;
					lua_pushinteger(callL, index);
					lua_objc_pcall(callL, 1, 0, "picker");
				}];
			[elements addObject:action];
		}
		UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
		[button setTitle:options[selected] forState:UIControlStateNormal];
		button.menu = [UIMenu menuWithTitle:@"" children:elements];
		button.showsMenuAsPrimaryAction = YES;
		if (callback) lua_reg_store(button, &kCallbackKey, callback);
		[button sizeToFit];
		push_objc(L, button, "uiview");
		return 1;
	}

	UIPickerView *obj = [[UIPickerView alloc] initWithFrame:CGRectZero];
	LuaPickerDataSource *source = [[LuaPickerDataSource alloc] init];
	source.options = options;
	obj.dataSource = source;
	obj.delegate = source;
	[obj selectRow:(NSUInteger)selected inComponent:0 animated:NO];
	objc_setAssociatedObject(obj, &kTableSourceKey, source, OBJC_ASSOCIATION_RETAIN);
	if (callback) lua_reg_store(obj, &kCallbackKey, callback);
	[obj sizeToFit];
	push_objc(L, obj, "uiview");
	return 1;
}

static int bridge_hit_test_target(lua_State *L) {
	UIView *view = check_view(L, 1);
	UIView *target = check_view(L, 2);
	CGPoint point = CGPointMake(luaL_checknumber(L, 3), luaL_checknumber(L, 4));
	lua_pushboolean(L, [view hitTest:point withEvent:nil] == target);
	return 1;
}
