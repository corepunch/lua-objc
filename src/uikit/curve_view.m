static UIColor *lua_objc_uikit_system_color(const char *name);
#pragma mark - Curve (a series drawn as one line, scaled to its frame)

/* Shared by `Curve` and the curve cells of a List. The path follows the
 * bounds, so rotation and split view resizing redraw it. */
@interface LuaCurveView : UIView
@property(nonatomic, copy) NSArray *values;
@property(nonatomic, copy) NSString *stroke;
@property(nonatomic) CGFloat lineWidth;
@property(nonatomic) CGFloat chartPadding;
@end

@implementation LuaCurveView
+ (Class)layerClass { return CAShapeLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		_lineWidth = kCurveLineWidth;
		_stroke = @"accent";
		self.opaque = NO;
		self.userInteractionEnabled = NO;
		[self registerForTraitChanges:@[UITraitUserInterfaceStyle.class] withAction:@selector(setNeedsLayout)];
	}
	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CAShapeLayer *layer = (CAShapeLayer *)self.layer;
	CGFloat inset = self.chartPadding + self.lineWidth / 2;
	CGRect area = CGRectInset(self.bounds, inset, inset);
	UIBezierPath *path = nil;
	if (self.values.count >= 2 && !CGRectIsNull(area) && !CGRectIsEmpty(area)) {
		double minimum = [self.values.firstObject doubleValue], maximum = minimum;
		for (id value in self.values) {
			minimum = MIN(minimum, [value doubleValue]);
			maximum = MAX(maximum, [value doubleValue]);
		}
		double range = maximum > minimum ? maximum - minimum : 1;
		path = [UIBezierPath bezierPath];
		for (NSUInteger index = 0; index < self.values.count; index++) {
			CGPoint point = CGPointMake(
				CGRectGetMinX(area) + area.size.width * index / (self.values.count - 1),
				CGRectGetMaxY(area) - area.size.height * ([self.values[index] doubleValue] - minimum) / range);
			if (index == 0) [path moveToPoint:point];
			else [path addLineToPoint:point];
		}
	}
	UIColor *color = [lua_objc_uikit_system_color(self.stroke.UTF8String)
		resolvedColorWithTraitCollection:self.traitCollection];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	layer.path = path.CGPath;
	layer.strokeColor = color.CGColor;
	layer.fillColor = nil;
	layer.lineWidth = self.lineWidth;
	layer.lineJoin = kCALineJoinRound;
	layer.lineCap = kCALineCapRound;
	[CATransaction commit];
}

- (void)setValues:(NSArray *)values { _values = [values copy]; [self setNeedsLayout]; }
- (void)setStroke:(NSString *)stroke { _stroke = [stroke copy]; [self setNeedsLayout]; }
- (void)setLineWidth:(CGFloat)width { _lineWidth = width; [self setNeedsLayout]; }
- (void)setChartPadding:(CGFloat)padding { _chartPadding = padding; [self setNeedsLayout]; }
@end

static int bridge_curve(lua_State *L) {
	id values = lua_to_objc_value(L, 1);
	LuaCurveView *view = [[LuaCurveView alloc] initWithFrame:
		CGRectMake(0, 0, luaL_checknumber(L, 2), luaL_checknumber(L, 3))];
	view.values = [values isKindOfClass:NSArray.class] ? values : @[];
	push_objc(L, view, "uiview");
	return 1;
}
