// Text and Unicode stickers are rendered once, then blended into the filtered
// preview and exported frames by the same compositor.
@interface LuaVideoOverlay : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic) CGPoint center;
@property(nonatomic) CGFloat size;
@property(nonatomic) BOOL sticker;
@end

@implementation LuaVideoOverlay
@end

static CGFloat video_overlay_number(lua_State *L, int index, const char *key, CGFloat fallback) {
	lua_getfield(L, index, key);
	CGFloat value = lua_isnil(L, -1) ? fallback : luaL_checknumber(L, -1);
	lua_pop(L, 1);
	luaL_argcheck(L, isfinite(value), 7, "overlay geometry must be finite");
	return value;
}

static NSArray<LuaVideoOverlay *> *video_read_overlays(lua_State *L) {
	if (lua_isnoneornil(L, 7)) return @[];
	luaL_checktype(L, 7, LUA_TTABLE);
	lua_Integer count = luaL_len(L, 7);
	luaL_argcheck(L, count <= 32, 7, "expected no more than 32 overlays");
	NSMutableArray<LuaVideoOverlay *> *overlays = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
	for (lua_Integer i = 1; i <= count; i++) {
		lua_rawgeti(L, 7, i);
		int index = lua_gettop(L);
		luaL_checktype(L, index, LUA_TTABLE);
		lua_getfield(L, index, "kind");
		const char *kind = luaL_checkstring(L, -1);
		BOOL sticker = strcmp(kind, "sticker") == 0;
		luaL_argcheck(L, sticker || strcmp(kind, "text") == 0, 7, "expected a text or sticker overlay");
		lua_pop(L, 1);

		lua_getfield(L, index, "text");
		size_t length;
		const char *bytes = luaL_checklstring(L, -1, &length);
		luaL_argcheck(L, length <= 2048, 7, "overlay text is too long");
		NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
		luaL_argcheck(L, text != nil, 7, "overlay text must be valid UTF-8");
		lua_pop(L, 1);

		CGFloat x = video_overlay_number(L, index, "x", 0.5);
		CGFloat y = video_overlay_number(L, index, "y", 0.5);
		CGFloat size = video_overlay_number(L, index, "size", sticker ? 0.16 : 0.085);
		lua_pop(L, 1);
		luaL_argcheck(L, x >= 0 && x <= 1 && y >= 0 && y <= 1 && size > 0 && size <= 1,
			7, "expected normalized overlay coordinates and size");
		if (![[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length]) continue;

		LuaVideoOverlay *overlay = [LuaVideoOverlay new];
		overlay.text = text;
		overlay.center = CGPointMake(x, y);
		overlay.size = size;
		overlay.sticker = sticker;
		[overlays addObject:overlay];
	}
	return [overlays copy];
}

static void video_draw_overlay(LuaVideoOverlay *overlay, CGSize canvas) {
	CGFloat shortEdge = MIN(canvas.width, canvas.height);
	CGFloat pointSize = shortEdge * overlay.size;
	NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
	paragraph.alignment = NSTextAlignmentCenter;
	paragraph.lineBreakMode = NSLineBreakByWordWrapping;
	NSShadow *shadow = [NSShadow new];
	shadow.shadowColor = [UIColor.blackColor colorWithAlphaComponent:0.72];
	shadow.shadowBlurRadius = MAX(1, pointSize * 0.055);
	shadow.shadowOffset = CGSizeMake(0, MAX(1, pointSize * 0.035));
	NSMutableDictionary *style = [@{
		NSForegroundColorAttributeName: UIColor.whiteColor,
		NSParagraphStyleAttributeName: paragraph,
		NSShadowAttributeName: shadow,
	} mutableCopy];
	NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading;
	CGFloat width = floor(canvas.width * 0.86);
	CGFloat maxHeight = floor(canvas.height * 0.7);
	CGRect bounds = CGRectZero;
	for (NSUInteger pass = 0; pass < 8; pass++) {
		style[NSFontAttributeName] = [UIFont systemFontOfSize:pointSize
			weight:overlay.sticker ? UIFontWeightRegular : UIFontWeightHeavy];
		bounds = [overlay.text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
			options:options attributes:style context:nil];
		if (bounds.size.height <= maxHeight) break;
		pointSize *= MIN(0.9, maxHeight / bounds.size.height);
	}
	CGFloat height = ceil(bounds.size.height) + 2;
	CGRect rect = CGRectMake(round(overlay.center.x * canvas.width - width / 2),
		round(overlay.center.y * canvas.height - height / 2), width, height);
	if (!overlay.sticker) {
		// Paint the outline below a separate fill. A combined CoreText stroke
		// outlines overlapping glyph contours as well as the outside silhouette.
		NSMutableDictionary *outline = [style mutableCopy];
		outline[NSForegroundColorAttributeName] = UIColor.blackColor;
		outline[NSStrokeColorAttributeName] = UIColor.blackColor;
		outline[NSStrokeWidthAttributeName] = @(-5);
		[overlay.text drawWithRect:rect options:options attributes:outline context:nil];
		[style removeObjectForKey:NSShadowAttributeName];
	}
	[overlay.text drawWithRect:rect options:options attributes:style context:nil];
}

static CIImage *video_overlay_image(NSArray<LuaVideoOverlay *> *overlays, CGSize canvas) {
	if (!overlays.count) return nil;
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
	format.scale = 1;
	format.opaque = NO;
	format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:format];
	UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		for (LuaVideoOverlay *overlay in overlays) video_draw_overlay(overlay, canvas);
	}];
	return image.CGImage ? [CIImage imageWithCGImage:image.CGImage] : nil;
}
