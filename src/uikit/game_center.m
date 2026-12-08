#import <GameKit/GameKit.h>

static UIViewController *gameCenterSignInController;

static int bridge_gameCenter_authenticate(lua_State *L) {
	LuaReg *callback = lua_reg_create(L, 1, NO);
	GKLocalPlayer.localPlayer.authenticateHandler = ^(UIViewController *controller, __unused NSError *error) {
		dispatch_async(dispatch_get_main_queue(), ^{
			lua_State *state = lua_reg_live_state(callback);
			if (!state || !lua_reg_push(callback)) return;
			gameCenterSignInController = controller;
			GKLocalPlayer *player = GKLocalPlayer.localPlayer;
			if (player.isAuthenticated) {
				lua_pushliteral(state, "authenticated");
				lua_pushstring(state, player.gamePlayerID.UTF8String);
			} else {
				lua_pushstring(state, controller ? "signIn" : "unavailable");
				lua_pushnil(state);
			}
			lua_objc_pcall(state, 2, 0, "Game Center authentication");
		});
	};
	return 0;
}

static int bridge_gameCenter_signIn(lua_State *L) {
	UIViewController *controller = gameCenterSignInController;
	UIViewController *presenter = lua_uikit_presenter();
	if (!controller || !presenter.viewIfLoaded.window) {
		lua_pushboolean(L, NO);
		return 1;
	}
	if (!controller.presentingViewController)
		[presenter presentViewController:controller animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
	lua_pushboolean(L, YES);
	return 1;
}

static int bridge_gameCenter_show(lua_State *L) {
	NSString *leaderboard = @(luaL_checkstring(L, 1));
	UIWindow *window = LRTApplicationWindow();
	if (!GKLocalPlayer.localPlayer.isAuthenticated || !window) {
		lua_pushboolean(L, NO);
		return 1;
	}
	GKAccessPoint *accessPoint = GKAccessPoint.shared;
	accessPoint.parentWindow = window;
	if (!accessPoint.isPresentingGameCenter) {
		[accessPoint triggerAccessPointWithLeaderboardID:leaderboard playerScope:GKLeaderboardPlayerScopeGlobal
			timeScope:GKLeaderboardTimeScopeAllTime handler:nil];
	}
	lua_pushboolean(L, YES);
	return 1;
}

static int bridge_gameCenter_submit(lua_State *L) {
	NSString *leaderboard = @(luaL_checkstring(L, 1));
	lua_Integer score = luaL_checkinteger(L, 2);
	LuaReg *callback = lua_reg_create(L, 3, NO);
	GKLocalPlayer *player = GKLocalPlayer.localPlayer;
	if (!player.isAuthenticated) {
		lua_reg_push(callback);
		lua_pushboolean(L, NO);
		lua_objc_pcall(L, 1, 0, "Game Center score submission");
		[callback dispose];
		return 0;
	}
	[GKLeaderboard submitScore:score context:0 player:player leaderboardIDs:@[leaderboard]
		completionHandler:^(NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				lua_State *state = lua_reg_live_state(callback);
				if (state && lua_reg_push(callback)) {
					lua_pushboolean(state, error == nil);
					lua_objc_pcall(state, 1, 0, "Game Center score submission");
				}
				[callback dispose];
			});
		}];
	return 0;
}

static const luaL_Reg gameCenter_lib[] = {
	{"authenticate", bridge_gameCenter_authenticate},
	{"signIn", bridge_gameCenter_signIn},
	{"show", bridge_gameCenter_show},
	{"submit", bridge_gameCenter_submit},
	{NULL, NULL},
};
