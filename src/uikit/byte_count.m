@interface LuaByteCountAnimation : NSObject
@property (nonatomic, weak) UILabel *label;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) lua_Integer fromBytes;
@property (nonatomic) lua_Integer toBytes;
@property (nonatomic) lua_Integer displayedBytes;
@property (nonatomic) CFTimeInterval startTime;
@property (nonatomic) CFTimeInterval duration;
@property (nonatomic, copy) NSString *prefix;
@property (nonatomic, copy) NSString *suffix;
@property (nonatomic, copy) NSString *emptyText;
- (void)tick:(CADisplayLink *)link;
@end

@implementation LuaByteCountAnimation
- (void)stop {
	[self.link invalidate];
	self.link = nil;
}

- (void)display:(lua_Integer)bytes {
	self.displayedBytes = bytes;
	NSString *text = !bytes && self.emptyText ? self.emptyText :
		[NSString stringWithFormat:@"%@%@%@", self.prefix, lua_objc_file_size_string(bytes), self.suffix];
	if (![self.label.text isEqualToString:text]) self.label.text = text;
}

- (void)tick:(CADisplayLink *)link {
	double t = (CACurrentMediaTime() - self.startTime) / self.duration;
	if (t >= 1 || !layer_motion_allowed(self.label) || self.label.alpha == 0) {
		[self stop];
		[self display:self.toBytes];
		return;
	}
	double eased = 1 - pow(1 - t, 3);
	[self display:self.fromBytes + (lua_Integer)((double)(self.toBytes - self.fromBytes) * eased)];
}
@end

static const void *LuaByteCountAnimationKey = &LuaByteCountAnimationKey;

static int bridge_animate_byte_count(lua_State *L) {
	UILabel *label = lua_objc_check_object(L, 1, UILabel.class, "Label");
	lua_Integer target = luaL_checkinteger(L, 2);
	const char *prefixBytes = luaL_optstring(L, 3, "");
	const char *suffixBytes = luaL_optstring(L, 4, "");
	double duration = luaL_checknumber(L, 5);
	luaL_argcheck(L, target >= 0, 2, "expected a nonnegative byte count");
	luaL_argcheck(L, isfinite(duration) && duration > 0, 5, "expected a positive duration");
	NSString *prefix = [NSString stringWithUTF8String:prefixBytes];
	NSString *suffix = [NSString stringWithUTF8String:suffixBytes];
	luaL_argcheck(L, prefix && suffix, 3, "expected UTF-8 prefix and suffix");

	LuaByteCountAnimation *animation = objc_getAssociatedObject(label, LuaByteCountAnimationKey);
	if (!animation) {
		animation = [LuaByteCountAnimation new];
		animation.label = label;
		objc_setAssociatedObject(label, LuaByteCountAnimationKey, animation, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	// The template owns the localized placeholder. Keep it until the first
	// positive sample so the final total never flashes before the count starts.
	if (!target) animation.emptyText = label.text;
	animation.prefix = prefix;
	animation.suffix = suffix;
	if (animation.link && animation.toBytes == target) {
		[animation display:animation.displayedBytes];
		return 0;
	}
	[animation stop];
	animation.toBytes = target;
	if (animation.displayedBytes >= target || !layer_motion_allowed(label)) {
		[animation display:target];
		return 0;
	}
	animation.fromBytes = animation.displayedBytes;
	animation.startTime = CACurrentMediaTime();
	animation.duration = duration;
	[animation display:animation.fromBytes];
	CADisplayLink *link = [CADisplayLink displayLinkWithTarget:animation selector:@selector(tick:)];
	link.preferredFrameRateRange = CAFrameRateRangeMake(15, 30, 30);
	animation.link = link;
	[link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	return 0;
}
