#import <AuthenticationServices/AuthenticationServices.h>

static NSMutableSet *apple_sign_in_sessions;

@interface LuaAppleSignIn : NSObject <ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding>
@property (nonatomic, strong) LuaReg *completion;
@property (nonatomic, strong) ASAuthorizationController *controller;
- (void)finishWithToken:(NSData *)token message:(NSString *)message;
@end

@implementation LuaAppleSignIn
- (void)finishWithToken:(NSData *)token message:(NSString *)message {
	LuaReg *completion = _completion;
	_completion = nil;
	[apple_sign_in_sessions removeObject:self];
	_controller.delegate = nil;
	_controller = nil;
	lua_State *L = lua_reg_live_state(completion);
	if (L && lua_reg_push(completion)) {
		if (token) {
			NSString *value = [[NSString alloc] initWithData:token encoding:NSUTF8StringEncoding];
			if (value) lua_pushstring(L, value.UTF8String); else lua_pushnil(L);
			lua_pushnil(L);
		} else if (message) {
			lua_pushnil(L);
			lua_pushstring(L, message.UTF8String);
		} else {
			lua_pushnil(L);
			lua_pushnil(L);
		}
		lua_objc_pcall(L, 2, 0, "Sign in with Apple");
	}
	[completion dispose];
}

- (void)authorizationController:(ASAuthorizationController *)controller
	 didCompleteWithAuthorization:(ASAuthorization *)authorization {
	(void)controller;
	ASAuthorizationAppleIDCredential *credential = authorization.credential;
	if ([credential isKindOfClass:ASAuthorizationAppleIDCredential.class] && credential.identityToken.length) {
		[self finishWithToken:credential.identityToken message:nil];
	} else {
		[self finishWithToken:nil message:@"Apple did not return an identity token."];
	}
}

- (void)authorizationController:(ASAuthorizationController *)controller
	 didCompleteWithError:(NSError *)error {
	(void)controller;
	if (error.code == ASAuthorizationErrorCanceled) [self finishWithToken:nil message:nil];
	else [self finishWithToken:nil message:error.localizedDescription ?: @"Sign in with Apple failed."];
}

- (ASPresentationAnchor)presentationAnchorForAuthorizationController:(ASAuthorizationController *)controller {
	(void)controller;
	return NSApp.keyWindow ?: NSApp.windows.firstObject;
}
@end

static int bridge_sign_in_with_apple(lua_State *L) {
	NSString *nonce = @(luaL_checkstring(L, 1));
	luaL_checktype(L, 2, LUA_TFUNCTION);
	ASAuthorizationAppleIDRequest *request = [[ASAuthorizationAppleIDProvider new] createRequest];
	request.nonce = nonce;
	request.requestedScopes = @[ASAuthorizationScopeEmail];
	LuaAppleSignIn *session = [LuaAppleSignIn new];
	static dispatch_once_t once;
	dispatch_once(&once, ^{ apple_sign_in_sessions = [NSMutableSet set]; });
	[apple_sign_in_sessions addObject:session];
	session.completion = lua_reg_create(L, 2, YES);
	ASAuthorizationController *controller = [[ASAuthorizationController alloc] initWithAuthorizationRequests:@[request]];
	controller.delegate = session;
	controller.presentationContextProvider = session;
	session.controller = controller;
	[controller performRequests];
	return 0;
}
