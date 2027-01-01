#import <UIKit/UIKit.h>
#import <lua.h>
#import <lauxlib.h>
#import "../../../ios/LuaRuntime/LuaRuntime.h"
#import "PhotosCore-Swift.h"

@interface LuaPhotosCallback : NSObject
@property(nonatomic) lua_State *lua;
@property(nonatomic) int reference;
@property(nonatomic, copy) void (^cancelWork)(void);
@property(nonatomic, weak) NSMutableSet<LuaPhotosCallback *> *owner;
- (void)invalidate;
- (void)emit:(NSArray *)arguments complete:(BOOL)complete;
@end

@interface LuaPhotosState : NSObject
@property(nonatomic, strong) LuaPhotosCore *core;
@property(nonatomic, strong) NSMutableSet<LuaPhotosCallback *> *callbacks;
@property(nonatomic, weak) LuaPhotosCallback *scanCallback;
@property(nonatomic, strong) LuaLivePhotoWork *liveWork;
@property(nonatomic, strong) LuaPhotosCallback *liveEvents;
- (void)close;
@end

// The Lua registry owns each library instance and its active callback references.
// Native completions hold weak references and only enter Lua on the main thread.
typedef struct {
	void *object;
} PhotosBox;

static const char *PhotosStateType = "Photos.State";
static const char *PhotosCallbackType = "Photos.Callback";
static char PhotosStateKey;

static void push_value(lua_State *L, id value) {
	if ([value isKindOfClass:NSString.class]) {
		NSString *string = value;
		lua_pushlstring(L, string.UTF8String, [string lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
	} else if ([value isKindOfClass:NSNumber.class]) {
		NSNumber *number = value;
		CFNumberRef cfNumber = (__bridge CFNumberRef)number;
		if (CFGetTypeID(cfNumber) == CFBooleanGetTypeID())
			lua_pushboolean(L, number.boolValue);
		else if (CFNumberIsFloatType(cfNumber))
			lua_pushnumber(L, number.doubleValue);
		else
			lua_pushinteger(L, number.longLongValue);
	} else if ([value isKindOfClass:NSArray.class]) {
		NSArray *array = value;
		lua_createtable(L, (int)array.count, 0);
		lua_Integer index = 1;
		for (id member in array) {
			push_value(L, member);
			lua_rawseti(L, -2, index++);
		}
	} else if ([value isKindOfClass:NSDictionary.class]) {
		NSDictionary<NSString *, id> *dictionary = value;
		lua_createtable(L, 0, (int)dictionary.count);
		for (NSString *key in dictionary) {
			push_value(L, dictionary[key]);
			lua_setfield(L, -2, key.UTF8String);
		}
	} else {
		lua_pushnil(L);
	}
}

@implementation LuaPhotosCallback

- (void)invalidate {
	lua_State *L = self.lua;
	self.lua = NULL;
	if (L) luaL_unref(L, LUA_REGISTRYINDEX, self.reference);
	void (^cancelWork)(void) = self.cancelWork;
	self.cancelWork = nil;
	if (cancelWork) cancelWork();
	[self.owner removeObject:self];
}

- (void)emit:(NSArray *)arguments complete:(BOOL)complete {
	lua_State *L = self.lua;
	if (!L) return;
	if (!lua_checkstack(L, 24)) {
		[self invalidate];
		return;
	}
	lua_rawgeti(L, LUA_REGISTRYINDEX, self.reference);
	for (id argument in arguments) push_value(L, argument);
	if (complete) [self invalidate];
	if (lua_pcall(L, (int)arguments.count, 0, 0) != LUA_OK) {
		NSLog(@"Photos: %s", lua_tostring(L, -1) ?: "Lua callback failed");
		lua_pop(L, 1);
		[self invalidate];
	}
}

@end

@implementation LuaPhotosState

- (instancetype)init {
	self = [super init];
	if (self) {
		_core = [LuaPhotosCore new];
		_callbacks = [NSMutableSet set];
	}
	return self;
}

- (void)close {
	[self.liveWork finish:NO];
	self.liveWork = nil;
	for (LuaPhotosCallback *callback in self.callbacks.allObjects) [callback invalidate];
	[self.core close];
}

@end

static LuaPhotosState *photos_state(lua_State *L) {
	lua_rawgetp(L, LUA_REGISTRYINDEX, &PhotosStateKey);
	PhotosBox *box = lua_touserdata(L, -1);
	lua_pop(L, 1);
	return (__bridge LuaPhotosState *)box->object;
}

static LuaPhotosCallback *bind_callback(lua_State *L, int index, LuaPhotosState *state) {
	luaL_checktype(L, index, LUA_TFUNCTION);
	LuaPhotosCallback *callback = [LuaPhotosCallback new];
	lua_rawgeti(L, LUA_REGISTRYINDEX, LUA_RIDX_MAINTHREAD);
	callback.lua = lua_tothread(L, -1);
	lua_pop(L, 1);
	lua_pushvalue(L, index);
	callback.reference = luaL_ref(L, LUA_REGISTRYINDEX);
	callback.owner = state.callbacks;
	[state.callbacks addObject:callback];
	return callback;
}

static int state_gc(lua_State *L) {
	PhotosBox *box = luaL_checkudata(L, 1, PhotosStateType);
	LuaPhotosState *state = CFBridgingRelease(box->object);
	box->object = NULL;
	[state close];
	return 0;
}

static int callback_gc(lua_State *L) {
	PhotosBox *box = luaL_checkudata(L, 1, PhotosCallbackType);
	if (box->object) CFRelease(box->object);
	box->object = NULL;
	return 0;
}

static int cancel_operation(lua_State *L) {
	PhotosBox *box = lua_touserdata(L, lua_upvalueindex(1));
	LuaPhotosCallback *callback = (__bridge LuaPhotosCallback *)box->object;
	[callback invalidate];
	return 0;
}

static int return_cancel(lua_State *L, LuaPhotosCallback *callback) {
	PhotosBox *box = lua_newuserdatauv(L, sizeof(*box), 0);
	box->object = (void *)CFBridgingRetain(callback);
	luaL_setmetatable(L, PhotosCallbackType);
	lua_pushcclosure(L, cancel_operation, 1);
	return 1;
}

static NSString *check_string(lua_State *L, int index) {
	size_t length = 0;
	const char *bytes = luaL_checklstring(L, index, &length);
	NSString *value = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
	if (!value) luaL_argerror(L, index, "expected UTF-8 string");
	return value;
}

static NSArray<NSString *> *read_ids(lua_State *L, int index) {
	luaL_checktype(L, index, LUA_TTABLE);
	index = lua_absindex(L, index);
	lua_Unsigned length = lua_rawlen(L, index);
	NSMutableArray *ids = [NSMutableArray arrayWithCapacity:(NSUInteger)length];
	for (lua_Unsigned offset = 1; offset <= length; offset++) {
		lua_rawgeti(L, index, (lua_Integer)offset);
		[ids addObject:check_string(L, -1)];
		lua_pop(L, 1);
	}
	return ids;
}

static NSDictionary *read_expected(lua_State *L, int index) {
	if (lua_isnoneornil(L, index)) return nil;
	luaL_checktype(L, index, LUA_TTABLE);
	index = lua_absindex(L, index);
	NSMutableDictionary *item = [NSMutableDictionary dictionary];
	lua_getfield(L, index, "id");
	if (!lua_isnil(L, -1)) item[@"id"] = check_string(L, -1);
	lua_pop(L, 1);
	lua_getfield(L, index, "modified");
	if (!lua_isnil(L, -1)) item[@"modified"] = @(luaL_checknumber(L, -1));
	lua_pop(L, 1);
	lua_getfield(L, index, "favorite");
	if (!lua_isnil(L, -1)) {
		luaL_checktype(L, -1, LUA_TBOOLEAN);
		item[@"favorite"] = @(lua_toboolean(L, -1) != 0);
	}
	lua_pop(L, 1);
	return item;
}

static UIViewController *photos_presenter(void) {
	UIViewController *presenter = LRTApplicationWindow().rootViewController;
	while (presenter.presentedViewController) presenter = presenter.presentedViewController;
	if ([presenter isKindOfClass:UINavigationController.class])
		presenter = [(UINavigationController *)presenter visibleViewController];
	return presenter;
}

static int photos_status(lua_State *L) {
	push_value(L, [photos_state(L).core status]);
	return 1;
}

static int photos_authorize(lua_State *L) {
	LuaPhotosState *state = photos_state(L);
	__weak LuaPhotosCallback *callback = bind_callback(L, 1, state);
	[state.core authorize:^(NSString *status) { [callback emit:@[status] complete:YES]; }];
	return 0;
}

static int photos_manage(lua_State *L) {
	[photos_state(L).core manage:photos_presenter()];
	return 0;
}

static int photos_observe(lua_State *L) {
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 1, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core observe:^{ [weakCallback emit:@[] complete:NO]; }];
	return return_cancel(L, callback);
}

static int photos_scan(lua_State *L) {
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 1, state);
	[state.scanCallback invalidate];
	state.scanCallback = callback;
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core scan:^(NSDictionary *event) {
		[weakCallback emit:@[event] complete:[event[@"done"] boolValue]];
	}];
	return return_cancel(L, callback);
}

static int photos_similar(lua_State *L) {
	NSArray *ids = read_ids(L, 1);
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 2, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core similar:ids callback:^(NSDictionary *event) {
		[weakCallback emit:@[event] complete:[event[@"done"] boolValue]];
	}];
	return return_cancel(L, callback);
}

static int photos_locate(lua_State *L) {
	NSArray *ids = read_ids(L, 1);
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 2, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core locate:ids callback:^(NSDictionary *located) {
		[weakCallback emit:@[located] complete:YES];
	}];
	return return_cancel(L, callback);
}

static int photos_free_space(lua_State *L) {
	push_value(L, [photos_state(L).core freeSpace]);
	return 1;
}

static int photos_supports(lua_State *L) {
	lua_pushboolean(L, [photos_state(L).core supports:check_string(L, 1)]);
	return 1;
}

static int photos_begin_live_work(lua_State *L) {
	LuaPhotosState *state = photos_state(L);
	luaL_argcheck(L, !state.liveWork, 1, "Live Photo processing already active");
	NSString *title = check_string(L, 1);
	NSString *subtitle = check_string(L, 2);
	NSInteger completed = luaL_checkinteger(L, 3);
	NSInteger total = luaL_checkinteger(L, 4);
	LuaPhotosCallback *callback = bind_callback(L, 5, state);
	state.liveEvents = callback;
	__weak LuaPhotosCallback *weakCallback = callback;
	state.liveWork = [[LuaLivePhotoWork alloc] initWithTitle:title subtitle:subtitle completed:completed total:total
		event:^(NSString *event) { [weakCallback emit:@[event] complete:NO]; }];
	return 0;
}

static int photos_live_progress(lua_State *L) {
	[photos_state(L).liveWork update:luaL_checkinteger(L, 1)];
	return 0;
}

static int photos_end_live_work(lua_State *L) {
	LuaPhotosState *state = photos_state(L);
	[state.liveEvents invalidate];
	state.liveEvents = nil;
	[state.liveWork finish:lua_toboolean(L, 1)];
	state.liveWork = nil;
	return 0;
}

static int photos_live_directory(lua_State *L) {
	NSError *error = nil;
	NSString *path = [photos_state(L).core liveDirectoryAndReturnError:&error];
	push_value(L, path);
	if (path) return 1;
	push_value(L, error.localizedDescription);
	return 2;
}

static int photos_review_path(lua_State *L) {
	push_value(L, [photos_state(L).core reviewPathAndReturnError:NULL]);
	return 1;
}

static int photos_prune_stills(lua_State *L) {
	[photos_state(L).core pruneStills:read_ids(L, 1)];
	return 0;
}

static int photos_restore_still(lua_State *L) {
	NSString *filename = check_string(L, 1);
	NSString *assetID = check_string(L, 2);
	lua_Integer bytes = luaL_checkinteger(L, 3);
	push_value(L, [photos_state(L).core restoreStill:filename id:assetID bytes:(NSInteger)bytes]);
	return 1;
}

static int photos_prepare(lua_State *L) {
	NSString *assetID = check_string(L, 1);
	NSNumber *bytes = lua_isnoneornil(L, 2) ? nil : @(luaL_checkinteger(L, 2));
	lua_Integer preset = luaL_checkinteger(L, 3);
	luaL_argcheck(L, preset >= 0 && preset <= 2, 3, "expected 0, 1 or 2");
	NSDictionary *expected = read_expected(L, 5);
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 4, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core prepare:assetID bytes:bytes preset:(NSInteger)preset
		expected:expected callback:^(NSDictionary *event) {
			NSString *stage = event[@"stage"];
			BOOL complete = [stage isEqualToString:@"done"] || [stage isEqualToString:@"error"];
			[weakCallback emit:@[event] complete:complete];
		}];
	return return_cancel(L, callback);
}

static int photos_save(lua_State *L) {
	luaL_checktype(L, 1, LUA_TTABLE);
	lua_Unsigned length = lua_rawlen(L, 1);
	NSMutableArray *entries = [NSMutableArray arrayWithCapacity:(NSUInteger)length];
	for (lua_Unsigned offset = 1; offset <= length; offset++) {
		lua_rawgeti(L, 1, (lua_Integer)offset);
		luaL_checktype(L, -1, LUA_TTABLE);
		lua_getfield(L, -1, "id");
		NSString *assetID = check_string(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, -1, "path");
		NSString *path = check_string(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, -1, "item");
		NSDictionary *expected = read_expected(L, -1);
		lua_pop(L, 2);
		NSMutableDictionary *entry = [@{@"id": assetID, @"path": path} mutableCopy];
		entry[@"item"] = expected;
		[entries addObject:entry];
	}
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 2, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	callback.cancelWork = [state.core save:entries callback:^(NSArray *ids, NSString *error) {
		[weakCallback emit:@[ids ?: NSNull.null, error ?: NSNull.null] complete:YES];
	}];
	return 0;
}

static int photos_available(lua_State *L) {
	NSArray *ids = read_ids(L, 1);
	lua_pushboolean(L, [photos_state(L).core available:ids requireStills:lua_toboolean(L, 2)]);
	return 1;
}

static int photos_delete(lua_State *L) {
	NSArray *ids = read_ids(L, 1);
	NSMutableDictionary *expected = [NSMutableDictionary dictionary];
	if (!lua_isnoneornil(L, 3)) {
		luaL_checktype(L, 3, LUA_TTABLE);
		lua_pushnil(L);
		while (lua_next(L, 3)) {
			NSDictionary *item = read_expected(L, -1);
			NSString *assetID = item[@"id"];
			if (!assetID && lua_type(L, -2) == LUA_TSTRING) assetID = check_string(L, -2);
			if (assetID) expected[assetID] = item;
			lua_pop(L, 1);
		}
	}
	LuaPhotosState *state = photos_state(L);
	LuaPhotosCallback *callback = bind_callback(L, 2, state);
	__weak LuaPhotosCallback *weakCallback = callback;
	NSArray *copies = lua_isnoneornil(L, 4) ? nil : read_ids(L, 4);
	callback.cancelWork = [state.core delete:ids expected:expected copies:copies requireStills:lua_toboolean(L, 5) callback:^(BOOL success, NSString *error) {
		[weakCallback emit:@[@(success), error ?: NSNull.null] complete:YES];
	}];
	return 0;
}

static int photos_discard(lua_State *L) {
	[photos_state(L).core discard:check_string(L, 1)];
	return 0;
}

static int photos_preview(lua_State *L) {
	NSString *path = check_string(L, 1);
	UIViewController *presenter = photos_presenter();
	if (presenter) [photos_state(L).core preview:path presenter:presenter];
	return 0;
}

static int photos_play(lua_State *L) {
	NSString *assetID = check_string(L, 1);
	UIViewController *presenter = photos_presenter();
	if (presenter) [photos_state(L).core play:assetID presenter:presenter];
	return 0;
}

static int photos_play_copy(lua_State *L) {
	NSString *path = check_string(L, 1);
	UIViewController *presenter = photos_presenter();
	if (presenter) [photos_state(L).core playCopy:path presenter:presenter];
	return 0;
}

int luaopen_Photos(lua_State *L) {
	if (luaL_newmetatable(L, PhotosStateType)) {
		lua_pushcfunction(L, state_gc);
		lua_setfield(L, -2, "__gc");
	}
	lua_pop(L, 1);
	if (luaL_newmetatable(L, PhotosCallbackType)) {
		lua_pushcfunction(L, callback_gc);
		lua_setfield(L, -2, "__gc");
	}
	lua_pop(L, 1);
	lua_rawgetp(L, LUA_REGISTRYINDEX, &PhotosStateKey);
	BOOL initialized = lua_isuserdata(L, -1);
	lua_pop(L, 1);
	if (!initialized) {
		PhotosBox *box = lua_newuserdatauv(L, sizeof(*box), 0);
		box->object = (void *)CFBridgingRetain([LuaPhotosState new]);
		luaL_setmetatable(L, PhotosStateType);
		lua_rawsetp(L, LUA_REGISTRYINDEX, &PhotosStateKey);
	}

	const luaL_Reg functions[] = {
		{"status", photos_status}, {"authorize", photos_authorize}, {"manage", photos_manage},
		{"observe", photos_observe}, {"scan", photos_scan}, {"similar", photos_similar},
		{"locate", photos_locate}, {"freeSpace", photos_free_space},
		{"reviewPath", photos_review_path},
		{"supports", photos_supports}, {"prepare", photos_prepare}, {"save", photos_save},
		{"beginLiveWork", photos_begin_live_work}, {"liveProgress", photos_live_progress},
		{"endLiveWork", photos_end_live_work},
		{"liveDirectory", photos_live_directory}, {"pruneStills", photos_prune_stills},
		{"restoreStill", photos_restore_still},
		{"available", photos_available}, {"delete", photos_delete}, {"discard", photos_discard},
		{"preview", photos_preview}, {"play", photos_play}, {"playCopy", photos_play_copy},
		{NULL, NULL}
	};
	luaL_newlib(L, functions);
	return 1;
}
