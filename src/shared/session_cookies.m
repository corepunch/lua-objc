/* App session cookies live at a reserved, non-routable origin. Foundation
 * persists them across launches. Neither the HTTP service nor a WKWebView
 * needs to share this jar with the app's network requests. */
static NSURL *session_cookie_url(void) {
	return [NSURL URLWithString:@"https://app-session.invalid/"];
}

static NSHTTPCookie *session_cookie(NSString *name) {
	for (NSHTTPCookie *cookie in [NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:session_cookie_url()]) {
		if ([cookie.name isEqualToString:name]) return cookie;
	}
	return nil;
}

static int bridge_session_cookie_read(lua_State *L) {
	NSHTTPCookie *cookie = session_cookie(@(luaL_checkstring(L, 1)));
	NSData *bytes = cookie ? [[NSData alloc] initWithBase64EncodedString:cookie.value options:0] : nil;
	if (bytes) lua_pushlstring(L, bytes.bytes, bytes.length);
	else lua_pushnil(L);
	return 1;
}

static int bridge_session_cookie_write(lua_State *L) {
	NSString *name = @(luaL_checkstring(L, 1));
	NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:
		@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"].invertedSet;
	luaL_argcheck(L, name.length && [name rangeOfCharacterFromSet:invalid].location == NSNotFound, 1, "invalid cookie name");
	size_t size;
	const char *bytes = luaL_checklstring(L, 2, &size);
	NSString *value = [[NSData dataWithBytes:bytes length:size] base64EncodedStringWithOptions:0];
	NSString *header = [NSString stringWithFormat:@"%@=%@; Path=/; Max-Age=31536000; Secure; HttpOnly; SameSite=Strict", name, value];
	NSHTTPCookie *cookie = [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie":header}
		forURL:session_cookie_url()].firstObject;
	if (cookie) [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
	lua_pushboolean(L, cookie && [session_cookie(name).value isEqualToString:value]);
	return 1;
}

static int bridge_session_cookie_remove(lua_State *L) {
	NSString *name = @(luaL_checkstring(L, 1));
	NSHTTPCookie *cookie = session_cookie(name);
	if (cookie) [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];
	lua_pushboolean(L, session_cookie(name) == nil);
	return 1;
}
