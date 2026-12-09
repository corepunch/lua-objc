#import <CommonCrypto/CommonDigest.h>
#import <Network/Network.h>

static NSString *authorization_base64url(NSData *data) {
	NSString *encoded = [data base64EncodedStringWithOptions:0];
	encoded = [encoded stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	encoded = [encoded stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	return [encoded stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

static NSString *authorization_random(void) {
	uint8_t bytes[32];
	if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return nil;
	return authorization_base64url([NSData dataWithBytes:bytes length:sizeof(bytes)]);
}

@interface LuaBrowserAuthorization : NSObject
@property (nonatomic, strong) nw_listener_t listener;
@property (nonatomic, strong) LuaReg *completion;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) NSString *verifier;
@property (nonatomic, copy) NSString *redirect;
- (void)cancel;
@end

@implementation LuaBrowserAuthorization
- (void)cancel {
	if (_listener) nw_listener_cancel(_listener);
	_listener = nil;
	[_completion dispose];
	_completion = nil;
}

- (void)finish:(NSString *)code message:(NSString *)message {
	LuaReg *completion = _completion;
	_completion = nil;
	[self cancel];
	lua_State *L = lua_reg_live_state(completion);
	if (L) {
		lua_reg_push(completion);
		if (code) {
			lua_pushstring(L, code.UTF8String);
			lua_pushstring(L, _verifier.UTF8String);
			lua_pushstring(L, _redirect.UTF8String);
			lua_objc_pcall(L, 3, 0, "browser authorization");
		} else {
			lua_pushnil(L);
			lua_pushstring(L, message.UTF8String);
			lua_objc_pcall(L, 2, 0, "browser authorization");
		}
	}
	[completion dispose];
}

- (void)read:(nw_connection_t)connection request:(NSMutableData *)request {
	// Authorization responses are small GET requests. Bound the reader even
	// when a browser preconnects or another local process sends partial data.
	const NSUInteger limit = 8192;
	nw_connection_receive(connection, 1, (uint32_t)(limit - request.length),
		^(dispatch_data_t data, nw_content_context_t context, bool complete, nw_error_t error) {
			if (data) dispatch_data_apply(data, ^bool(dispatch_data_t region, size_t offset,
				const void *bytes, size_t length) {
				[request appendBytes:bytes length:length];
				return true;
			});
			NSString *headers = [[NSString alloc] initWithData:request encoding:NSISOLatin1StringEncoding];
			if (!error && [headers rangeOfString:@"\r\n\r\n"].location == NSNotFound
				&& !complete && request.length < limit) {
				[self read:connection request:request];
				return;
			}

			NSString *requestLine = [headers componentsSeparatedByString:@"\r\n"].firstObject;
			NSArray<NSString *> *parts = [requestLine componentsSeparatedByString:@" "];
			NSURLComponents *url = parts.count == 3 && [parts[0] isEqualToString:@"GET"]
				? [NSURLComponents componentsWithString:parts[1]] : nil;
			NSString *state = nil, *code = nil, *denied = nil;
			for (NSURLQueryItem *item in url.queryItems) {
				if ([item.name isEqualToString:@"state"]) state = item.value;
				if ([item.name isEqualToString:@"code"]) code = item.value;
				if ([item.name isEqualToString:@"error"]) denied = item.value;
			}
			BOOL valid = self.completion && [url.path isEqualToString:@"/oauth/callback"]
				&& [state isEqualToString:self.state] && (code.length || denied.length);
			code = denied.length ? nil : code;
			NSString *status = valid ? @"200 OK" : @"400 Bad Request";
			NSString *body = valid
				? (code ? @"You can return to the app." : @"Sign-in cancelled. You can return to the app.")
				: @"Invalid authorization callback.";
			NSString *response = [NSString stringWithFormat:
				@"HTTP/1.1 %@\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\n"
				"Referrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: %lu\r\n\r\n%@",
				status, (unsigned long)[body lengthOfBytesUsingEncoding:NSUTF8StringEncoding], body];
			NSData *bytes = [response dataUsingEncoding:NSUTF8StringEncoding];
			dispatch_data_t reply = dispatch_data_create(bytes.bytes, bytes.length,
				dispatch_get_main_queue(), DISPATCH_DATA_DESTRUCTOR_DEFAULT);
			nw_connection_send(connection, reply, NW_CONNECTION_FINAL_MESSAGE_CONTEXT, true,
				^(nw_error_t sendError) { nw_connection_cancel(connection); });
			if (valid) [self finish:code message:@"Sign-in was cancelled."];
		});
}
@end

static int bridge_authorize_browser(lua_State *L) {
	NSURLComponents *url = [NSURLComponents componentsWithString:@(luaL_checkstring(L, 1))];
	luaL_argcheck(L, [url.scheme isEqualToString:@"https"] && url.host.length, 1, "expected an HTTPS authorization URL");
	luaL_checktype(L, 2, LUA_TFUNCTION);
	LuaBrowserAuthorization *session = [LuaBrowserAuthorization new];
	session.verifier = authorization_random();
	session.state = authorization_random();
	if (!session.verifier || !session.state) return luaL_error(L, "Unable to generate OAuth request values");
	NSData *verifier = [session.verifier dataUsingEncoding:NSASCIIStringEncoding];
	uint8_t digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(verifier.bytes, (CC_LONG)verifier.length, digest);
	NSString *challenge = authorization_base64url([NSData dataWithBytes:digest length:sizeof(digest)]);

	nw_parameters_t parameters = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
	nw_parameters_set_local_endpoint(parameters, nw_endpoint_create_host("127.0.0.1", "0"));
	nw_listener_t listener = nw_listener_create(parameters);
	if (!listener) return luaL_error(L, "Unable to open the loopback authorization listener");
	session.listener = listener;
	session.completion = lua_reg_create(L, 2, YES);
	__weak LuaBrowserAuthorization *weakSession = session;
	dispatch_queue_t queue = dispatch_get_main_queue();
	nw_listener_set_queue(listener, queue);
	nw_listener_set_new_connection_handler(listener, ^(nw_connection_t connection) {
		LuaBrowserAuthorization *active = weakSession;
		if (!active.completion) {
			nw_connection_cancel(connection);
			return;
		}
		nw_connection_set_queue(connection, queue);
		nw_connection_start(connection);
		[active read:connection request:[NSMutableData data]];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), queue, ^{
			nw_connection_cancel(connection);
		});
	});
	nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t error) {
		// The listener owns an in-flight session even when Lua ignores the
		// cancellation function. Finishing the session releases the listener.
		LuaBrowserAuthorization *active = session;
		if (!active.completion) return;
		if (state == nw_listener_state_failed) {
			[active finish:nil message:@"Unable to start the local sign-in callback."];
		} else if (state == nw_listener_state_ready && !active.redirect) {
			active.redirect = [NSString stringWithFormat:@"http://127.0.0.1:%u/oauth/callback",
				nw_listener_get_port(active.listener)];
			url.queryItems = [(url.queryItems ?: @[]) arrayByAddingObjectsFromArray:@[
				[NSURLQueryItem queryItemWithName:@"redirect_uri" value:active.redirect],
				[NSURLQueryItem queryItemWithName:@"state" value:active.state],
				[NSURLQueryItem queryItemWithName:@"code_challenge" value:challenge],
				[NSURLQueryItem queryItemWithName:@"code_challenge_method" value:@"S256"],
			]];
			if (![[NSWorkspace sharedWorkspace] openURL:url.URL])
				[active finish:nil message:@"Unable to open the sign-in page in your browser."];
		}
	});
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_SEC), queue, ^{
		[weakSession finish:nil message:@"Sign-in timed out. Please try again."];
	});
	nw_listener_start(listener);
	push_objc(L, session, "nsobject");
	return 1;
}

static int bridge_cancel_browser_authorization(lua_State *L) {
	LuaBrowserAuthorization *session = lua_objc_check_object(L, 1, LuaBrowserAuthorization.class, "BrowserAuthorization");
	[session cancel];
	return 0;
}
