#import <Cocoa/Cocoa.h>

static int launch_error(NSString *message) {
	fprintf(stderr, "%s\n", message.UTF8String);
	[NSApplication sharedApplication];
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = @"Couldn’t start the development build";
	alert.informativeText = message;
	[alert runModal];
	return 1;
}

// Keep the Finder process and its bundle identity. Only the development
// launcher runs make, before loading any code from the checkout.
int prepare_development(void) {
	@autoreleasepool {
		NSBundle *bundle = NSBundle.mainBundle;
		NSString *root = bundle.infoDictionary[@"LuaObjCWorkspace"];
		if (!root.isAbsolutePath || ![NSFileManager.defaultManager changeCurrentDirectoryPath:root])
			return launch_error([NSString stringWithFormat:@"Cannot open the checkout at %@", root]);

		NSTask *make = [[NSTask alloc] init];
		make.executableURL = [NSURL fileURLWithPath:@"/usr/bin/make"];
		make.arguments = @[@"-j4", @"build/AppKit.dylib"];
		NSPipe *errors = [NSPipe pipe];
		make.standardError = errors;
		NSError *error = nil;
		if (![make launchAndReturnError:&error]) return launch_error(error.localizedDescription);
		NSData *diagnostics = [errors.fileHandleForReading readDataToEndOfFile];
		[make waitUntilExit];
		if (make.terminationStatus != 0) {
			NSString *reason = [[NSString alloc] initWithData:diagnostics encoding:NSUTF8StringEncoding];
			return launch_error(reason.length ? reason : @"The AppKit build failed.");
		}

		// Finder doesn't inherit shell exports. Use the same configuration
		// files as standalone bundles, without putting secrets in argv.
		NSDictionary *resources = bundle.infoDictionary[@"LuaObjCEnvironment"];
		for (NSString *name in resources) {
			NSURL *url = [bundle.resourceURL URLByAppendingPathComponent:resources[name]];
			NSString *value = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
			if (!value.length) return launch_error(error.localizedDescription ?: @"Missing configuration.");
			setenv(name.UTF8String, value.UTF8String, 1);
		}
		return 0;
	}
}
