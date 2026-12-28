#pragma mark - Explicit Core Animation effects

static BOOL layer_motion_allowed(UIView *view) {
	return view.window && !view.hidden && !UIAccessibilityIsReduceMotionEnabled()
		&& UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

static NSString *animation_path(lua_State *L, int index) {
	static const char *const names[] = {"translationX", "translationY", "rotation", "scale", "opacity", NULL};
	return @[@"transform.translation.x", @"transform.translation.y", @"transform.rotation",
		@"transform.scale", @"opacity"][luaL_checkoption(L, index, NULL, names)];
}

static CAMediaTimingFunction *animation_curve(lua_State *L, int index) {
	static const char *const names[] = {"linear", "easeIn", "easeOut", "easeInOut", NULL};
	NSString *name = @[kCAMediaTimingFunctionLinear, kCAMediaTimingFunctionEaseIn,
		kCAMediaTimingFunctionEaseOut, kCAMediaTimingFunctionEaseInEaseOut][luaL_checkoption(L, index, "easeInOut", names)];
	return [CAMediaTimingFunction functionWithName:name];
}

static double animation_number(lua_State *L, int index, double minimum) {
	double value = luaL_checknumber(L, index);
	luaL_argcheck(L, isfinite(value) && value >= minimum, index, "invalid animation parameter");
	return value;
}

// A one-shot animates the presentation layer back to the view's actual state.
// Never leave an animation installed with a stale fill value after completion.
static int bridge_animate_layer(lua_State *L) {
	UIView *view = check_view(L, 1);
	NSString *path = animation_path(L, 2);
	double from = animation_number(L, 3, -DBL_MAX);
	double duration = animation_number(L, 4, DBL_MIN);
	double delay = animation_number(L, 5, 0);
	CAMediaTimingFunction *curve = animation_curve(L, 6);
	double damping = animation_number(L, 7, 0);
	if (!layer_motion_allowed(view)) return 0;
	CALayer *layer = view.layer;
	CABasicAnimation *effect;
	if (damping > 0) {
		CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:path];
		spring.damping = 2 * damping * sqrt(spring.stiffness * spring.mass);
		spring.duration = spring.settlingDuration;
		spring.speed = spring.duration / duration;
		effect = spring;
	} else {
		effect = [CABasicAnimation animationWithKeyPath:path];
		effect.duration = duration;
		effect.timingFunction = curve;
	}
	effect.fromValue = @(from);
	effect.toValue = [layer valueForKeyPath:path];
	effect.beginTime = [layer convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
	effect.fillMode = kCAFillModeBackwards;
	[layer addAnimation:effect forKey:[@"lua.appear." stringByAppendingString:path]];
	return 0;
}

// A repeat belongs to one stack. Window and accessibility changes never
// require a Lua tick or a traversal of the other views on the page.
@interface LuaAnimatedLayer : LuaLayoutView
@property(nonatomic, strong) CABasicAnimation *cycle;
@property(nonatomic) CGFloat endValue;
@property(nonatomic) BOOL addsParentWidth;
@property(nonatomic) BOOL hidesWhenStopped;
@property(nonatomic) BOOL running;
@property(nonatomic) CFTimeInterval settleDuration;
@end

@implementation LuaAnimatedLayer
- (void)refreshAnimation {
	BOOL active = self.running && layer_motion_allowed(self);
	CGFloat width = self.addsParentWidth ? self.superview.bounds.size.width : 0;
	if (!active || (self.addsParentWidth && width <= 0)) {
		[self suspendAnimation];
		return;
	}
	if (self.hidesWhenStopped) self.alpha = 1;
	NSNumber *end = @(self.endValue + width);
	if ([self.cycle.toValue isEqual:end] && [self.layer animationForKey:@"lua.cycle"]) return;
	self.cycle.toValue = end;
	[self.layer removeAnimationForKey:@"lua.settle"];
	[self.layer addAnimation:self.cycle forKey:@"lua.cycle"];
}
- (void)setRunning:(BOOL)value {
	if (_running == value) return;
	_running = value;
	CALayer *layer = self.layer;
	NSNumber *start = nil;
	if (!value && self.settleDuration > 0 && layer_motion_allowed(self) && [layer animationForKey:@"lua.cycle"])
		start = [layer.presentationLayer valueForKeyPath:self.cycle.keyPath];
	[self refreshAnimation];
	if (start) {
		CABasicAnimation *settle = [CABasicAnimation animationWithKeyPath:self.cycle.keyPath];
		settle.fromValue = start;
		settle.toValue = [layer valueForKeyPath:self.cycle.keyPath];
		settle.duration = self.settleDuration;
		settle.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
		[layer addAnimation:settle forKey:@"lua.settle"];
	}
}
- (void)suspendAnimation {
	if (self.hidesWhenStopped) self.alpha = 0;
	[self.layer removeAnimationForKey:@"lua.cycle"];
	[self.layer removeAnimationForKey:@"lua.settle"];
}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	NSNotificationCenter *events = NSNotificationCenter.defaultCenter;
	[events removeObserver:self name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
	[events removeObserver:self name:UIApplicationWillResignActiveNotification object:nil];
	[events removeObserver:self name:UIApplicationDidBecomeActiveNotification object:nil];
	if (self.window) {
		[events addObserver:self selector:@selector(motionChanged:) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
		[events addObserver:self selector:@selector(motionChanged:) name:UIApplicationWillResignActiveNotification object:nil];
		[events addObserver:self selector:@selector(motionChanged:) name:UIApplicationDidBecomeActiveNotification object:nil];
	}
	[self refreshAnimation];
}
- (void)motionChanged:(NSNotification *)event {
	if ([event.name isEqualToString:UIApplicationWillResignActiveNotification]) [self suspendAnimation];
	else [self refreshAnimation];
}
- (void)setHidden:(BOOL)hidden {
	[super setHidden:hidden];
	[self refreshAnimation];
}
- (void)layoutSubviews {
	[super layoutSubviews];
	if (self.addsParentWidth && self.running) [self refreshAnimation];
}
@end

static int bridge_animated_layer(lua_State *L) {
	CABasicAnimation *effect = [CABasicAnimation animationWithKeyPath:animation_path(L, 1)];
	effect.fromValue = @(animation_number(L, 2, -DBL_MAX));
	CGFloat endValue = animation_number(L, 3, -DBL_MAX);
	effect.duration = animation_number(L, 4, DBL_MIN);
	effect.timingFunction = animation_curve(L, 5);
	effect.autoreverses = lua_toboolean(L, 6);
	effect.repeatCount = HUGE_VALF;
	LuaAnimatedLayer *view = [[LuaAnimatedLayer alloc] initWithFrame:CGRectZero];
	objc_setAssociatedObject(view, &kAxisKey, @"zstack", OBJC_ASSOCIATION_RETAIN);
	view.cycle = effect;
	view.endValue = endValue;
	view.addsParentWidth = lua_toboolean(L, 7);
	view.settleDuration = animation_number(L, 8, 0);
	view.hidesWhenStopped = lua_toboolean(L, 11);
	view.running = lua_toboolean(L, 9);
	CGFloat angle = animation_number(L, 10, -DBL_MAX);
	if (angle) view.layer.sublayerTransform = CATransform3DMakeRotation(angle, 0, 0, 1);
	push_objc(L, view, "uiview");
	return 1;
}

// A single stroked path keeps a bar or ring at its requested thickness.
// Only strokeEnd changes when a new measurement arrives.
@interface LuaStrokeProgress : UIView
@property(nonatomic) CGFloat progress;
@property(nonatomic) CGFloat thickness;
@property(nonatomic) BOOL circular;
@property(nonatomic) NSTimeInterval duration;
@end

@implementation LuaStrokeProgress
+ (Class)layerClass { return CAShapeLayer.class; }
- (void)layoutSubviews {
	[super layoutSubviews];
	CAShapeLayer *shape = (CAShapeLayer *)self.layer;
	CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
	CGPoint center = CGPointMake(w / 2, h / 2);
	UIBezierPath *path;
	if (self.circular) {
		path = [UIBezierPath bezierPathWithArcCenter:center radius:MAX(0, (MIN(w, h) - self.thickness) / 2)
			startAngle:-M_PI_2 endAngle:3 * M_PI_2 clockwise:YES];
	} else {
		path = [UIBezierPath bezierPath];
		[path moveToPoint:CGPointMake(self.thickness / 2, center.y)];
		[path addLineToPoint:CGPointMake(MAX(self.thickness / 2, w - self.thickness / 2), center.y)];
	}
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	shape.path = path.CGPath;
	shape.fillColor = nil;
	shape.lineWidth = self.thickness;
	shape.lineCap = kCALineCapRound;
	shape.strokeColor = self.tintColor.CGColor;
	[CATransaction commit];
}
- (void)tintColorDidChange {
	[super tintColorDidChange];
	[self setNeedsLayout];
}
- (void)setProgress:(CGFloat)value {
	CAShapeLayer *shape = (CAShapeLayer *)self.layer;
	_progress = MIN(1, MAX(0, value));
	CGFloat current = shape.presentationLayer ? shape.presentationLayer.strokeEnd : shape.strokeEnd;
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	shape.strokeEnd = _progress;
	[CATransaction commit];
	[shape removeAnimationForKey:@"lua.progress"];
	if (self.duration <= 0 || !layer_motion_allowed(self) || current == _progress) return;
	CABasicAnimation *effect = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
	effect.fromValue = @(current);
	effect.toValue = @(_progress);
	effect.duration = self.duration;
	effect.timingFunction = [CAMediaTimingFunction functionWithName:self.circular ?
		kCAMediaTimingFunctionLinear : kCAMediaTimingFunctionEaseInEaseOut];
	[shape addAnimation:effect forKey:@"lua.progress"];
}
@end

static int bridge_stroke_progress(lua_State *L) {
	LuaStrokeProgress *view = [LuaStrokeProgress new];
	view.circular = lua_toboolean(L, 2);
	view.thickness = animation_number(L, 3, DBL_MIN);
	view.duration = animation_number(L, 4, 0);
	view.progress = animation_number(L, 1, 0);
	view.userInteractionEnabled = NO;
	push_objc(L, view, "uiview");
	return 1;
}

static int bridge_cross_dissolve(lua_State *L) {
	UIView *view = check_view(L, 1);
	double duration = animation_number(L, 2, DBL_MIN);
	if (!layer_motion_allowed(view)) return 0;
	CATransition *fade = [CATransition animation];
	fade.type = kCATransitionFade;
	fade.duration = duration;
	[view.layer addAnimation:fade forKey:@"lua.dissolve"];
	return 0;
}
