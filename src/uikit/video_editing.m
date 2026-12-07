#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <CoreImage/CoreImage.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import <simd/simd.h>

#include "video_filters.m"
#include "video_overlays.m"

static NSURL *video_temp_url(NSString *extension) {
	NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:extension];
	return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
}

@interface LuaVideoFile : NSObject
@property(nonatomic, readonly) NSURL *url;
+ (instancetype)copySource:(NSURL *)source error:(NSError **)error;
+ (instancetype)exportFile:(NSError **)error;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) AVAssetTrack *video;
@property(nonatomic, strong) AVAssetTrack *audio;
@property(nonatomic, strong) AVURLAsset *asset;
@property(nonatomic, strong) NSURL *thumbnailSource;
@property(nonatomic, copy) NSString *thumbnail;
@property(nonatomic, copy) NSDictionary<NSString *, NSString *> *filterThumbnails;
@end

@implementation LuaVideoFile {
	NSURL *_ownedItem;
}
// Lua accesses native properties through KVC. Cleanup must only remove a
// temporary item this object successfully created, never a caller's URL.
+ (BOOL)accessInstanceVariablesDirectly { return NO; }
+ (instancetype)temporaryFileNamed:(NSString *)name error:(NSError **)error {
	NSURL *directory = video_temp_url(@"clipjoin");
	if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:error]) return nil;
	LuaVideoFile *file = [self new];
	file->_ownedItem = directory;
	file->_url = [directory URLByAppendingPathComponent:name];
	return file;
}
+ (instancetype)copySource:(NSURL *)source error:(NSError **)error {
	NSString *name = [@"source" stringByAppendingPathExtension:source.pathExtension.length ? source.pathExtension : @"mov"];
	LuaVideoFile *file = [self temporaryFileNamed:name error:error];
	if (!file || ![NSFileManager.defaultManager copyItemAtURL:source toURL:file.url error:error]) return nil;
	return file;
}
+ (instancetype)exportFile:(NSError **)error {
	return [self temporaryFileNamed:@"Clip Join.mp4" error:error];
}
- (void)dealloc {
	if (_ownedItem) [NSFileManager.defaultManager removeItemAtURL:_ownedItem error:nil];
}
@end

static NSString *video_localized(NSString *english) {
	return [NSBundle.mainBundle localizedStringForKey:english value:english table:@"ClipJoinVideo"];
}

static NSString *video_timeline_time(double seconds) {
	static NSNumberFormatter *format;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		format = [NSNumberFormatter new];
		NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject;
		if (language.length && ![language isEqualToString:@"Base"]) {
			format.locale = [NSLocale localeWithLocaleIdentifier:language];
		}
		format.numberStyle = NSNumberFormatterDecimalStyle;
		format.maximumFractionDigits = 2;
	});
	return [NSString stringWithFormat:video_localized(@"%@ s"), [format stringFromNumber:@(seconds)]];
}

static NSError *video_error(NSString *message) {
	return [NSError errorWithDomain:@"LuaVideoEditing" code:1 userInfo:@{NSLocalizedDescriptionKey: video_localized(message)}];
}

static NSError *video_error_underlying(NSString *message, NSError *underlying) {
	if (!underlying) return video_error(message);
	if ([underlying.domain isEqualToString:@"LuaVideoEditing"]) return underlying;
	return [NSError errorWithDomain:@"LuaVideoEditing" code:1 userInfo:@{
		NSLocalizedDescriptionKey: video_localized(message), NSUnderlyingErrorKey: underlying
	}];
}

static void video_reply(LuaReg *callback, NSError *error, void (^pushResult)(lua_State *)) {
	lua_State *L = lua_reg_live_state(callback);
	if (L && lua_reg_push(callback)) {
		if (pushResult) pushResult(L);
		else lua_pushnil(L);
		if (error) lua_pushstring(L, error.localizedDescription.UTF8String);
		else lua_pushnil(L);
		lua_objc_pcall(L, 2, 0, "video editing");
	}
	[callback dispose];
}

static LuaVideoFile *video_copy_file(NSURL *source, NSString *name, NSError **error) {
	LuaVideoFile *file = [LuaVideoFile copySource:source error:error];
	if (!file) return nil;
	file.name = name.length ? name : video_localized(@"Video");
	return file;
}

typedef void (^LuaVideoLoaded)(LuaVideoFile *, NSError *);
static void video_generate_thumbnails(LuaVideoFile *file, dispatch_block_t completion);

static void video_load_file(LuaVideoFile *file, NSError *copyError, LuaVideoLoaded completion) {
	if (!file) {
		completion(nil, video_error_underlying(@"Couldn’t load a selected video.", copyError));
		return;
	}
	file.asset = [AVURLAsset URLAssetWithURL:file.url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
	[file.asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
		file.video = tracks.firstObject;
		double seconds = file.video ? CMTimeGetSeconds(file.video.timeRange.duration) : 0;
		if (!isfinite(seconds) || seconds <= 0) {
			completion(nil, video_error_underlying(@"This file doesn’t contain a playable video.", error));
			return;
		}
		[file.asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *audio, NSError *audioError) {
			file.audio = audio.firstObject;
			if (audioError) {
				completion(nil, video_error_underlying(@"Couldn’t load a selected video.", audioError));
				return;
			}
			video_generate_thumbnails(file, ^{ completion(file, nil); });
		}];
	}];
}

static void video_reply_files(LuaReg *callback, NSArray<LuaVideoFile *> *files, NSError *error) {
	video_reply(callback, error, ^(lua_State *L) {
		lua_createtable(L, (int)files.count, 0);
		int index = 0;
		for (LuaVideoFile *file in files) {
			lua_createtable(L, 0, 3);
			push_objc(L, file, "nsobject");
			lua_setfield(L, -2, "file");
			lua_pushstring(L, file.name.UTF8String);
			lua_setfield(L, -2, "name");
			lua_pushnumber(L, CMTimeGetSeconds(file.video.timeRange.duration));
			lua_setfield(L, -2, "duration");
			if (file.thumbnailSource) {
				lua_pushstring(L, file.thumbnailSource.path.UTF8String);
				lua_setfield(L, -2, "thumbnail");
			}
			lua_rawseti(L, -2, ++index);
		}
	});
}

// Keep picker order even when Photos or iCloud finishes delivering files out of order.
static void video_import(NSUInteger count, LuaReg *callback, void (^load)(NSUInteger, LuaVideoLoaded)) {
	dispatch_group_t group = dispatch_group_create();
	NSMutableDictionary<NSNumber *, LuaVideoFile *> *files = [NSMutableDictionary dictionary];
	__block NSError *firstError;
	for (NSUInteger index = 0; index < count; index++) {
		dispatch_group_enter(group);
		load(index, ^(LuaVideoFile *file, NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (file) files[@(index)] = file;
				else if (!firstError) firstError = error;
				dispatch_group_leave(group);
			});
		});
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		NSMutableArray *ordered = [NSMutableArray array];
		for (NSUInteger index = 0; index < count; index++) {
			LuaVideoFile *file = files[@(index)];
			if (file) [ordered addObject:file];
		}
		video_reply_files(callback, ordered, firstError);
	});
}

static void video_import_urls(NSArray<NSURL *> *urls, LuaReg *callback) {
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		video_import(urls.count, callback, ^(NSUInteger index, LuaVideoLoaded completion) {
			NSURL *url = urls[index];
			BOOL granted = [url startAccessingSecurityScopedResource];
			NSError *coordinationError = nil;
			__block NSError *copyError = nil;
			__block LuaVideoFile *file = nil;
			NSFileCoordinator *coordinator = [NSFileCoordinator new];
			[coordinator coordinateReadingItemAtURL:url options:0 error:&coordinationError byAccessor:^(NSURL *readURL) {
				file = video_copy_file(readURL, url.URLByDeletingPathExtension.lastPathComponent, &copyError);
			}];
			if (granted) [url stopAccessingSecurityScopedResource];
			video_load_file(file, copyError ?: coordinationError, completion);
		});
	});
}

static int bridge_load_video_files(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_Integer count = luaL_len(L, 1);
	NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
	for (lua_Integer index = 1; index <= count; index++) {
		lua_rawgeti(L, 1, index);
		NSString *path = @(luaL_checkstring(L, -1));
		[urls addObject:[NSURL fileURLWithPath:path]];
		lua_pop(L, 1);
	}
	video_import_urls(urls, lua_reg_create(L, 2, YES));
	return 0;
}

@interface LuaVideoPicker : NSObject <PHPickerViewControllerDelegate>
@property(nonatomic, strong) LuaReg *callback;
@end
static char kVideoLifetimeKey;

@implementation LuaVideoPicker
- (void)dealloc { [_callback dispose]; }

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	LuaReg *callback = self.callback;
	self.callback = nil;
	[picker dismissViewControllerAnimated:YES completion:^{
		video_import(results.count, callback, ^(NSUInteger index, LuaVideoLoaded completion) {
			NSItemProvider *provider = results[index].itemProvider;
			[provider loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, NSError *error) {
				// The provider owns its temporary representation until this block returns.
				LuaVideoFile *file = url ? video_copy_file(url, provider.suggestedName, &error) : nil;
				video_load_file(file, error, completion);
			}];
		});
	}];
}

@end

static int bridge_pick_videos(lua_State *L) {
	LuaVideoPicker *delegate = [LuaVideoPicker new];
	delegate.callback = lua_reg_create(L, 1, YES);
	// The window is attached after createWindow returns.
	dispatch_async(dispatch_get_main_queue(), ^{
		UIViewController *presenter = lua_uikit_presenter();
		if (!presenter) {
			video_reply_files(delegate.callback, @[], video_error(@"Couldn’t open Photos."));
			delegate.callback = nil;
			return;
		}
		PHPickerConfiguration *config = [PHPickerConfiguration new];
		config.filter = PHPickerFilter.videosFilter;
		config.selectionLimit = 0;
		config.selection = PHPickerConfigurationSelectionOrdered;
		config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
		PHPickerViewController *photos = [[PHPickerViewController alloc] initWithConfiguration:config];
		photos.delegate = delegate;
		photos.modalPresentationStyle = UIModalPresentationFullScreen;
		objc_setAssociatedObject(photos, &kVideoLifetimeKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[presenter presentViewController:photos animated:YES completion:nil];
	});
	return 0;
}

@interface LuaVideoSegment : NSObject
@property(nonatomic, strong) LuaVideoFile *file;
@property(nonatomic) CMTimeRange range;
@property(nonatomic) CMTimeRange timeline;
@property(nonatomic) CGAffineTransform transform;
@end
@implementation LuaVideoSegment
@end

static NSString *video_write_thumbnail(LuaVideoFile *file, CIImage *source, LuaVideoLook look) {
	CIImage *frame = video_filter(source, look);
	CGRect bounds = frame.extent;
	CGFloat side = MIN(bounds.size.width, bounds.size.height);
	CGRect square = CGRectInset(bounds, (bounds.size.width - side) / 2, (bounds.size.height - side) / 2);
	CGFloat scale = kVideoThumbnailPixels / side;
	frame = [[frame imageByCroppingToRect:square]
		imageByApplyingTransform:CGAffineTransformMakeTranslation(-square.origin.x, -square.origin.y)];
	frame = [frame imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
	CGRect output = CGRectMake(0, 0, kVideoThumbnailPixels, kVideoThumbnailPixels);
	static CIContext *context;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ context = [CIContext context]; });
	CGImageRef thumbnail = [context createCGImage:frame fromRect:output];
	if (!thumbnail) return nil;
	NSData *bytes = UIImageJPEGRepresentation([UIImage imageWithCGImage:thumbnail], 0.85);
	CGImageRelease(thumbnail);
	NSURL *url = [file.url.URLByDeletingLastPathComponent
		URLByAppendingPathComponent:[kVideoLookNames[look] stringByAppendingPathExtension:@"jpg"]];
	return [bytes writeToURL:url options:NSDataWritingAtomic error:nil] ? url.path : nil;
}

static void video_generate_thumbnails(LuaVideoFile *file, dispatch_block_t completion) {
	AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:file.asset];
	generator.appliesPreferredTrackTransform = YES;
	generator.maximumSize = CGSizeMake(kVideoThumbnailPixels * 2, kVideoThumbnailPixels * 2);
	generator.requestedTimeToleranceBefore = kCMTimeZero;
	CMTimeRange range = file.video.timeRange;
	CMTime time = CMTimeAdd(range.start, CMTimeMultiplyByFloat64(range.duration, 0.1));
	[generator generateCGImageAsynchronouslyForTime:time completionHandler:^(CGImageRef image, CMTime actualTime, NSError *error) {
		(void)generator; // Keep the generator alive until AVFoundation delivers the frame.
		if (image) {
			CIImage *frame = [CIImage imageWithCGImage:image];
			file.thumbnail = video_write_thumbnail(file, frame, VideoOriginal);
			NSURL *source = [file.url.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"thumbnail-source.jpg"];
			NSData *bytes = UIImageJPEGRepresentation([UIImage imageWithCGImage:image], 0.94);
			if ([bytes writeToURL:source options:NSDataWritingAtomic error:nil]) file.thumbnailSource = source;
		}
		completion();
	}];
}

static int bridge_video_filter_thumbnails(lua_State *L) {
	LuaVideoFile *file = check_objc(L, 1);
	luaL_argcheck(L, [file isKindOfClass:LuaVideoFile.class] && file.video, 1, "expected imported video");
	LuaReg *callback = lua_reg_create(L, 2, YES);
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("org.luaobjc.video-filter-thumbnails", DISPATCH_QUEUE_SERIAL); });
	dispatch_async(queue, ^{
		if (!file.filterThumbnails) {
			NSMutableDictionary *paths = [NSMutableDictionary dictionary];
			if (file.thumbnail) {
				paths[kVideoLookNames[VideoOriginal]] = file.thumbnail;
				CIImage *frame = file.thumbnailSource ? [CIImage imageWithContentsOfURL:file.thumbnailSource] : nil;
				if (frame) {
					for (NSUInteger look = 1; look < VideoLookCount; look++) {
						NSString *path = video_write_thumbnail(file, frame, look);
						if (path) paths[kVideoLookNames[look]] = path;
					}
				}
			}
			file.filterThumbnails = paths;
		}
		NSDictionary *paths = file.filterThumbnails;
		dispatch_async(dispatch_get_main_queue(), ^{
			video_reply(callback, nil, ^(lua_State *L) { push_objc_value(L, paths); });
		});
	});
	return 0;
}

@interface LuaVideoPlayerView : UIView
@property(nonatomic) CGFloat maximumPreviewCrop;
@property(nonatomic, strong) AVPlayerItem *playerItem;
@property(nonatomic) double position;
@property(nonatomic, readonly) AVPlayer *playbackPlayer;
@property(nonatomic, strong) AVPlayerViewController *playerController;
@end

@implementation LuaVideoPlayerView
- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		_playerController = [AVPlayerViewController new];
		_playerController.player = [AVPlayer new];
		_playerController.allowsPictureInPicturePlayback = NO;
		_playerController.allowsVideoFrameAnalysis = NO;
	}
	return self;
}

- (CGSize)sizeThatFits:(CGSize)proposal {
	return CGSizeMake(0, kVideoPlayerIdealHeight);
}

- (AVPlayerItem *)playerItem { return self.playerController.player.currentItem; }

- (void)setPlayerItem:(AVPlayerItem *)item {
	AVPlayer *player = self.playerController.player;
	if (item == player.currentItem) return;
	[player pause];
	[player replaceCurrentItemWithPlayerItem:item];
	[self setNeedsLayout];
}

- (AVPlayer *)playbackPlayer { return self.playerController.player; }

- (double)position {
	return CMTimeGetSeconds(self.playerController.player.currentTime);
}

- (void)setPosition:(double)position {
	if (!isfinite(position) || position < 0 || !self.playerItem) return;
	[self.playerController.player pause];
	[self.playerController.player seekToTime:CMTimeMakeWithSeconds(position, 60000)
		toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}

- (void)didMoveToWindow {
	[super didMoveToWindow];
	if (!self.window && self.playerController.parentViewController) {
		[self.playerController.player pause];
		[self.playerController willMoveToParentViewController:nil];
		[self.playerController.view removeFromSuperview];
		[self.playerController removeFromParentViewController];
	}
	[self setNeedsLayout];
}

- (void)layoutSubviews {
	[super layoutSubviews];
	if (self.window && !self.playerController.parentViewController) {
		UIResponder *parent = self.nextResponder;
		while (parent && ![parent isKindOfClass:UIViewController.class]) parent = parent.nextResponder;
		if (parent) {
			UIViewController *controller = (UIViewController *)parent;
			[controller addChildViewController:self.playerController];
			[self addSubview:self.playerController.view];
			[self.playerController didMoveToParentViewController:controller];
		}
	}
	AVVideoComposition *composition = self.playerItem.videoComposition;
	CGSize presentation = composition ? composition.renderSize : CGSizeZero;
	CGRect viewport = self.bounds;
	BOOL sized = presentation.width > 0 && presentation.height > 0 && !CGRectIsEmpty(viewport);
	CGRect fit = sized ? AVMakeRectWithAspectRatioInsideRect(presentation, viewport) : viewport;
	// A portrait canvas extending under the sensor housing starts at the display edge.
	// Keep wider canvases centered, clear of the housing.
	if ([self.ignoresSafeArea isEqualToString:@"top"] && presentation.height > presentation.width)
		fit.origin.y = CGRectGetMinY(viewport);
	// The fitted area fraction equals the fraction retained by a centered fill.
	// Change only AVKit's display gravity, never the composition used for export.
	BOOL fill = sized && self.maximumPreviewCrop > 0 &&
		(fit.size.width / viewport.size.width) * (fit.size.height / viewport.size.height) >= 1 - self.maximumPreviewCrop;
	AVLayerVideoGravity gravity = fill ? AVLayerVideoGravityResizeAspectFill : AVLayerVideoGravityResizeAspect;
	if (![self.playerController.videoGravity isEqualToString:gravity])
		self.playerController.videoGravity = gravity;
	self.playerController.view.frame = fill ? viewport : fit;
}
@end

static int bridge_video_player(lua_State *L) {
	push_objc(L, [[LuaVideoPlayerView alloc] initWithFrame:CGRectZero], "uiview");
	return 1;
}

static AVMutableComposition *video_make_timeline(NSArray<LuaVideoSegment *> *segments, BOOL muted, CGFloat ratio, NSError **error) {
	AVMutableComposition *movie = [AVMutableComposition composition];
	AVMutableCompositionTrack *video = [movie addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
	AVMutableCompositionTrack *audio = muted ? nil : [movie addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
	CGFloat shortEdge = kMovieOutputShortEdge;
	CGSize canvas = ratio >= 1 ? CGSizeMake(round(shortEdge * ratio), shortEdge)
		: CGSizeMake(shortEdge, round(shortEdge / ratio));
	movie.naturalSize = canvas;
	CMTime position = kCMTimeZero;
	for (LuaVideoSegment *segment in segments) {
		AVAssetTrack *source = segment.file.video;
		if (CMTimeCompare(segment.range.duration, kCMTimeZero) <= 0) {
			*error = video_error(@"Keep some video in each clip.");
			return nil;
		}
		if (![video insertTimeRange:segment.range ofTrack:source atTime:position error:error]) return nil;
		if (audio && segment.file.audio) {
			CMTimeRange overlap = CMTimeRangeGetIntersection(segment.range, segment.file.audio.timeRange);
			if (CMTimeCompare(overlap.duration, kCMTimeZero) > 0) {
				CMTime offset = CMTimeSubtract(overlap.start, segment.range.start);
				if (![audio insertTimeRange:overlap ofTrack:segment.file.audio atTime:CMTimeAdd(position, offset) error:error]) return nil;
			}
		}

		segment.timeline = CMTimeRangeMake(position, segment.range.duration);
		CGAffineTransform transform = source.preferredTransform;
		CGRect bounds = CGRectApplyAffineTransform((CGRect){CGPointZero, source.naturalSize}, transform);
		if (CGRectIsEmpty(bounds)) {
			*error = video_error(@"A clip has invalid dimensions.");
			return nil;
		}
		// Fill the canvas with the oriented clip, cropping equal amounts from opposite edges.
		CGFloat scale = MAX(canvas.width / bounds.size.width, canvas.height / bounds.size.height);
		transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(scale, scale));
		transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(
			(canvas.width - bounds.size.width * scale) / 2 - bounds.origin.x * scale,
			(canvas.height - bounds.size.height * scale) / 2 - bounds.origin.y * scale));
		segment.transform = transform;
		position = CMTimeAdd(position, segment.range.duration);
	}
	if (audio && audio.segments.count == 0) [movie removeTrack:audio];
	return movie;
}

// Copy compressed samples only when one track transform and sample description
// can represent the entire result. Trims and frame changes need a render.
static BOOL video_can_copy(NSArray<LuaVideoSegment *> *segments, CGSize canvas, BOOL muted) {
	AVAssetTrack *first = segments.firstObject.file.video;
	CGAffineTransform orientation = first.preferredTransform;
	CGRect bounds = CGRectApplyAffineTransform((CGRect){CGPointZero, first.naturalSize}, orientation);
	CGSize size = bounds.size;
	if (!CGPointEqualToPoint(bounds.origin, CGPointZero) || size.width > canvas.width || size.height > canvas.height ||
		size.width * canvas.height != size.height * canvas.width) return NO;

	NSArray *videoFormats = first.formatDescriptions;
	if (videoFormats.count != 1) return NO;
	FourCharCode codec = CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)videoFormats.firstObject);
	if (codec != kCMVideoCodecType_H264 && codec != kCMVideoCodecType_HEVC) return NO;

	NSArray *audioFormats = nil;
	for (LuaVideoSegment *segment in segments) {
		LuaVideoFile *file = segment.file;
		if (!CMTimeRangeEqual(segment.range, file.video.timeRange) ||
			!CGSizeEqualToSize(file.video.naturalSize, first.naturalSize) ||
			!CGAffineTransformEqualToTransform(orientation, file.video.preferredTransform) ||
			![videoFormats isEqualToArray:file.video.formatDescriptions]) return NO;
		if (muted || !file.audio) continue;
		NSArray *formats = file.audio.formatDescriptions;
		if (formats.count != 1 ||
			CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)formats.firstObject) != kAudioFormatMPEG4AAC ||
			(audioFormats && ![audioFormats isEqualToArray:formats])) return NO;
		audioFormats = formats;
	}
	return YES;
}

static void video_export(AVAsset *movie, AVVideoComposition *composition, NSString *preset,
	void (^completion)(LuaVideoFile *, NSError *)) {
	AVAssetExportSession *exporter = [[AVAssetExportSession alloc] initWithAsset:movie presetName:preset];
	if (![exporter.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
		completion(nil, video_error(@"Couldn’t create an MP4 from these clips."));
		return;
	}
	NSError *directoryError = nil;
	LuaVideoFile *output = [LuaVideoFile exportFile:&directoryError];
	if (!output) {
		completion(nil, video_error_underlying(@"Couldn’t export the movie.", directoryError));
		return;
	}
	exporter.videoComposition = composition;
	exporter.outputURL = output.url;
	exporter.outputFileType = AVFileTypeMPEG4;
	exporter.shouldOptimizeForNetworkUse = YES;
	[exporter exportAsynchronouslyWithCompletionHandler:^{
		NSError *failure = exporter.status == AVAssetExportSessionStatusCompleted ? nil :
			video_error_underlying(@"Couldn’t export the movie.", exporter.error);
		completion(failure ? nil : output, failure);
	}];
}

static void video_make_composition(AVMutableComposition *movie, AVMutableCompositionTrack *track,
	NSArray<LuaVideoSegment *> *segments, LuaVideoLook look, BOOL exporting,
	NSArray<LuaVideoOverlay *> *overlays,
	void (^completion)(AVMutableVideoComposition *, NSError *)) {
	CGRect canvas = {CGPointZero, movie.naturalSize};
	if (exporting && look == VideoOriginal && overlays.count == 0) {
		// AVFoundation can crop to the canvas without a CI request per frame.
		AVMutableVideoComposition *composition = [AVMutableVideoComposition videoComposition];
		composition.renderSize = canvas.size;
		NSMutableArray *instructions = [NSMutableArray arrayWithCapacity:segments.count];
		float framesPerSecond = 0;
		for (LuaVideoSegment *segment in segments) {
			AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction
				videoCompositionLayerInstructionWithAssetTrack:track];
			[layer setTransform:segment.transform atTime:segment.timeline.start];
			AVMutableVideoCompositionInstruction *instruction = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
			instruction.timeRange = segment.timeline;
			instruction.backgroundColor = UIColor.blackColor.CGColor;
			instruction.layerInstructions = @[layer];
			[instructions addObject:instruction];
			framesPerSecond = MAX(framesPerSecond, segment.file.video.nominalFrameRate);
		}
		composition.frameDuration = CMTimeMakeWithSeconds(1.0 / (framesPerSecond > 0 ? MIN(60, framesPerSecond) : 30), 60000);
		composition.instructions = instructions;
		completion(composition, nil);
		return;
	}

	CIImage *foreground = video_overlay_image(overlays, canvas.size);
	if (overlays.count && !foreground) {
		completion(nil, video_error(@"Couldn’t render the video overlays."));
		return;
	}

	// Track transforms use a top-left origin. Core Image uses bottom-left coordinates.
	CGAffineTransform canvasFlip = CGAffineTransformMake(1, 0, 0, -1, 0, canvas.size.height);
	for (LuaVideoSegment *segment in segments) {
		CGAffineTransform sourceFlip = CGAffineTransformMake(1, 0, 0, -1, 0, segment.file.video.naturalSize.height);
		segment.transform = CGAffineTransformConcat(CGAffineTransformConcat(sourceFlip, segment.transform), canvasFlip);
	}
	CIImage *background = [[CIImage imageWithColor:CIColor.blackColor] imageByCroppingToRect:canvas];
	[AVMutableVideoComposition videoCompositionWithAsset:movie applyingCIFiltersWithHandler:^(AVAsynchronousCIImageFilteringRequest *request) {
		LuaVideoSegment *segment = segments.lastObject;
		for (LuaVideoSegment *candidate in segments) {
			if (CMTimeRangeContainsTime(candidate.timeline, request.compositionTime)) {
				segment = candidate;
				break;
			}
		}
		CIImage *frame = [request.sourceImage imageByApplyingTransform:segment.transform];
		frame = [[video_filter(frame, look) imageByCompositingOverImage:background] imageByCroppingToRect:canvas];
		if (foreground) frame = [foreground imageByCompositingOverImage:frame];
		[request finishWithImage:frame context:nil];
	} completionHandler:^(AVMutableVideoComposition *composition, NSError *error) {
		composition.renderSize = canvas.size;
		completion(composition, error);
	}];
}

static void video_prepare(NSArray<LuaVideoSegment *> *segments, BOOL muted, LuaVideoLook look, BOOL exporting,
	CGFloat ratio, NSArray<LuaVideoOverlay *> *overlays, LuaReg *callback) {
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		void (^reply)(id, NSError *) = ^(id result, NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				video_reply(callback, error, result ? ^(lua_State *L) { push_objc(L, result, "nsobject"); } : nil);
			});
		};
		NSError *error = nil;
		AVMutableComposition *movie = video_make_timeline(segments, muted, ratio, &error);
		if (!movie) {
			reply(nil, video_error_underlying(@"Couldn’t prepare the video.", error));
			return;
		}
		AVMutableCompositionTrack *track = (AVMutableCompositionTrack *)[movie tracksWithMediaType:AVMediaTypeVideo].firstObject;
		dispatch_block_t render = ^{
			video_make_composition(movie, track, segments, look, exporting, overlays, ^(AVMutableVideoComposition *composition, NSError *failure) {
				if (!composition) {
					reply(nil, video_error_underlying(@"Couldn’t prepare the video.", failure));
				} else if (exporting) {
					video_export(movie, composition, AVAssetExportPresetHighestQuality, ^(LuaVideoFile *output, NSError *exportError) {
						reply(output, exportError);
					});
				} else {
					AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:movie];
					item.videoComposition = composition;
					reply(item, nil);
				}
			});
		};
		if (exporting && look == VideoOriginal && overlays.count == 0 && video_can_copy(segments, movie.naturalSize, muted)) {
			track.preferredTransform = segments.firstObject.file.video.preferredTransform;
			video_export(movie, nil, AVAssetExportPresetPassthrough, ^(LuaVideoFile *output, NSError *failure) {
				if (output) {
					reply(output, nil);
					return;
				}
				// AVFoundation may reject a compatible-looking stream. Retry through the compositor.
				track.preferredTransform = CGAffineTransformIdentity;
				render();
			});
		} else {
			render();
		}
	});
}

static int bridge_prepare_video(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_Integer count = luaL_len(L, 1);
	luaL_argcheck(L, count > 0, 1, "at least one clip is required");
	NSString *name = @(luaL_checkstring(L, 2));
	LuaVideoLook look = VideoOriginal;
	while (look < VideoLookCount && ![kVideoLookNames[look] isEqualToString:name]) look++;
	luaL_argcheck(L, look < VideoLookCount, 2, "unknown video filter");
	BOOL muted = lua_toboolean(L, 3);
	BOOL exporting = lua_toboolean(L, 4);
	CGFloat ratio = luaL_checknumber(L, 6);
	luaL_argcheck(L, isfinite(ratio) && ratio > 0, 6, "expected a positive video aspect ratio");
	NSMutableArray *segments = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
	for (lua_Integer i = 1; i <= count; i++) {
		lua_rawgeti(L, 1, i);
		lua_getfield(L, -1, "file");
		LuaVideoFile *file = check_objc(L, -1);
		luaL_argcheck(L, [file isKindOfClass:LuaVideoFile.class] && file.video, 1, "expected imported video");
		lua_pop(L, 1);
		lua_getfield(L, -1, "start");
		double start = luaL_checknumber(L, -1);
		lua_getfield(L, -2, "finish");
		double finish = luaL_checknumber(L, -1);
		lua_pop(L, 3);
		CMTimeRange available = file.video.timeRange;
		double duration = CMTimeGetSeconds(available.duration);
		luaL_argcheck(L, isfinite(start) && isfinite(finish) && start >= 0 && finish > start && finish <= duration, 1, "invalid trim range");
		LuaVideoSegment *segment = [LuaVideoSegment new];
		segment.file = file;
		CMTime begin = CMTimeAdd(available.start, CMTimeMakeWithSeconds(start, 60000));
		CMTime end = finish == duration ? CMTimeRangeGetEnd(available) :
			CMTimeAdd(available.start, CMTimeMakeWithSeconds(finish, 60000));
		segment.range = CMTimeRangeFromTimeToTime(begin, end);
		[segments addObject:segment];
	}
	NSArray<LuaVideoOverlay *> *overlays = video_read_overlays(L);
	video_prepare(segments, muted, look, exporting, ratio, overlays, lua_reg_create(L, 5, YES));
	return 0;
}

static int bridge_present_video(lua_State *L) {
	id result = check_objc(L, 1);
	UIViewController *presenter = lua_uikit_presenter();
	if (!presenter) return luaL_error(L, "no UIKit presenter is installed");
	if ([result isKindOfClass:LuaVideoFile.class]) {
		UIActivityViewController *share = [[UIActivityViewController alloc]
			initWithActivityItems:@[((LuaVideoFile *)result).url] applicationActivities:nil];
		objc_setAssociatedObject(share, &kVideoLifetimeKey, result, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		share.popoverPresentationController.sourceView = presenter.view;
		share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds),
			CGRectGetMaxY(presenter.view.bounds), 0, 0);
		[presenter presentViewController:share animated:YES completion:nil];
	}
	return 0;
}
