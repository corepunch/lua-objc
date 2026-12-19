#pragma mark - LuaButtonTarget

@interface LuaButtonTarget : NSObject
+ (instancetype)shared;
@end

@implementation LuaButtonTarget

+ (instancetype)shared {
	static LuaButtonTarget *instance = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ instance = [[self alloc] init]; });
	return instance;
}

- (void)dispatchAction:(id)sender commandClick:(BOOL)commandClick {
	LuaReg *reg = objc_getAssociatedObject(sender, &kKeys[kCallbackKey]);
	lua_State *L = lua_reg_live_state(reg);
	if (!L || !lua_reg_push(reg)) return;
	push_objc(L, sender, "nsview");
	lua_pushboolean(L, commandClick);
	lua_objc_pcall(L, 2, 0, "button");
}

- (void)onAction:(id)sender {
	NSEvent *event = NSApp.currentEvent;
	BOOL mouse = event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeLeftMouseDown;
	[self dispatchAction:sender commandClick:mouse && (event.modifierFlags & NSEventModifierFlagCommand) != 0];
}

@end

static int bridge_invoke_action(lua_State *L) {
	ObjCRef *ref = lua_objc_test_ref(L, 1);
	if (!ref) return luaL_typeerror(L, 1, "Objective-C object");
	id obj = lua_objc_live_ptr(L, 1, ref);
	// Natively targeted items (the navigation back item) perform their own action.
	if ([obj respondsToSelector:@selector(target)] && [obj respondsToSelector:@selector(action)]) {
		id target = [obj target];
		SEL action = [obj action];
		if (target && action && target != [LuaButtonTarget shared]) {
			[[NSApplication sharedApplication] sendAction:action to:target from:obj];
			return 0;
		}
	}
	[[LuaButtonTarget shared] dispatchAction:obj commandClick:lua_toboolean(L, 2)];
	return 0;
}

#pragma mark - Shared lookup tables

typedef struct {
	NSString *name;
	NSInteger value;
} NameValueEntry;

static NameValueEntry GridLinesMap[] = {
	{@"horizontal", NSTableViewSolidHorizontalGridLineMask},
	{@"vertical",   NSTableViewSolidVerticalGridLineMask},
	{@"both",       NSTableViewSolidHorizontalGridLineMask | NSTableViewSolidVerticalGridLineMask},
	{nil, 0}
};

static NameValueEntry TableStyleMap[] = {
	{@"plain",     NSTableViewStylePlain},
	{@"fullWidth", NSTableViewStyleFullWidth},
	{@"inset",     NSTableViewStyleInset},
	{@"sourceList",NSTableViewStyleSourceList},
	{nil, -1}
};

static NameValueEntry AlignmentMap[] = {
	{@"trailing", NSTextAlignmentRight},
	{@"center",   NSTextAlignmentCenter},
	{nil, NSTextAlignmentLeft}
};

static NSInteger lookupNameValue(NSString *name, NameValueEntry *map, NSInteger defaultVal) {
	if (!name) return defaultVal;
	for (int i = 0; map[i].name; i++) {
		if ([name isEqualToString:map[i].name])
			return map[i].value;
	}
	return defaultVal;
}

static CGFloat lookupFontWeight(NSString *name) {
	if (!name) return NSFontWeightRegular;
	if ([name isEqualToString:@"bold"]) return NSFontWeightBold;
	if ([name isEqualToString:@"semibold"]) return NSFontWeightSemibold;
	if ([name isEqualToString:@"medium"]) return NSFontWeightMedium;
	if ([name isEqualToString:@"light"]) return NSFontWeightLight;
	if ([name isEqualToString:@"heavy"]) return NSFontWeightHeavy;
	return NSFontWeightRegular;
}

typedef struct {
	const char *key;
	void (^apply)(lua_State *L, int idx);
} TablePropParser;

typedef struct {
	const char *name;
	lua_CFunction func;
} MethodEntry;

static lua_CFunction lookupMethod(const char *name, MethodEntry *map) {
	for (int i = 0; map[i].name; i++) {
		if (strcmp(name, map[i].name) == 0)
			return map[i].func;
	}
	return NULL;
}

typedef NS_ENUM(NSInteger, LuaActionButtonStyle) {
	LuaActionButtonStylePlain,
	LuaActionButtonStylePrimary,
	LuaActionButtonStyleRow,
	LuaActionButtonStyleLink,
};

static NameValueEntry ActionButtonStyleMap[] = {
	{@"plain",   LuaActionButtonStylePlain},
	{@"primary", LuaActionButtonStylePrimary},
	{@"row",     LuaActionButtonStyleRow},
	{@"link",    LuaActionButtonStyleLink},
	{nil, LuaActionButtonStylePlain}
};

typedef NS_ENUM(NSInteger, LayoutAxis) {
	LayoutAxisNone = -1,
	LayoutAxisVStack,
	LayoutAxisHStack,
	LayoutAxisZStack,
	LayoutAxisHSplit,
	LayoutAxisVSplit,
	LayoutAxisFlow,
};

static LayoutAxis layout_axis(NSView *view) {
	NSNumber *val = objc_getAssociatedObject(view, &kKeys[kAxisKey]);
	return val ? (LayoutAxis)val.integerValue : LayoutAxisNone;
}

#pragma mark - Compound action button

static NSColor *semantic_color(NSString *name) {
	/* "light|dark" pairs resolve against the drawing appearance, like an
	 * asset-catalog colour with Any and Dark variants. */
	if (!name) return NSColor.labelColor;
	NSRange bar = [name rangeOfString:@"|"];
	if (bar.length > 0) {
		NSColor *light = semantic_color([name substringToIndex:bar.location]);
		NSColor *dark = semantic_color([name substringFromIndex:NSMaxRange(bar)]);
		return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
			NSAppearanceName match = [appearance bestMatchFromAppearancesWithNames:
				@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
			return [match isEqualToString:NSAppearanceNameDarkAqua] ? dark : light;
		}];
	}
	if ([name hasPrefix:@"#"] && name.length == 7) {
		unsigned int rgb = 0;
		NSScanner *scanner = [NSScanner scannerWithString:[name substringFromIndex:1]];
		if ([scanner scanHexInt:&rgb] && scanner.isAtEnd) {
			return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xff) / 255.0
				green:((rgb >> 8) & 0xff) / 255.0
				blue:(rgb & 0xff) / 255.0 alpha:1.0];
		}
	}
	if ([name isEqualToString:@"clear"]) return NSColor.clearColor;
	if ([name isEqualToString:@"systemGray"])   return NSColor.systemGrayColor;
	if ([name isEqualToString:@"systemGreen"])  return NSColor.systemGreenColor;
	if ([name isEqualToString:@"systemRed"])    return NSColor.systemRedColor;
	if ([name isEqualToString:@"systemBlue"])   return NSColor.systemBlueColor;
	if ([name isEqualToString:@"systemYellow"]) return NSColor.systemYellowColor;
	if ([name isEqualToString:@"systemOrange"]) return NSColor.systemOrangeColor;
	if ([name isEqualToString:@"systemPurple"]) return NSColor.systemPurpleColor;
	if ([name isEqualToString:@"systemPink"])   return NSColor.systemPinkColor;
	if ([name isEqualToString:@"systemTeal"])   return NSColor.systemTealColor;
	if ([name isEqualToString:@"systemBrown"])  return NSColor.systemBrownColor;
	if ([name isEqualToString:@"systemIndigo"]) return NSColor.systemIndigoColor;
	if ([name isEqualToString:@"systemMint"])   return NSColor.systemMintColor;
	if ([name isEqualToString:@"systemCyan"])   return NSColor.systemCyanColor;
	if ([name isEqualToString:@"red"])    return NSColor.systemRedColor;
	if ([name isEqualToString:@"green"])  return NSColor.systemGreenColor;
	if ([name isEqualToString:@"blue"])   return NSColor.systemBlueColor;
	if ([name isEqualToString:@"yellow"]) return NSColor.systemYellowColor;
	if ([name isEqualToString:@"black"])  return NSColor.blackColor;
	if ([name isEqualToString:@"secondary"]) return NSColor.secondaryLabelColor;
	if ([name isEqualToString:@"tertiary"])  return NSColor.tertiaryLabelColor;
	if ([name isEqualToString:@"accent"])    return NSColor.controlAccentColor;
	if ([name isEqualToString:@"white"])     return NSColor.whiteColor;
	if ([name isEqualToString:@"separator"]) return NSColor.separatorColor;
	if ([name isEqualToString:@"quaternaryLabel"]) return NSColor.quaternaryLabelColor;
	if ([name isEqualToString:@"background"])        return NSColor.windowBackgroundColor;
	if ([name isEqualToString:@"windowBackground"])  return NSColor.windowBackgroundColor;
	if ([name isEqualToString:@"controlBackground"]) return NSColor.controlBackgroundColor;
	if ([name isEqualToString:@"secondaryBackground"]) return NSColor.controlBackgroundColor;
	if ([name isEqualToString:@"textBackground"])    return NSColor.textBackgroundColor;
	if ([name isEqualToString:@"underPageBackground"]) return NSColor.underPageBackgroundColor;
	if ([name isEqualToString:@"gridColor"])         return NSColor.gridColor;
	return NSColor.labelColor;
}

@interface LuaPushButton : NSButton
@property (nonatomic, copy) NSString *pointerStyle;
@property (nonatomic, copy) NSString *shareURL;
@end

@implementation LuaPushButton {
	BOOL _usesLinkPointer;
	NSTrackingArea *_pointerTrackingArea;
}

- (void)setShareURL:(NSString *)address {
	_shareURL = [address copy];
	self.target = self;
	self.action = @selector(showSharePicker:);
}

- (void)showSharePicker:(id)sender {
	NSURL *url = [NSURL URLWithString:self.shareURL];
	if (!url) return;
	NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:@[url]];
	[picker showRelativeToRect:self.bounds ofView:self preferredEdge:NSRectEdgeMinY];
}

- (NSString *)pointerStyle {
	return _usesLinkPointer ? @"link" : @"default";
}

- (void)setPointerStyle:(NSString *)style {
	BOOL wantsLink = [style isEqualToString:@"link"];
	if (wantsLink == _usesLinkPointer) return;
	_usesLinkPointer = wantsLink;
	[self updateTrackingAreas];
}

- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	// A nonclipping button's visible rect can extend into the gaps between cards.
	NSRect rect = _usesLinkPointer ? NSIntersectionRect(self.bounds, self.visibleRect) : NSZeroRect;
	if (_pointerTrackingArea && NSEqualRects(_pointerTrackingArea.rect, rect)) return;
	if (_pointerTrackingArea) {
		[self removeTrackingArea:_pointerTrackingArea];
		_pointerTrackingArea = nil;
	}
	if (NSIsEmptyRect(rect)) return;
	_pointerTrackingArea = [[NSTrackingArea alloc] initWithRect:rect
		options:NSTrackingCursorUpdate | NSTrackingActiveInKeyWindow owner:self userInfo:nil];
	[self addTrackingArea:_pointerTrackingArea];
}

- (void)cursorUpdate:(NSEvent *)event {
	if (_pointerTrackingArea && self.enabled) {
		[NSCursor.pointingHandCursor set];
	} else {
		[super cursorUpdate:event];
	}
}

@end

@interface LuaActionButton : LuaPushButton
@property (nonatomic, strong) NSBox *backgroundView;
@property (nonatomic, strong) NSImageView *symbolView;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *subtitleLabel;
@property (nonatomic, strong) NSTextField *detailLabel;
@property (nonatomic) NSInteger presentationStyle;
@property (nonatomic) BOOL hovering;
@property (nonatomic, strong) NSTrackingArea *hoverTrackingArea;
@end

@implementation LuaActionButton

- (instancetype)initWithTitle:(NSString *)title
					 subtitle:(NSString *)subtitle
					   symbol:(NSString *)symbol
						detail:(NSString *)detail
						 style:(NSString *)style
{
	self = [super initWithFrame:NSZeroRect];
	if (!self) return nil;

	_presentationStyle = lookupNameValue(style ?: @"plain",
		ActionButtonStyleMap, LuaActionButtonStylePlain);
	self.title = @"";
	self.bordered = NO;
	self.focusRingType = NSFocusRingTypeDefault;

	// NSBox resolves dynamic system fill colors in its effective appearance.
	// Keeping it behind the content avoids caching an NSColor as a stale CGColor
	// when a window switches between Aqua and Dark Aqua.
	_backgroundView = [[NSBox alloc] initWithFrame:NSZeroRect];
	_backgroundView.boxType = NSBoxCustom;
	_backgroundView.borderWidth = 0;
	_backgroundView.titlePosition = NSNoTitle;
	_backgroundView.cornerRadius = kActionBtnCornerRadius;
	_backgroundView.contentViewMargins = NSZeroSize;

	_symbolView = [[NSImageView alloc] initWithFrame:NSZeroRect];
	if (symbol.length > 0) {
		NSImageSymbolConfiguration *configuration =
			[NSImageSymbolConfiguration configurationWithPointSize:
				_presentationStyle == LuaActionButtonStyleRow
					? kActionBtnSymbolSizeRow : kActionBtnSymbolSize
												 weight:NSFontWeightMedium];
		NSImage *image = [NSImage imageWithSystemSymbolName:symbol
			accessibilityDescription:title];
		_symbolView.image = [image imageWithSymbolConfiguration:configuration];
		_symbolView.imageScaling = NSImageScaleProportionallyDown;
	}

	_titleLabel = [NSTextField labelWithString:title ?: @""];
	_titleLabel.font = [NSFont systemFontOfSize:kActionBtnTitleFontSize weight:
		_presentationStyle == LuaActionButtonStylePrimary
			? NSFontWeightSemibold : NSFontWeightRegular];
	BOOL wrapsTitle = _presentationStyle != LuaActionButtonStyleRow
		&& _presentationStyle != LuaActionButtonStyleLink;
	_titleLabel.lineBreakMode = wrapsTitle
		? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
	_titleLabel.maximumNumberOfLines = wrapsTitle ? kActionBtnTitleMaxLines : 1;
	_titleLabel.cell.wraps = wrapsTitle;

	_subtitleLabel = [NSTextField labelWithString:subtitle ?: @""];
	_subtitleLabel.font = [NSFont systemFontOfSize:kActionBtnSubtitleFontSize
										   weight:NSFontWeightRegular];
	_subtitleLabel.lineBreakMode = _presentationStyle == LuaActionButtonStyleRow
		? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
	_subtitleLabel.maximumNumberOfLines = 1;

	_detailLabel = [NSTextField labelWithString:detail ?: @""];
	_detailLabel.font = [NSFont systemFontOfSize:kActionBtnDetailFontSize
										 weight:NSFontWeightRegular];
	_detailLabel.alignment = NSTextAlignmentRight;
	_detailLabel.lineBreakMode = NSLineBreakByClipping;

	[self addSubview:_backgroundView];
	[self addSubview:_symbolView];
	[self addSubview:_titleLabel];
	[self addSubview:_subtitleLabel];
	[self addSubview:_detailLabel];
	self.accessibilityLabel = title;
	self.accessibilityHelp = subtitle;
	[self updatePresentation];
	return self;
}

- (NSView *)hitTest:(NSPoint)point {
	return NSPointInRect(point, self.bounds) ? self : nil;
}

- (NSSize)intrinsicContentSize {
	CGFloat height;
	switch (_presentationStyle) {
		case LuaActionButtonStylePrimary: height = kActionBtnHeightPrimary; break;
		case LuaActionButtonStyleRow:     height = kActionBtnHeightRow;     break;
		case LuaActionButtonStyleLink:    height = kActionBtnHeightLink;    break;
		default:                          height = kActionBtnHeightPlain;   break;
	}
	return NSMakeSize(kActionBtnWidth, height);
}

- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_hoverTrackingArea) [self removeTrackingArea:_hoverTrackingArea];
	_hoverTrackingArea = [[NSTrackingArea alloc]
		initWithRect:self.bounds
			options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
			  owner:self
		   userInfo:nil];
	[self addTrackingArea:_hoverTrackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
	_hovering = YES;
	[self updatePresentation];
}

- (void)mouseExited:(NSEvent *)event {
	_hovering = NO;
	[self updatePresentation];
}

- (void)viewDidChangeEffectiveAppearance {
	[super viewDidChangeEffectiveAppearance];
	[self updatePresentation];
}

- (void)updatePresentation {
	BOOL primary = _presentationStyle == LuaActionButtonStylePrimary;
	BOOL link = _presentationStyle == LuaActionButtonStyleLink;
	_backgroundView.cornerRadius = primary || !link ? kActionBtnCornerRadius : 0;

	NSColor *background = NSColor.clearColor;
	if (primary) {
		background = _hovering
			? [NSColor.controlAccentColor colorWithAlphaComponent:kActionBtnHoverPrimary]
			: NSColor.controlAccentColor;
	} else if (_hovering) {
		background = [NSColor.labelColor colorWithAlphaComponent:kActionBtnHoverSecondary];
	}
	_backgroundView.fillColor = background;

	_titleLabel.textColor = primary ? NSColor.whiteColor
		: (link ? NSColor.controlAccentColor : NSColor.labelColor);
	_subtitleLabel.textColor = primary
		? [NSColor.whiteColor colorWithAlphaComponent:kActionBtnSubtitleAlpha]
		: NSColor.secondaryLabelColor;
	_detailLabel.textColor = NSColor.tertiaryLabelColor;
	_symbolView.contentTintColor = primary ? NSColor.whiteColor
		: (_presentationStyle == LuaActionButtonStyleRow
			? NSColor.secondaryLabelColor : NSColor.controlAccentColor);
}

- (void)layout {
	[super layout];
	CGFloat width = self.bounds.size.width;
	CGFloat height = self.bounds.size.height;
	_backgroundView.frame = self.bounds;
	BOOL link = _presentationStyle == LuaActionButtonStyleLink;
	BOOL hasSymbol = _symbolView.image != nil;
	BOOL hasSubtitle = _subtitleLabel.stringValue.length > 0;
	BOOL hasDetail = _detailLabel.stringValue.length > 0;
	CGFloat inset = link ? kActionBtnInsetLink
		: (_presentationStyle == LuaActionButtonStyleRow
			? kActionBtnInsetRow : kActionBtnInsetPlain);
	CGFloat iconWidth = hasSymbol
		? (_presentationStyle == LuaActionButtonStyleRow
			? kActionBtnIconWidthRow : kActionBtnIconWidth) : 0;
	CGFloat iconGap = hasSymbol ? kActionBtnIconGap : 0;
	CGFloat detailWidth = hasDetail ? kActionBtnDetailWidth : 0;
	CGFloat textX = inset + iconWidth + iconGap;
	CGFloat textWidth = MAX(0, width - textX - inset - detailWidth
		- (hasDetail ? kActionBtnDetailGap : 0));
	if (_presentationStyle == LuaActionButtonStylePrimary
		|| _presentationStyle == LuaActionButtonStylePlain) {
		textWidth = MAX(0, textWidth - kActionBtnTextExtraInset);
	}
	CGFloat titleHeight = ceil(_titleLabel.intrinsicContentSize.height);
	BOOL wrapsTitle = _presentationStyle != LuaActionButtonStyleRow
		&& _presentationStyle != LuaActionButtonStyleLink;
	if (wrapsTitle) {
		CGFloat naturalTitleWidth = [_titleLabel.stringValue sizeWithAttributes:
			@{NSFontAttributeName: _titleLabel.font}].width;
		if (naturalTitleWidth > textWidth) {
			titleHeight *= kActionBtnTitleMaxLines;
		}
	}
	CGFloat subtitleHeight = hasSubtitle
		? ceil(_subtitleLabel.intrinsicContentSize.height) : 0;
	CGFloat textGap = hasSubtitle ? kActionBtnTitleSubtitleGap : 0;
	CGFloat blockHeight = titleHeight + textGap + subtitleHeight;
	CGFloat blockBottom = floor((height - blockHeight) / 2);

	_symbolView.frame = NSMakeRect(
		inset, floor((height - iconWidth) / 2), iconWidth, iconWidth);
	_titleLabel.frame = NSMakeRect(
		textX, blockBottom, textWidth, titleHeight);
	_subtitleLabel.frame = NSMakeRect(
		textX, blockBottom + titleHeight + textGap, textWidth, subtitleHeight);
	_detailLabel.frame = NSMakeRect(
		MAX(textX, width - inset - detailWidth),
		floor((height - kActionBtnDetailHeight) / 2),
		detailWidth, kActionBtnDetailHeight);
}

@end
