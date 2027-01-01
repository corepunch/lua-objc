#import <Photos/Photos.h>
#import <AVFoundation/AVFoundation.h>

// Library thumbnails stay in PhotoKit's cache. Stop work as soon as the
// collection recycles a view; a late delivery must never change another cell.
@interface LuaPhotoThumbnail : UIImageView
@property(nonatomic, copy) NSString *assetID;
@property(nonatomic, copy) NSString *path;
@property(nonatomic) CGFloat side;
@property(nonatomic) BOOL large;
@property(nonatomic) PHImageRequestID request;
@property(nonatomic, strong) AVAssetImageGenerator *generator;
@property(nonatomic, strong) LuaReg *onLoad;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL reused;
@end

// Images of mounted thumbnails, held weakly. A grid that rebuilds its cells
// starts from the picture already on screen instead of a placeholder.
static NSMapTable<NSString *, UIImage *> *photo_thumbnail_images(void) {
	static NSMapTable *images;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ images = [NSMapTable strongToWeakObjectsMapTable]; });
	return images;
}

static NSString *photo_thumbnail_key(LuaPhotoThumbnail *view) {
	return [NSString stringWithFormat:@"%@|%g", view.assetID, view.side];
}

@implementation LuaPhotoThumbnail
- (void)cancel {
	self.generation++;
	if (_request != PHInvalidImageRequestID) {
		[PHImageManager.defaultManager cancelImageRequest:_request];
		_request = PHInvalidImageRequestID;
	}
	[_generator cancelAllCGImageGeneration];
	_generator = nil;
}
- (void)dealloc {
	if (_request != PHInvalidImageRequestID) [PHImageManager.defaultManager cancelImageRequest:_request];
	[_generator cancelAllCGImageGeneration];
}
- (void)didMoveToWindow {
	[super didMoveToWindow];
	if (!self.window) { [self cancel]; return; }
	// A reused picture may predate an edit, so still ask PhotoKit once.
	if (self.image && self.contentMode != UIViewContentModeCenter && !self.reused) return;
	NSUInteger generation = ++self.generation;
	__weak LuaPhotoThumbnail *weakView = self;
	CGSize size = CGSizeMake(self.side, self.side);
	void (^display)(UIImage *) = ^(UIImage *image) {
		LuaPhotoThumbnail *view = weakView;
		if (!view || generation != view.generation) return;
		if (image) {
			view.contentMode = view.large ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
			view.image = image;
			view.reused = NO;
			if (!view.large && view.assetID.length) [photo_thumbnail_images() setObject:image forKey:photo_thumbnail_key(view)];
			if (view.large) view.backgroundColor = UIColor.blackColor;
		}
		// The first usable frame ends loading. PhotoKit may later refine it.
		LuaReg *callback = view.onLoad;
		if (!callback) return;
		view.onLoad = nil;
		lua_State *L = lua_reg_live_state(callback);
		if (!L || !lua_reg_push(callback)) return;
		lua_pushstring(L, (view.path.length ? view.path : view.assetID).UTF8String);
		lua_pushboolean(L, image != nil);
		lua_objc_pcall(L, 2, 0, "PhotoThumbnail.onLoad");
	};
	if (self.path.length) {
		NSURL *url = [NSURL fileURLWithPath:self.path];
		if ([@[@"mov", @"m4v", @"mp4"] containsObject:url.pathExtension.lowercaseString]) {
			self.generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:url options:nil]];
			self.generator.appliesPreferredTrackTransform = YES;
			self.generator.maximumSize = size;
			[self.generator generateCGImageAsynchronouslyForTime:kCMTimeZero completionHandler:
				^(CGImageRef image, __unused CMTime time, __unused NSError *error) {
					UIImage *poster = image ? [UIImage imageWithCGImage:image] : nil;
					dispatch_async(dispatch_get_main_queue(), ^{ display(poster); });
				}];
		} else {
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				UIImage *image = [[UIImage imageWithContentsOfFile:url.path] imageByPreparingThumbnailOfSize:size];
				dispatch_async(dispatch_get_main_queue(), ^{ display(image); });
			});
		}
		return;
	}
	PHAsset *asset = [PHAsset fetchAssetsWithLocalIdentifiers:@[self.assetID] options:nil].firstObject;
	if (!asset) {
		dispatch_async(dispatch_get_main_queue(), ^{ display(nil); });
		return;
	}
	PHImageRequestOptions *options = [PHImageRequestOptions new];
	options.networkAccessAllowed = self.large;
	options.resizeMode = PHImageRequestOptionsResizeModeFast;
	BOOL notify = self.onLoad != nil;
	self.request = [PHImageManager.defaultManager requestImageForAsset:asset targetSize:size
		contentMode:self.large ? PHImageContentModeAspectFit : PHImageContentModeAspectFill
		options:options resultHandler:^(UIImage *image, NSDictionary *info) {
			if (!image && [info[PHImageResultIsDegradedKey] boolValue]) return;
			// A cached result can arrive during mounting. Defer controller updates.
			if (notify) dispatch_async(dispatch_get_main_queue(), ^{ display(image); });
			else display(image);
		}];
}
@end

static int bridge_photo_thumbnail(lua_State *L) {
	LuaPhotoThumbnail *view = [[LuaPhotoThumbnail alloc] initWithFrame:CGRectZero];
	view.assetID = @(luaL_optstring(L, 1, ""));
	view.path = @(luaL_optstring(L, 2, ""));
	view.large = lua_toboolean(L, 3);
	view.side = luaL_optnumber(L, 4, view.large ? 1800 : 240);
	view.onLoad = lua_reg_opt(L, 5);
	if ((!view.assetID.length == !view.path.length) || view.side <= 0)
		return luaL_error(L, "a photo thumbnail needs one asset or path and a positive side");
	view.clipsToBounds = YES;
	if (!view.onLoad) view.image = [UIImage systemImageNamed:@"icloud"];
	view.contentMode = UIViewContentModeCenter;
	UIImage *shown = view.large || !view.assetID.length ? nil : [photo_thumbnail_images() objectForKey:photo_thumbnail_key(view)];
	if (shown) {
		view.image = shown;
		view.contentMode = UIViewContentModeScaleAspectFill;
		view.reused = YES;
	}
	view.tintColor = UIColor.secondaryLabelColor;
	view.backgroundColor = view.large ? UIColor.clearColor : UIColor.tertiarySystemFillColor;
	push_objc(L, view, "uiview");
	return 1;
}
