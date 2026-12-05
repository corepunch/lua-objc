#pragma mark - Orion movie filters

// Full-strength Orion Image Editor looks, evaluated into Core Image color
// cubes on first use. Vignettes use a separate normalized Core Image mask.
typedef NS_ENUM(NSUInteger, LuaVideoLook) {
	VideoOriginal, VideoAden, VideoBrannan, VideoClarendon, VideoCrema,
	VideoEarlybird, VideoGingham, VideoHefe, VideoHudson, VideoInkwell,
	VideoJuno, VideoLark, VideoLudwig, VideoMayfair, VideoMoon,
	VideoNashville, VideoPerpetua, VideoReyes, VideoRise, VideoSlumber,
	VideoStinson, VideoValencia, VideoVesper, VideoWalden, VideoLookCount
};

static NSString *const kVideoLookNames[] = {
	@"original", @"aden", @"brannan", @"clarendon", @"crema",
	@"earlybird", @"gingham", @"hefe", @"hudson", @"inkwell",
	@"juno", @"lark", @"ludwig", @"mayfair", @"moon",
	@"nashville", @"perpetua", @"reyes", @"rise", @"slumber",
	@"stinson", @"valencia", @"vesper", @"walden"
};
_Static_assert(sizeof kVideoLookNames / sizeof *kVideoLookNames == VideoLookCount, "Filter catalog must match the renderer");

typedef simd_float3 VideoColor;
static VideoColor video_rgb(float value) {
	return (VideoColor){value, value, value};
}

static VideoColor video_mix(VideoColor first, VideoColor second, float amount) {
	return first + (second - first) * amount;
}

static VideoColor video_gray(VideoColor color) {
	return video_rgb(simd_dot(color, (VideoColor){0.299f, 0.587f, 0.114f}));
}

static VideoColor video_smooth_color(VideoColor color) {
	return color * color * (3 - 2 * color);
}

static VideoColor video_color_clamp(VideoColor color) {
	return simd_clamp(color, video_rgb(0), video_rgb(1));
}

static VideoColor video_grade(VideoColor color, LuaVideoLook look) {
	switch (look) {
		case VideoAden:
			color = video_mix(color, color * (VideoColor){0.9f, 1, 1.1f} + (VideoColor){0, 0.05f, 0.08f}, 0.6f);
			return video_mix(color, video_gray(color), 0.15f) * 0.95f + 0.04f;
		case VideoBrannan:
			color = video_mix(color, video_gray(color), 0.2f);
			return color * (VideoColor){0.95f, 0.9f, 1} + (VideoColor){0.04f, 0, 0.06f};
		case VideoClarendon:
			color = video_color_clamp(video_mix(color, color * (VideoColor){0.8f, 0.95f, 1.05f}
				+ (VideoColor){0.05f, 0.02f, -0.02f}, 0.6f));
			return video_mix(color, (0.2f + color * 0.8f) * video_gray(color), 0.25f) + (VideoColor){-0.02f, 0, 0.06f};
		case VideoCrema:
			color = video_mix(color, color * (VideoColor){1, 0.97f, 0.88f} + (VideoColor){0.05f, 0.03f, 0.02f}, 0.6f);
			return video_mix(color, video_gray(color), 0.08f) * 0.92f + 0.06f;
		case VideoEarlybird:
			return color * (VideoColor){1.05f, 0.98f, 0.88f} + (VideoColor){0.04f, 0.02f, 0};
		case VideoGingham:
			color = (color * 1.05f - 0.02f) * (VideoColor){1, 0.988f, 0.96f};
			return video_mix(color, video_gray(color), 0.1f);
		case VideoHefe:
			color *= (VideoColor){1.06f, 1, 0.88f};
			return video_mix(color, video_smooth_color(color), 0.2f);
		case VideoHudson:
			return color * (VideoColor){0.9f, 0.95f, 1.1f} + (VideoColor){0, 0.02f, 0.08f};
		case VideoInkwell:
			return video_rgb(powf(video_gray(color)[0], 1.1f) * 1.1f - 0.04f);
		case VideoJuno:
			color *= (VideoColor){1.04f, 1, 0.9f};
			color = video_color_clamp(color + (1 - color) * (1 - video_gray(color)) * 0.12f);
			return (VideoColor){powf(color.x, 0.95f), powf(color.y, 0.95f), powf(color.z, 0.95f)};
		case VideoLark:
			color *= (VideoColor){1.02f, 1.03f, 0.95f};
			return video_mix(color, video_smooth_color(color), 0.2f) + (VideoColor){0.04f, 0.03f, -0.04f};
		case VideoLudwig:
			color = (VideoColor){powf(color.x, 0.92f), powf(color.y, 0.92f), powf(color.z, 0.92f)};
			return color * (VideoColor){1.02f, 1, 0.96f} * 1.06f - 0.03f;
		case VideoMayfair:
			return color * (VideoColor){1.025f, 1.01f, 0.98f};
		case VideoMoon:
			return video_rgb(powf(video_gray(color)[0], 0.9f) * 1.1f - 0.05f);
		case VideoNashville:
			color = color * (VideoColor){1, 0.9f, 0.85f} + (VideoColor){0.05f, 0.02f, 0};
			return video_mix(color, video_smooth_color(color), 0.15f);
		case VideoPerpetua:
			return (VideoColor){(color.x + powf(color.x, 0.85f)) * 0.5f, color.y * 1.02f, color.z * 1.05f + 0.025f};
		case VideoReyes:
			color = video_mix(color, video_gray(color), 0.1f) * 0.9f + 0.1f;
			return color * (VideoColor){1.025f, 1.01f, 0.975f};
		case VideoRise:
			return color * (VideoColor){1.02f, 1, 0.94f} + (VideoColor){0.02f, 0.02f, 0.01f};
		case VideoSlumber:
			color = video_mix(color, color * (VideoColor){0.9f, 0.85f, 1} + (VideoColor){0.04f, 0, 0.06f}, 0.7f);
			return video_mix(color, video_gray(color) * 0.9f + 0.05f, 0.2f);
		case VideoStinson:
			return (color * 0.9f + 0.08f) * (VideoColor){1, 1.02f, 1.04f};
		case VideoValencia:
			color = color * (VideoColor){1.08f, 0.98f, 0.88f} + (VideoColor){0.02f, 0, -0.04f};
			return video_mix(color, video_gray(color), 0.06f);
		case VideoVesper:
			color = video_mix(color, video_gray(color), 0.2f);
			return color * (VideoColor){1, 0.95f, 0.88f} + (VideoColor){0.04f, 0.02f, 0};
		case VideoWalden:
			color = color * (VideoColor){0.92f, 0.95f, 1.05f} + (VideoColor){0.04f, 0.04f, 0.06f};
			return video_mix(color, video_gray(color), 0.1f);
		default:
			return color;
	}
}

static const NSUInteger kVideoCubeDimension = 32;

static NSData *video_color_cube(LuaVideoLook look) {
	static NSData *cubes[VideoLookCount];
	static dispatch_once_t tokens[VideoLookCount];
	dispatch_once(&tokens[look], ^{
		NSUInteger size = kVideoCubeDimension;
		NSMutableData *data = [NSMutableData dataWithLength:size * size * size * sizeof(simd_float4)];
		simd_float4 *entry = data.mutableBytes;
		float denominator = (float)(size - 1);
		for (NSUInteger blue = 0; blue < size; blue++) {
			for (NSUInteger green = 0; green < size; green++) {
				for (NSUInteger red = 0; red < size; red++) {
					VideoColor source = {red / denominator, green / denominator, blue / denominator};
					*entry++ = simd_make_float4(video_color_clamp(video_grade(source, look)), 1.0f);
				}
			}
		}
		cubes[look] = data;
	});
	return cubes[look];
}

static CIImage *video_vignette(CIImage *image, LuaVideoLook look) {
	float strength;
	switch (look) {
		case VideoEarlybird: strength = 1.0f; break;
		case VideoHefe: strength = 1.4f; break;
		case VideoHudson: strength = 1.2f; break;
		case VideoMayfair: strength = 0.7f; break;
		case VideoRise: strength = 0.5f; break;
		default: return image;
	}
	CGRect bounds = image.extent;
	CGFloat width = bounds.size.width / (look == VideoRise ? 1.2 : 1);
	CIImage *mask = [CIFilter filterWithName:@"CIRadialGradient" withInputParameters:@{
		@"inputCenter": [CIVector vectorWithX:0 Y:0], @"inputRadius0": @0, @"inputRadius1": @1,
		@"inputColor0": CIColor.whiteColor, @"inputColor1": CIColor.blackColor,
	}].outputImage;
	// Gradient intensity is 1 - distance. The polynomial produces 1 - k * distance².
	CIVector *curve = [CIVector vectorWithX:1 - strength Y:2 * strength Z:-strength W:0];
	mask = [mask imageByApplyingFilter:@"CIColorPolynomial" withInputParameters:@{
		@"inputRedCoefficients": curve, @"inputGreenCoefficients": curve, @"inputBlueCoefficients": curve,
	}];
	mask = [mask imageByApplyingTransform:CGAffineTransformMake(width, 0, 0, bounds.size.height,
		CGRectGetMidX(bounds), CGRectGetMidY(bounds))];
	CIColor *edge = look == VideoRise ? [CIColor colorWithRed:0.06 green:0.03 blue:0] : CIColor.blackColor;
	return [[image imageByApplyingFilter:@"CIBlendWithMask" withInputParameters:@{
		kCIInputMaskImageKey: [mask imageByCroppingToRect:bounds],
		kCIInputBackgroundImageKey: [[CIImage imageWithColor:edge] imageByCroppingToRect:bounds],
	}] imageByCroppingToRect:bounds];
}

static CIImage *video_filter(CIImage *image, LuaVideoLook look) {
	if (look == VideoOriginal) return image;
	return [video_vignette(image, look) imageByApplyingFilter:@"CIColorCube" withInputParameters:@{
		@"inputCubeDimension": @(kVideoCubeDimension), @"inputCubeData": video_color_cube(look),
	}];
}

static int bridge_video_filters(lua_State *L) {
	lua_createtable(L, VideoLookCount, 0);
	for (NSUInteger index = 0; index < VideoLookCount; index++) {
		NSString *name = kVideoLookNames[index];
		lua_createtable(L, 0, 2);
		lua_pushstring(L, name.UTF8String);
		lua_setfield(L, -2, "id");
		lua_pushstring(L, name.capitalizedString.UTF8String);
		lua_setfield(L, -2, "title");
		lua_rawseti(L, -2, (lua_Integer)index + 1);
	}
	return 1;
}
