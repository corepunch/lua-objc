#pragma mark - Localized Foundation formatting

static NSString *lua_objc_file_size_string(lua_Integer bytes) {
	static NSByteCountFormatter *sizeFormat;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		sizeFormat = [NSByteCountFormatter new];
		sizeFormat.countStyle = NSByteCountFormatterCountStyleFile;
		sizeFormat.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseMB
			| NSByteCountFormatterUseGB | NSByteCountFormatterUseTB;
		sizeFormat.allowsNonnumericFormatting = NO;
	});
	return [sizeFormat stringFromByteCount:bytes];
}

static int bridge_localized_format(lua_State *L) {
	enum { FormatKey, FormatDate, FormatNumber, FormatSize, FormatExact, FormatCompare, FormatDay, FormatTime };
	static const char *const kinds[] = { "key", "date", "number", "size", "exact", "compare", "day", "time", NULL };
	int kind = luaL_checkoption(L, 1, NULL, kinds);
	if (kind == FormatKey) {
		NSString *key = [NSString stringWithUTF8String:luaL_checkstring(L, 2)];
		luaL_argcheck(L, key != nil, 2, "expected a UTF-8 localization key");
		lua_pushstring(L, NSLocalizedString(key, nil).UTF8String);
		return 1;
	}

	static NSDateFormatter *dateFormat, *dayFormat, *timeFormat;
	static NSNumberFormatter *numberFormat;
	static NSByteCountFormatter *byteFormat;
	static NSByteCountFormatter *kilobyteFormat;
	static NSMeasurementFormatter *megabyteFormat;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		dateFormat = [NSDateFormatter new];
		dateFormat.locale = NSLocale.autoupdatingCurrentLocale;
		dateFormat.timeZone = NSTimeZone.localTimeZone;
		dateFormat.dateStyle = NSDateFormatterMediumStyle;
		dateFormat.timeStyle = NSDateFormatterShortStyle;
		dayFormat = [dateFormat copy];
		dayFormat.timeStyle = NSDateFormatterNoStyle;
		timeFormat = [dateFormat copy];
		timeFormat.dateStyle = NSDateFormatterNoStyle;
		timeFormat.timeStyle = NSDateFormatterMediumStyle;

		numberFormat = [NSNumberFormatter new];
		numberFormat.locale = NSLocale.autoupdatingCurrentLocale;
		numberFormat.numberStyle = NSNumberFormatterDecimalStyle;
		numberFormat.maximumFractionDigits = 0;

		byteFormat = [NSByteCountFormatter new];
		byteFormat.allowedUnits = NSByteCountFormatterUseBytes;
		byteFormat.allowsNonnumericFormatting = NO;

		kilobyteFormat = [NSByteCountFormatter new];
		kilobyteFormat.countStyle = NSByteCountFormatterCountStyleFile;
		kilobyteFormat.allowedUnits = NSByteCountFormatterUseKB;
		kilobyteFormat.allowsNonnumericFormatting = NO;

		megabyteFormat = [NSMeasurementFormatter new];
		megabyteFormat.locale = NSLocale.autoupdatingCurrentLocale;
		megabyteFormat.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
		megabyteFormat.unitStyle = NSFormattingUnitStyleMedium;
		megabyteFormat.numberFormatter.numberStyle = NSNumberFormatterDecimalStyle;
		megabyteFormat.numberFormatter.minimumFractionDigits = 3;
		megabyteFormat.numberFormatter.maximumFractionDigits = 3;
	});

	NSString *result = nil;
	switch (kind) {
		case FormatDay:
		case FormatTime:
		case FormatDate:
			result = [(kind == FormatDate ? dateFormat : kind == FormatDay ? dayFormat : timeFormat) stringFromDate:[NSDate dateWithTimeIntervalSince1970:luaL_checknumber(L, 2)]];
			break;
		case FormatNumber:
			result = [numberFormat stringFromNumber:@(luaL_checkinteger(L, 2))];
			break;
		case FormatSize:
			result = lua_objc_file_size_string(luaL_checkinteger(L, 2));
			break;
		case FormatExact:
			result = [byteFormat stringFromByteCount:luaL_checkinteger(L, 2)];
			break;
		case FormatCompare: {
			static const double bytesPerMegabyte = 1000000.0;
			lua_Integer bytes = luaL_checkinteger(L, 2);
			if (bytes < bytesPerMegabyte) {
				result = [kilobyteFormat stringFromByteCount:bytes];
			} else {
				NSMeasurement *measurement = [[NSMeasurement alloc]
					initWithDoubleValue:bytes / bytesPerMegabyte unit:NSUnitInformationStorage.megabytes];
				result = [megabyteFormat stringFromMeasurement:measurement];
			}
			break;
		}
	}
	lua_pushstring(L, result.UTF8String);
	return 1;
}
