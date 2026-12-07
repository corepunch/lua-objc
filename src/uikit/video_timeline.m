#pragma mark - Video timeline controls

// Both timelines use the player's native clock. AVPlayer delivers updates
// during playback and seeks; the views never poll.
@interface LuaVideoTimeView : UIView
@property(nonatomic, strong) AVPlayer *player;
@property(nonatomic, readonly) double time;
- (void)timeChanged;
@end

@implementation LuaVideoTimeView {
	id _timeObserver;
	double _time;
}
- (void)stopObserving {
	if (_timeObserver) [_player removeTimeObserver:_timeObserver];
	_timeObserver = nil;
}
- (void)observe {
	if (!self.window || !_player || _timeObserver) return;
	__weak LuaVideoTimeView *weakSelf = self;
	_timeObserver = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 30)
		queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
			LuaVideoTimeView *view = weakSelf;
			double seconds = CMTimeGetSeconds(time);
			if (view && isfinite(seconds)) {
				view->_time = seconds;
				[view timeChanged];
			}
		}];
}
- (void)setPlayer:(AVPlayer *)player {
	if (_player == player) return;
	[self stopObserving];
	_player = player;
	double seconds = player ? CMTimeGetSeconds(player.currentTime) : 0;
	_time = isfinite(seconds) ? seconds : 0;
	[self timeChanged];
	[self observe];
}
- (double)time { return _time; }
- (void)timeChanged {}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	if (self.window) [self observe];
	else [self stopObserving];
}
- (void)dealloc { [self stopObserving]; }
@end

@interface LuaMovieTimeline : LuaVideoTimeView <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property(nonatomic, copy) NSArray<NSDictionary *> *segments;
@property(nonatomic, strong) LuaReg *change;
@property(nonatomic) CGFloat spacing;
@end

@implementation LuaMovieTimeline {
	UICollectionView *_clips;
	BOOL _moving;
	BOOL _scrubbing;
	AVPlayerItem *_scrubItem;
	CMTime _scrubTarget;
	NSUInteger _scrubSeekGeneration;
	CALayer *_line;
}
- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
		layout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
		layout.minimumLineSpacing = 0;
		layout.minimumInteritemSpacing = 0;
		_clips = [[UICollectionView alloc] initWithFrame:self.bounds collectionViewLayout:layout];
		_clips.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
		_clips.showsHorizontalScrollIndicator = NO;
		_clips.backgroundColor = UIColor.clearColor;
		[_clips registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"clip"];
		_clips.dataSource = self;
		_clips.delegate = self;
		[_clips addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(move:)]];
		[self addSubview:_clips];
		_line = [CALayer layer];
		_line.backgroundColor = UIColor.whiteColor.CGColor;
		_line.borderColor = UIColor.blackColor.CGColor;
		_line.borderWidth = kVideoCursorOutline;
		_line.zPosition = 1;
		[self.layer addSublayer:_line];
	}
	return self;
}
- (CGFloat)spacing {
	UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)_clips.collectionViewLayout;
	return layout.minimumLineSpacing;
}
- (void)setSpacing:(CGFloat)spacing {
	UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)_clips.collectionViewLayout;
	spacing = MAX(0, spacing);
	if (layout.minimumLineSpacing == spacing) return;
	// UIKit can use interitem spacing for the single horizontal row.
	layout.minimumLineSpacing = spacing;
	layout.minimumInteritemSpacing = spacing;
	[layout invalidateLayout];
	[self setNeedsLayout];
}
- (void)setSegments:(NSArray<NSDictionary *> *)segments {
	if ([_segments isEqual:segments]) return;
	_segments = [segments copy];
	[_clips reloadData];
	[self setNeedsLayout];
}
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section {
	return self.segments.count;
}
- (CGSize)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
	return CGSizeMake([self.segments[path.item][@"width"] doubleValue], view.bounds.size.height);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
	UICollectionViewCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"clip" forIndexPath:path];
	NSDictionary *row = self.segments[path.item];
	UIImage *thumbnail = row[@"thumbnail"] ? [UIImage imageWithContentsOfFile:row[@"thumbnail"]] : nil;
	UIImageView *image = [[UIImageView alloc] initWithImage:thumbnail ?: [UIImage systemImageNamed:@"film"]];
	image.contentMode = thumbnail ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
	cell.backgroundView = image;
	cell.clipsToBounds = YES;
	cell.layer.cornerRadius = kVideoTrimCorner;
	BOOL selected = [row[@"selected"] boolValue];
	cell.layer.borderWidth = selected ? kVideoTrimBorder : 0;
	cell.layer.borderColor = UIColor.systemYellowColor.CGColor;
	cell.isAccessibilityElement = YES;
	cell.accessibilityLabel = row[@"accessibilityLabel"];
	cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
	return cell;
}
- (void)notify:(NSInteger)index destination:(NSInteger)destination {
	lua_State *L = lua_reg_live_state(self.change);
	if (!L || !lua_reg_push(self.change)) return;
	lua_pushinteger(L, index + 1);
	if (destination == NSNotFound) lua_pushnil(L);
	else lua_pushinteger(L, destination + 1);
	lua_objc_pcall(L, 2, 0, "movie timeline");
}
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)path {
	_scrubItem = nil;
	[self notify:path.item destination:NSNotFound];
}
- (void)collectionView:(UICollectionView *)view moveItemAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
	NSMutableArray *rows = [self.segments mutableCopy];
	id row = rows[from.item];
	[rows removeObjectAtIndex:from.item];
	[rows insertObject:row atIndex:to.item];
	_segments = [rows copy];
	[self notify:from.item destination:to.item];
}
- (void)move:(UILongPressGestureRecognizer *)gesture {
	CGPoint point = [gesture locationInView:_clips];
	switch (gesture.state) {
		case UIGestureRecognizerStateBegan: {
			NSIndexPath *path = [_clips indexPathForItemAtPoint:point];
			_moving = path && [_clips beginInteractiveMovementForItemAtIndexPath:path];
			if (_moving) [self.player pause];
			break;
		}
		case UIGestureRecognizerStateChanged: [_clips updateInteractiveMovementTargetPosition:point]; break;
		case UIGestureRecognizerStateEnded: [_clips endInteractiveMovement]; _moving = NO; [self timeChanged]; break;
		default: [_clips cancelInteractiveMovement]; _moving = NO; [self timeChanged]; break;
	}
}
- (void)layoutSubviews {
	[super layoutSubviews];
	_clips.frame = self.bounds;
	// Both endpoints must be able to travel all the way to the fixed playhead.
	CGFloat center = CGRectGetMidX(self.bounds);
	UIEdgeInsets insets = UIEdgeInsetsMake(0, center, 0, center);
	if (!UIEdgeInsetsEqualToEdgeInsets(_clips.contentInset, insets)) _clips.contentInset = insets;
	[_clips layoutIfNeeded];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	_line.hidden = self.segments.count == 0;
	_line.frame = CGRectMake(center - kVideoCursorWidth / 2, 0, kVideoCursorWidth, CGRectGetHeight(self.bounds));
	[CATransaction commit];
	[self timeChanged];
}
// Use UIKit's actual cell frames in both directions. Thumbnail width limits
// mean each clip can have a different number of points per second.
// Positions in a gap clamp to the next clip's start at the shared cut time.
- (double)mapPosition:(double)value fromTime:(BOOL)fromTime {
	double start = 0;
	for (NSUInteger i = 0; i < self.segments.count; i++) {
		double duration = [self.segments[i][@"duration"] doubleValue];
		BOOL last = i + 1 == self.segments.count;
		if (!fromTime || value < start + duration || last) {
			NSIndexPath *path = [NSIndexPath indexPathForItem:i inSection:0];
			CGRect frame = [_clips.collectionViewLayout layoutAttributesForItemAtIndexPath:path].frame;
			double left = CGRectGetMinX(frame), width = CGRectGetWidth(frame);
			if (fromTime) {
				double fraction = duration > 0 ? (value - start) / duration : 0;
				return left + width * MIN(1, MAX(0, fraction));
			}
			if (value <= left + width || last) {
				double fraction = width > 0 ? (value - left) / width : 0;
				return start + duration * MIN(1, MAX(0, fraction));
			}
		}
		start += duration;
	}
	return 0;
}
- (void)timeChanged {
	if (CGRectIsEmpty(_clips.bounds) || _moving || _scrubbing) return;
	if (_scrubItem && _scrubItem == self.player.currentItem) return;
	CGFloat x = [self mapPosition:self.time fromTime:YES] - _clips.contentInset.left;
	[_clips setContentOffset:CGPointMake(x, 0) animated:NO];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
	_scrubbing = YES;
	[self.player pause];
}
- (void)seekToScrubTarget {
	CMTime target = _scrubTarget;
	AVPlayerItem *item = _scrubItem;
	NSUInteger generation = ++_scrubSeekGeneration;
	__weak LuaMovieTimeline *weakSelf = self;
	[self.player seekToTime:target toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero
		completionHandler:^(BOOL finished) {
			dispatch_async(dispatch_get_main_queue(), ^{
				LuaMovieTimeline *view = weakSelf;
				if (!view || view->_scrubSeekGeneration != generation || view->_scrubItem != item) return;
				if (finished && view.window && view.player.currentItem == item && CMTimeCompare(target, view->_scrubTarget) != 0) {
					[view seekToScrubTarget];
				} else {
					view->_scrubItem = nil;
				}
			});
		}];
}
- (void)seekUnderPlayhead {
	AVPlayerItem *item = self.player.currentItem;
	if (!_scrubbing || _moving || !item || self.segments.count == 0) return;
	double seconds = [self mapPosition:CGRectGetMidX(_clips.bounds) fromTime:NO];
	CMTime target = CMTimeMakeWithSeconds(seconds, 60000);
	// Let AVPlayer finish decoding the current seek before taking the latest target.
	_scrubTarget = target;
	if (_scrubItem == item || CMTimeCompare(self.player.currentTime, target) == 0) return;
	_scrubItem = item;
	[self seekToScrubTarget];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
	[self seekUnderPlayhead];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
	if (!decelerate) {
		[self seekUnderPlayhead];
		_scrubbing = NO;
	}
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
	[self seekUnderPlayhead];
	_scrubbing = NO;
}
- (void)dealloc { [_change dispose]; }
@end

typedef NS_ENUM(NSInteger, LuaTrimPart) { LuaTrimScrub, LuaTrimStart, LuaTrimEnd };
@class LuaClipTrimTimeline;
@interface LuaTrimAccessibilityElement : UIAccessibilityElement
@property(nonatomic, weak) LuaClipTrimTimeline *timeline;
@property(nonatomic) LuaTrimPart part;
@end

@interface LuaClipTrimTimeline : LuaVideoTimeView <UIGestureRecognizerDelegate>
@property(nonatomic, strong) LuaVideoFile *file;
@property(nonatomic) double trimStart;
@property(nonatomic) double trimEnd;
@property(nonatomic, strong) LuaReg *change;
@property(nonatomic, readonly) NSUInteger loadedFrameCount;
- (void)adjust:(LuaTrimPart)part direction:(NSInteger)direction;
@end

@implementation LuaTrimAccessibilityElement
- (void)accessibilityIncrement { [self.timeline adjust:self.part direction:1]; }
- (void)accessibilityDecrement { [self.timeline adjust:self.part direction:-1]; }
@end

@implementation LuaClipTrimTimeline {
	NSArray<UIImageView *> *_frames;
	NSArray<LuaTrimAccessibilityElement *> *_adjusters;
	AVAssetImageGenerator *_generator;
	CALayer *_selection, *_leftShade, *_rightShade, *_playhead;
	UIView *_startHandle, *_endHandle;
	LuaTrimPart _part;
	double _duration, _gestureStart, _gestureEnd, _seekPosition;
	CGFloat _dragOffset;
	UIPanGestureRecognizer *_pan;
	BOOL _dragging;
}

- (CALayer *)addLayerWithColor:(UIColor *)color {
	CALayer *layer = [CALayer layer];
	layer.backgroundColor = color.CGColor;
	[self.layer addSublayer:layer];
	return layer;
}
- (UIView *)handleWithSymbol:(NSString *)symbol {
	UIView *handle = [UIView new];
	handle.backgroundColor = UIColor.systemYellowColor;
	handle.layer.cornerRadius = kVideoTrimCorner;
	handle.userInteractionEnabled = NO;
	UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol
		withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:kVideoTrimHandleIcon weight:UIImageSymbolWeightBold]]];
	icon.tintColor = UIColor.blackColor;
	icon.contentMode = UIViewContentModeCenter;
	icon.frame = handle.bounds;
	icon.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[handle addSubview:icon];
	[self addSubview:handle];
	return handle;
}
- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (!self) return nil;
	NSMutableArray *frames = [NSMutableArray arrayWithCapacity:kVideoTrimFrameCount];
	for (NSUInteger index = 0; index < kVideoTrimFrameCount; index++) {
		UIImageView *image = [UIImageView new];
		image.backgroundColor = UIColor.secondarySystemBackgroundColor;
		image.clipsToBounds = YES;
		image.contentMode = UIViewContentModeScaleAspectFill;
		[self addSubview:image];
		[frames addObject:image];
	}
	_frames = frames;
	_leftShade = [self addLayerWithColor:[UIColor.blackColor colorWithAlphaComponent:0.55]];
	_rightShade = [self addLayerWithColor:[UIColor.blackColor colorWithAlphaComponent:0.55]];
	_selection = [self addLayerWithColor:UIColor.clearColor];
	_selection.borderColor = UIColor.systemYellowColor.CGColor;
	_selection.borderWidth = kVideoTrimBorder;
	_selection.cornerRadius = kVideoTrimCorner;
	_playhead = [self addLayerWithColor:UIColor.whiteColor];
	_playhead.borderColor = UIColor.blackColor.CGColor;
	_playhead.borderWidth = kVideoCursorOutline;
	_startHandle = [self handleWithSymbol:@"chevron.left"];
	_endHandle = [self handleWithSymbol:@"chevron.right"];
	_pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
	_pan.delegate = self;
	[self addGestureRecognizer:_pan];
	[self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)]];
	NSMutableArray *adjusters = [NSMutableArray arrayWithCapacity:3];
	NSArray *labels = @[video_localized(@"Playback position"), video_localized(@"Trim start"), video_localized(@"Trim end")];
	for (NSInteger part = LuaTrimScrub; part <= LuaTrimEnd; part++) {
		LuaTrimAccessibilityElement *adjuster = [[LuaTrimAccessibilityElement alloc] initWithAccessibilityContainer:self];
		adjuster.timeline = self;
		adjuster.part = part;
		adjuster.accessibilityLabel = labels[part];
		adjuster.accessibilityTraits = UIAccessibilityTraitAdjustable;
		[adjusters addObject:adjuster];
	}
	_adjusters = adjusters;
	self.accessibilityElements = @[_adjusters[LuaTrimStart], _adjusters[LuaTrimScrub], _adjusters[LuaTrimEnd]];
	return self;
}

- (void)setFile:(LuaVideoFile *)file {
	if (_file == file) return;
	[_generator cancelAllCGImageGeneration];
	_generator = nil;
	_file = file;
	for (UIImageView *frame in _frames) frame.image = nil;
	_duration = file ? CMTimeGetSeconds(file.video.timeRange.duration) : 0;
	if (!isfinite(_duration) || _duration <= 0) return;
	AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:file.asset];
	generator.appliesPreferredTrackTransform = YES;
	generator.maximumSize = CGSizeMake(kVideoTrimFramePixels, kVideoTrimFramePixels);
	generator.requestedTimeToleranceBefore = kCMTimeZero;
	generator.requestedTimeToleranceAfter = kCMTimeZero;
	_generator = generator;
	CMTime sourceStart = file.video.timeRange.start;
	__weak LuaClipTrimTimeline *weakSelf = self;
	__weak AVAssetImageGenerator *weakGenerator = generator;
	for (NSUInteger index = 0; index < _frames.count; index++) {
		double seconds = _duration * (index + 0.5) / _frames.count;
		CMTime offset = CMTimeMakeWithSeconds(seconds, 60000);
		[generator generateCGImageAsynchronouslyForTime:CMTimeAdd(sourceStart, offset)
			completionHandler:^(CGImageRef image, CMTime actualTime, NSError *error) {
				if (!image) return;
				UIImage *thumbnail = [UIImage imageWithCGImage:image];
				dispatch_async(dispatch_get_main_queue(), ^{
					LuaClipTrimTimeline *timeline = weakSelf;
					AVAssetImageGenerator *active = weakGenerator;
					if (timeline && active && timeline->_generator == active) timeline->_frames[index].image = thumbnail;
				});
			}];
	}
	[self setNeedsLayout];
}
- (NSUInteger)loadedFrameCount {
	NSUInteger count = 0;
	for (UIImageView *frame in _frames) if (frame.image) count++;
	return count;
}
- (void)setTrimStart:(double)value { _trimStart = value; [self setNeedsLayout]; }
- (void)setTrimEnd:(double)value { _trimEnd = value; [self setNeedsLayout]; }
- (CGFloat)trackWidth { return MAX(0, CGRectGetWidth(self.bounds) - 2 * kVideoTrimHandleWidth); }
- (CGFloat)xForTime:(double)seconds {
	CGFloat fraction = _duration > 0 ? MIN(1, MAX(0, seconds / _duration)) : 0;
	return kVideoTrimHandleWidth + fraction * self.trackWidth;
}
- (double)timeForX:(CGFloat)x {
	CGFloat width = self.trackWidth;
	return width > 0 ? MIN(1, MAX(0, (x - kVideoTrimHandleWidth) / width)) * _duration : 0;
}
- (void)layoutSubviews {
	[super layoutSubviews];
	CGFloat height = CGRectGetHeight(self.bounds);
	CGFloat frameWidth = self.trackWidth / _frames.count;
	for (NSUInteger index = 0; index < _frames.count; index++) {
		CGFloat x = kVideoTrimHandleWidth + index * frameWidth;
		_frames[index].frame = CGRectMake(x, 0, frameWidth, height);
	}
	CGFloat left = [self xForTime:self.trimStart], right = [self xForTime:self.trimEnd];
	CGFloat end = kVideoTrimHandleWidth + self.trackWidth;
	_startHandle.frame = CGRectMake(left - kVideoTrimHandleWidth, 0, kVideoTrimHandleWidth, height);
	_endHandle.frame = CGRectMake(right, 0, kVideoTrimHandleWidth, height);
	double position = _dragging ? _seekPosition : self.time;
	CGFloat cursor = [self xForTime:position];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	_leftShade.frame = CGRectMake(kVideoTrimHandleWidth, 0, MAX(0, left - kVideoTrimHandleWidth), height);
	_rightShade.frame = CGRectMake(right, 0, MAX(0, end - right), height);
	_selection.frame = CGRectMake(left - kVideoTrimHandleWidth, 0, MAX(0, right - left) + 2 * kVideoTrimHandleWidth, height);
	[CATransaction commit];
	[self timeChanged];
	NSArray *positions = @[@(position), @(self.trimStart), @(self.trimEnd)];
	NSArray *pixels = @[@(cursor), @(left), @(right)];
	for (LuaTrimAccessibilityElement *item in _adjusters) {
		item.accessibilityValue = video_timeline_time([positions[item.part] doubleValue]);
		CGFloat x = [pixels[item.part] doubleValue] - kVideoTrimHitWidth / 2;
		item.accessibilityFrameInContainerSpace = CGRectIntersection(self.bounds,
			CGRectMake(x, 0, kVideoTrimHitWidth, height));
	}
}
- (void)timeChanged {
	double position = _dragging ? _seekPosition : self.time;
	CGFloat cursor = [self xForTime:position];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	_playhead.frame = CGRectMake(cursor - kVideoCursorWidth / 2, 0, kVideoCursorWidth, CGRectGetHeight(self.bounds));
	[CATransaction commit];
	LuaTrimAccessibilityElement *scrubber = _adjusters[LuaTrimScrub];
	scrubber.accessibilityValue = video_timeline_time(position);
	scrubber.accessibilityFrameInContainerSpace = CGRectIntersection(self.bounds,
		CGRectMake(cursor - kVideoTrimHitWidth / 2, 0, kVideoTrimHitWidth, CGRectGetHeight(self.bounds)));
}

- (void)applyPart:(LuaTrimPart)part position:(double)position {
	double minimum = MIN(kVideoTrimMinimumSeconds, _duration);
	if (part == LuaTrimStart) self.trimStart = MIN(self.trimEnd - minimum, MAX(0, position));
	if (part == LuaTrimEnd) self.trimEnd = MAX(self.trimStart + minimum, MIN(_duration, position));
	_seekPosition = part == LuaTrimStart ? self.trimStart : part == LuaTrimEnd ? self.trimEnd : position;
	[self.player pause];
	double lastFrame = MAX(0, _duration - (1.0 / 60.0));
	[self.player seekToTime:CMTimeMakeWithSeconds(MIN(_seekPosition, lastFrame), 60000)
		toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
	[self setNeedsLayout];
}
- (void)commitRange {
	lua_State *L = lua_reg_live_state(self.change);
	if (!L || !lua_reg_push(self.change)) return;
	lua_pushnumber(L, self.trimStart);
	lua_pushnumber(L, self.trimEnd);
	lua_objc_pcall(L, 2, 0, "trim range changed");
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
	if (gesture != _pan) return YES;
	CGPoint velocity = [_pan velocityInView:self];
	return fabs(velocity.x) >= fabs(velocity.y);
}
- (void)pan:(UIPanGestureRecognizer *)gesture {
	if (_duration <= 0) return;
	CGFloat x = [gesture locationInView:self].x;
	if (gesture.state == UIGestureRecognizerStateBegan) {
		CGFloat origin = x - [gesture translationInView:self].x;
		CGFloat left = [self xForTime:self.trimStart], right = [self xForTime:self.trimEnd];
		CGFloat leftDistance = fabs(origin - (left - kVideoTrimHandleWidth / 2));
		CGFloat rightDistance = fabs(origin - (right + kVideoTrimHandleWidth / 2));
		_part = LuaTrimScrub;
		if (MIN(leftDistance, rightDistance) <= kVideoTrimHitWidth / 2)
			_part = leftDistance <= rightDistance ? LuaTrimStart : LuaTrimEnd;
		_dragOffset = _part == LuaTrimStart ? origin - left : _part == LuaTrimEnd ? origin - right : 0;
		_gestureStart = self.trimStart;
		_gestureEnd = self.trimEnd;
		_dragging = YES;
	}
	if (gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed) {
		self.trimStart = _gestureStart;
		self.trimEnd = _gestureEnd;
		_dragging = NO;
		return;
	}
	[self applyPart:_part position:[self timeForX:x - _dragOffset]];
	if (gesture.state == UIGestureRecognizerStateEnded) {
		_dragging = NO;
		if (_part != LuaTrimScrub) [self commitRange];
	}
}
- (void)tap:(UITapGestureRecognizer *)gesture {
	if (_duration > 0) [self applyPart:LuaTrimScrub position:[self timeForX:[gesture locationInView:self].x]];
}
- (void)adjust:(LuaTrimPart)part direction:(NSInteger)direction {
	if (_duration <= 0) return;
	double position = part == LuaTrimStart ? self.trimStart : part == LuaTrimEnd ? self.trimEnd : self.time;
	double step = MIN(1, MAX(kVideoTrimMinimumSeconds, _duration / 20));
	[self applyPart:part position:MIN(_duration, MAX(0, position + direction * step))];
	if (part != LuaTrimScrub) [self commitRange];
}
- (void)dealloc { [_generator cancelAllCGImageGeneration]; }
@end

static int bridge_movie_timeline(lua_State *L) {
	LuaMovieTimeline *view = [LuaMovieTimeline new];
	view.change = lua_reg_opt(L, 1);
	push_objc(L, view, "uiview");
	return 1;
}

static int bridge_trim_timeline(lua_State *L) {
	LuaClipTrimTimeline *view = [LuaClipTrimTimeline new];
	view.change = lua_reg_opt(L, 1);
	push_objc(L, view, "uiview");
	return 1;
}


static int bridge_test_movie_move(lua_State *L) {
	LuaMovieTimeline *view = check_objc(L, 1);
	luaL_argcheck(L, [view isKindOfClass:LuaMovieTimeline.class], 1, "expected movie timeline");
	NSIndexPath *from = [NSIndexPath indexPathForItem:luaL_checkinteger(L, 2) - 1 inSection:0];
	NSIndexPath *to = [NSIndexPath indexPathForItem:luaL_checkinteger(L, 3) - 1 inSection:0];
	UICollectionView *collection = (UICollectionView *)view.subviews.firstObject;
	[view collectionView:collection moveItemAtIndexPath:from toIndexPath:to];
	return 0;
}

static int bridge_test_movie_scrub(lua_State *L) {
	LuaMovieTimeline *view = check_objc(L, 1);
	luaL_argcheck(L, [view isKindOfClass:LuaMovieTimeline.class], 1, "expected movie timeline");
	[view.window layoutIfNeeded];
	[view layoutIfNeeded];
	UICollectionView *collection = (UICollectionView *)view.subviews.firstObject;
	double x = [view mapPosition:luaL_checknumber(L, 2) fromTime:YES] + luaL_optnumber(L, 3, 0);
	[view scrollViewWillBeginDragging:collection];
	collection.contentOffset = CGPointMake(x - collection.contentInset.left, 0);
	[view scrollViewDidScroll:collection];
	if (!lua_toboolean(L, 4)) [view scrollViewDidEndDragging:collection willDecelerate:NO];
	lua_pushnumber(L, [view mapPosition:CGRectGetMidX(collection.bounds) fromTime:NO]);
	return 1;
}

static int bridge_test_trim_adjust(lua_State *L) {
	LuaClipTrimTimeline *view = check_objc(L, 1);
	luaL_argcheck(L, [view isKindOfClass:LuaClipTrimTimeline.class], 1, "expected trim timeline");
	const char *parts[] = {"position", "start", "end", NULL};
	LuaTrimPart part = luaL_checkoption(L, 2, NULL, parts);
	lua_Integer direction = luaL_checkinteger(L, 3);
	luaL_argcheck(L, direction == 1 || direction == -1, 3, "direction must be 1 or -1");
	[view adjust:part direction:direction];
	return 0;
}
