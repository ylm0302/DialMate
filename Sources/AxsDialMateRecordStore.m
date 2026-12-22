#import "AxsDialMateRecordStore.h"
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <sys/stat.h>
#import <unistd.h>

NSString * const AxsDialMateRecordCmdStartNotify = @"com.nelson.dialmate.record.start";
NSString * const AxsDialMateRecordCmdStopNotify = @"com.nelson.dialmate.record.stop";
NSString * const AxsDialMateRecordCmdToggleNotify = @"com.nelson.dialmate.record.toggle";
NSString * const AxsDialMateRecordToggleFromInCallNotify = @"com.nelson.dialmate.record.in-call-toggle";
NSString * const AxsDialMateRecordCmdPingNotify = @"com.nelson.dialmate.record.ping";
NSString * const AxsDialMateRecordPongNotify = @"com.nelson.dialmate.record.pong";
NSString * const AxsDialMateRecordStateChangedNotify = @"com.nelson.dialmate.record.state-changed";
NSString * const AxsDialMateRecordListChangedNotify = @"com.nelson.dialmate.record.list-changed";
const char * const AxsDialMateRecordStateTokenName = "com.nelson.dialmate.record.state";
NSString * const AxsDialMateSystemCmdUicacheNotify = @"com.nelson.dialmate.system.uicache";
NSString * const AxsDialMateSystemUicacheDoneNotify = @"com.nelson.dialmate.system.uicache.done";
const char * const AxsDialMateSystemUicacheStateTokenName = "com.nelson.dialmate.system.uicache.state";

// MobilePhone.app sandbox explicitly grants read-write access to /var/mobile/Media/Recordings/
static NSString * const AxsDialMateDefaultRecordingsDir = @"/var/mobile/Media/Recordings/DialMate";

static void axs_dialmate_fixMobileOwnership(NSString *path) {
    if (!path.length || geteuid() != 0) return;
    chown(path.fileSystemRepresentation, 501, 501);
}

static void axs_dialmate_postDarwinNotify(NSString *name) {
    if (!name.length) return;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)name, NULL, NULL, true);
}

@implementation AxsDialMateRecordingItem

- (NSString *)axs_dialmate_displayTitle {
    if (self.callerName.length > 0 && self.phoneNumber.length > 0 &&
        ![self.callerName isEqualToString:self.phoneNumber]) {
        return [NSString stringWithFormat:@"%@ (%@)", self.callerName, self.phoneNumber];
    }
    if (self.callerName.length > 0) return self.callerName;
    if (self.phoneNumber.length > 0) return self.phoneNumber;
    return [self.fileName stringByDeletingPathExtension] ?: @"通话录音";
}

- (NSString *)axs_dialmate_directionBadge {
    if ([self.direction isEqualToString:@"incoming"]) return @"来电";
    if ([self.direction isEqualToString:@"outgoing"]) return @"去电";
    return @"通话";
}

- (NSString *)axs_dialmate_formattedDuration {
    NSInteger total = (NSInteger)llround(fmax(0.0, self.duration));
    NSInteger hours = total / 3600;
    NSInteger mins = (total % 3600) / 60;
    NSInteger secs = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)mins, (long)secs];
}

- (NSString *)axs_dialmate_formattedFileSize {
    double bytes = (double)self.fileSize;
    if (bytes < 1024.0) return [NSString stringWithFormat:@"%llu B", self.fileSize];
    if (bytes < 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%.2f MB", bytes / (1024.0 * 1024.0)];
}

- (NSString *)axs_dialmate_formattedDate {
    static NSDateFormatter *fmt;
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        lock = [[NSLock alloc] init];
    });
    NSDate *date = self.startedAt > 0 ? [NSDate dateWithTimeIntervalSince1970:self.startedAt] : [NSDate date];
    [lock lock];
    NSString *s = [fmt stringFromDate:date];
    [lock unlock];
    return s ?: @"";
}

- (NSDictionary *)axs_dialmate_toDictionary {
    return @{
        @"fileName": self.fileName ?: @"",
        @"callerName": self.callerName ?: @"",
        @"phoneNumber": self.phoneNumber ?: @"",
        @"direction": self.direction ?: @"call",
        @"callSource": self.callSource ?: @"原生通话",
        @"formatLabel": self.formatLabel ?: @"立体声 MP3",
        @"startedAt": @(self.startedAt),
        @"duration": @(self.duration),
        @"fileSize": @(self.fileSize),
    };
}

+ (instancetype)axs_dialmate_itemFromDictionary:(NSDictionary *)dict directory:(NSString *)directory {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *fileName = [dict[@"fileName"] isKindOfClass:[NSString class]] ? dict[@"fileName"] : nil;
    if (!fileName.length) return nil;
    AxsDialMateRecordingItem *item = [[AxsDialMateRecordingItem alloc] init];
    item.fileName = fileName;
    item.filePath = [directory stringByAppendingPathComponent:fileName];
    item.callerName = [dict[@"callerName"] isKindOfClass:[NSString class]] ? dict[@"callerName"] : @"";
    item.phoneNumber = [dict[@"phoneNumber"] isKindOfClass:[NSString class]] ? dict[@"phoneNumber"] : @"";
    item.direction = [dict[@"direction"] isKindOfClass:[NSString class]] ? dict[@"direction"] : @"call";
    item.callSource = [dict[@"callSource"] isKindOfClass:[NSString class]] ? dict[@"callSource"] : @"原生通话";
    item.formatLabel = [dict[@"formatLabel"] isKindOfClass:[NSString class]] ? dict[@"formatLabel"] : @"立体声 MP3";
    item.startedAt = [dict[@"startedAt"] isKindOfClass:[NSNumber class]] ? [dict[@"startedAt"] doubleValue] : 0;
    item.duration = [dict[@"duration"] isKindOfClass:[NSNumber class]] ? [dict[@"duration"] doubleValue] : 0;
    item.fileSize = [dict[@"fileSize"] isKindOfClass:[NSNumber class]] ? [dict[@"fileSize"] unsignedLongLongValue] : 0;
    return item;
}

@end

NSString *axs_dialmate_recordingsDirectory(void) {
    return AxsDialMateDefaultRecordingsDir;
}

NSString *axs_dialmate_recordCommandPath(void) {
    return [AxsDialMateDefaultRecordingsDir stringByAppendingPathComponent:@".cmd.plist"];
}

NSString *axs_dialmate_recordStatePath(void) {
    return [AxsDialMateDefaultRecordingsDir stringByAppendingPathComponent:@".state.plist"];
}

NSString *axs_dialmate_recordIndexPathInDirectory(NSString *directory) {
    return [directory stringByAppendingPathComponent:@"recordings.plist"];
}

BOOL axs_dialmate_ensureRecordingsDirectoryAtPath(NSString *directory, NSError **error) {
    if (!directory.length) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL ok = [fm createDirectoryAtPath:directory
            withIntermediateDirectories:YES
                             attributes:@{NSFilePosixPermissions: @(0755)}
                                  error:error];
    if (ok && geteuid() == 0) {
        NSString *parent = [directory stringByDeletingLastPathComponent];
        if ([parent hasSuffix:@"/Recordings"] || [parent hasSuffix:@"/DialMate"]) {
            chown(parent.fileSystemRepresentation, 501, 501);
            chmod(parent.fileSystemRepresentation, 0755);
        }
        chown(directory.fileSystemRepresentation, 501, 501);
        chmod(directory.fileSystemRepresentation, 0777);
    }
    return ok;
}

NSString *axs_dialmate_recordFormatDisplayName(AxsDialMateRecordFormat format) {
    switch (format) {
        case AxsDialMateRecordFormatSplitStereoMP3: return @"左右分轨 MP3";
        case AxsDialMateRecordFormatStereoWAV:      return @"立体声 WAV";
        case AxsDialMateRecordFormatStereoMP3:
        default:                                    return @"立体声 MP3";
    }
}

NSString *axs_dialmate_recordFormatFileExtension(AxsDialMateRecordFormat format) {
    switch (format) {
        case AxsDialMateRecordFormatStereoWAV: return @"wav";
        case AxsDialMateRecordFormatStereoMP3:
        case AxsDialMateRecordFormatSplitStereoMP3:
        default:                               return @"mp3";
    }
}

NSString *axs_dialmate_sanitizedRecordingFileComponent(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || !raw.length) return @"Unknown";
    NSMutableCharacterSet *illegal = [NSMutableCharacterSet characterSetWithCharactersInString:@"/\\:?%*|\"<> \t\r\n"];
    [illegal formUnionWithCharacterSet:[NSCharacterSet controlCharacterSet]];
    // Strip invisible Unicode BiDi formatting marks (e.g. U+202A/U+202C around phone numbers).
    [illegal addCharactersInRange:NSMakeRange(0x200E, 2)];
    [illegal addCharactersInRange:NSMakeRange(0x202A, 5)];
    [illegal addCharactersInRange:NSMakeRange(0x2066, 4)];
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:illegal];
    NSString *joined = [parts componentsJoinedByString:@"_"];
    while ([joined containsString:@"__"]) {
        joined = [joined stringByReplacingOccurrencesOfString:@"__" withString:@"_"];
    }
    joined = [joined stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"_."]];
    if (!joined.length) return @"Unknown";
    if (joined.length > 40) joined = [joined substringToIndex:40];
    return joined;
}

static BOOL axs_dialmate_isSupportedAudioFilename(NSString *name) {
    if (!name.length || [name hasPrefix:@"."]) return NO;
    NSString *ext = name.pathExtension.lowercaseString;
    return [ext isEqualToString:@"mp3"] || [ext isEqualToString:@"wav"] ||
           [ext isEqualToString:@"m4a"] || [ext isEqualToString:@"caf"];
}

static NSMutableDictionary<NSString *, NSDictionary *> *axs_dialmate_loadIndexMap(NSString *directory) {
    NSString *indexPath = axs_dialmate_recordIndexPathInDirectory(directory);
    NSArray *raw = [NSArray arrayWithContentsOfFile:indexPath];
    NSMutableDictionary<NSString *, NSDictionary *> *map = [NSMutableDictionary dictionary];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id entry in raw) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *fn = entry[@"fileName"];
            if ([fn isKindOfClass:[NSString class]] && fn.length) {
                map[fn] = entry;
            }
        }
    }
    return map;
}

static BOOL axs_dialmate_writeIndexMap(NSDictionary<NSString *, NSDictionary *> *map,
                                       NSString *directory,
                                       NSError **error) {
    if (!axs_dialmate_ensureRecordingsDirectoryAtPath(directory, error)) return NO;
    NSString *indexPath = axs_dialmate_recordIndexPathInDirectory(directory);
    NSArray<NSDictionary *> *arr = map.allValues ?: @[];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:arr
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data || ![data writeToFile:indexPath options:NSDataWritingAtomic error:error]) return NO;
    axs_dialmate_fixMobileOwnership(indexPath);
    chmod(indexPath.fileSystemRepresentation, 0666);
    return YES;
}

NSArray<AxsDialMateRecordingItem *> *axs_dialmate_loadRecordingItemsInDirectory(NSString *directory) {
    if (!directory.length) return @[];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:directory error:nil];
    if (!files.count) return @[];

    NSDictionary<NSString *, NSDictionary *> *indexMap = axs_dialmate_loadIndexMap(directory);
    NSMutableArray<AxsDialMateRecordingItem *> *items = [NSMutableArray array];

    for (NSString *name in files) {
        if (!axs_dialmate_isSupportedAudioFilename(name)) continue;
        NSString *fullPath = [directory stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:fullPath isDirectory:&isDir] || isDir) continue;

        NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
        unsigned long long size = attrs.fileSize;
        NSTimeInterval mtime = attrs.fileModificationDate ? attrs.fileModificationDate.timeIntervalSince1970 : 0;

        NSDictionary *meta = indexMap[name];
        AxsDialMateRecordingItem *item = meta
            ? [AxsDialMateRecordingItem axs_dialmate_itemFromDictionary:meta directory:directory]
            : nil;
        if (!item) {
            item = [[AxsDialMateRecordingItem alloc] init];
            item.fileName = name;
            item.filePath = fullPath;
            item.callerName = [name stringByDeletingPathExtension];
            item.phoneNumber = @"";
            item.direction = @"call";
            item.callSource = @"原生通话";
            NSString *ext = name.pathExtension.uppercaseString;
            item.formatLabel = [ext isEqualToString:@"MP3"] ? @"立体声 MP3"
                             : ([ext isEqualToString:@"WAV"] ? @"立体声 WAV" : ext);
            item.startedAt = mtime;
            item.duration = 0;
        }
        item.fileSize = size;
        if (item.startedAt <= 0) item.startedAt = mtime;
        [items addObject:item];
    }

    [items sortUsingComparator:^NSComparisonResult(AxsDialMateRecordingItem *a, AxsDialMateRecordingItem *b) {
        if (b.startedAt > a.startedAt) return NSOrderedDescending;
        if (b.startedAt < a.startedAt) return NSOrderedAscending;
        return [b.fileName localizedStandardCompare:a.fileName];
    }];
    return items;
}

NSArray<AxsDialMateRecordingItem *> *axs_dialmate_loadRecordingItems(void) {
    return axs_dialmate_loadRecordingItemsInDirectory(axs_dialmate_recordingsDirectory());
}

BOOL axs_dialmate_saveRecordingMetadataItem(AxsDialMateRecordingItem *item,
                                            NSString *directory,
                                            NSError **error) {
    if (!item || !item.fileName.length || !directory.length) return NO;
    NSMutableDictionary<NSString *, NSDictionary *> *map = axs_dialmate_loadIndexMap(directory);
    map[item.fileName] = [item axs_dialmate_toDictionary];
    return axs_dialmate_writeIndexMap(map, directory, error);
}

BOOL axs_dialmate_deleteRecordingItems(NSArray<AxsDialMateRecordingItem *> *items,
                                       NSString *directory,
                                       NSError **error) {
    if (!items.count || !directory.length) return YES;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableDictionary<NSString *, NSDictionary *> *map = axs_dialmate_loadIndexMap(directory);
    BOOL allOK = YES;
    for (AxsDialMateRecordingItem *item in items) {
        if (!item.fileName.length) continue;
        NSString *path = item.filePath.length ? item.filePath : [directory stringByAppendingPathComponent:item.fileName];
        if ([fm fileExistsAtPath:path]) {
            if (![fm removeItemAtPath:path error:error]) {
                allOK = NO;
            }
        }
        [map removeObjectForKey:item.fileName];
    }
    axs_dialmate_writeIndexMap(map, directory, nil);
    axs_dialmate_postDarwinNotify(AxsDialMateRecordListChangedNotify);
    return allOK;
}

BOOL axs_dialmate_isRecordingActive(NSTimeInterval *startedAtOut) {
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(AxsDialMateRecordStateTokenName, &token) == NOTIFY_STATUS_OK) {
        uint64_t state = 0;
        uint32_t st = notify_get_state(token, &state);
        notify_cancel(token);
        // Bit 1 marks that the daemon has published a valid state; bit 0 is active flag; upper bits store epoch seconds.
        if (st == NOTIFY_STATUS_OK && (state & 2ULL) != 0) {
            BOOL active = (state & 1ULL) != 0;
            uint64_t ts = (state >> 2);
            if (startedAtOut) *startedAtOut = active ? (NSTimeInterval)ts : 0;
            return active;
        }
    }
    NSDictionary *dict = axs_dialmate_readRecordingStateDictionary();
    BOOL active = [dict[@"active"] isKindOfClass:[NSNumber class]] && [dict[@"active"] boolValue];
    if (startedAtOut) {
        *startedAtOut = (active && [dict[@"startedAt"] isKindOfClass:[NSNumber class]])
            ? [dict[@"startedAt"] doubleValue] : 0;
    }
    return active;
}

NSDictionary *axs_dialmate_readRecordingStateDictionary(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:axs_dialmate_recordStatePath()];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static int axs_dialmate_persistentStateToken(void) {
    static int sToken = NOTIFY_TOKEN_INVALID;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(AxsDialMateRecordStateTokenName, &tok) == NOTIFY_STATUS_OK) {
            sToken = tok;
        }
    });
    return sToken;
}

void axs_dialmate_publishRecordingState(BOOL active,
                                        NSTimeInterval startedAt,
                                        NSString *callerName,
                                        NSString *phoneNumber,
                                        NSString *callSource) {
    // Keep the registration token alive for the lifetime of the publisher process so notifyd
    // retains the state value for sandboxed readers (e.g. InCallService) across UIDs.
    int token = axs_dialmate_persistentStateToken();
    if (token != NOTIFY_TOKEN_INVALID) {
        uint64_t ts = (active && startedAt > 0) ? (uint64_t)llround(startedAt) : 0;
        uint64_t packed = active ? ((ts << 2) | 3ULL) : 2ULL;
        notify_set_state(token, packed);
    }

    NSString *dir = axs_dialmate_recordingsDirectory();
    if (axs_dialmate_ensureRecordingsDirectoryAtPath(dir, nil)) {
        NSDictionary *payload = @{
            @"active": @(active),
            @"startedAt": @(active ? startedAt : 0),
            @"callerName": callerName ?: @"",
            @"phoneNumber": phoneNumber ?: @"",
            @"callSource": callSource ?: @"原生通话",
            @"updatedAt": @([NSDate date].timeIntervalSince1970),
        };
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:payload
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0
                                                                   error:nil];
        NSString *statePath = axs_dialmate_recordStatePath();
        if (data && [data writeToFile:statePath options:NSDataWritingAtomic error:nil]) {
            axs_dialmate_fixMobileOwnership(statePath);
            chmod(statePath.fileSystemRepresentation, 0666);
        }
    }
    axs_dialmate_postDarwinNotify(AxsDialMateRecordStateChangedNotify);
}

static void axs_dialmate_writeCommandPayload(NSString *callerName,
                                             NSString *phoneNumber,
                                             NSString *direction,
                                             NSString *callSource,
                                             AxsDialMateRecordFormat format,
                                             NSString *callUUID) {
    NSString *dir = axs_dialmate_recordingsDirectory();
    if (!axs_dialmate_ensureRecordingsDirectoryAtPath(dir, nil)) return;
    NSDictionary *payload = @{
        @"callerName": callerName ?: @"",
        @"phoneNumber": phoneNumber ?: @"",
        @"direction": direction ?: @"call",
        @"callSource": callSource ?: @"原生通话",
        @"format": @(format),
        @"callUUID": callUUID ?: @"",
        @"requestedAt": @([NSDate date].timeIntervalSince1970),
    };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:payload
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    NSString *cmdPath = axs_dialmate_recordCommandPath();
    if (data && [data writeToFile:cmdPath options:NSDataWritingAtomic error:nil]) {
        axs_dialmate_fixMobileOwnership(cmdPath);
        chmod(cmdPath.fileSystemRepresentation, 0666);
    }
}

void axs_dialmate_sendStartRecordingCommand(NSString *callerName,
                                            NSString *phoneNumber,
                                            NSString *direction,
                                            NSString *callSource,
                                            AxsDialMateRecordFormat format,
                                            NSString *callUUID) {
    axs_dialmate_writeCommandPayload(callerName, phoneNumber, direction, callSource, format, callUUID);
    axs_dialmate_postDarwinNotify(AxsDialMateRecordCmdStartNotify);
}

void axs_dialmate_sendStopRecordingCommand(void) {
    axs_dialmate_postDarwinNotify(AxsDialMateRecordCmdStopNotify);
}

void axs_dialmate_sendToggleRecordingCommand(NSString *callerName,
                                             NSString *phoneNumber,
                                             NSString *direction,
                                             NSString *callSource,
                                             AxsDialMateRecordFormat format,
                                             NSString *callUUID) {
    axs_dialmate_writeCommandPayload(callerName, phoneNumber, direction, callSource, format, callUUID);
    axs_dialmate_postDarwinNotify(AxsDialMateRecordCmdToggleNotify);
}

BOOL axs_dialmate_pingAudioServiceSync(NSTimeInterval timeoutSeconds) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    int token = NOTIFY_TOKEN_INVALID;
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    uint32_t reg = notify_register_dispatch(AxsDialMateRecordPongNotify.UTF8String, &token, q, ^(int t) {
        (void)t;
        dispatch_semaphore_signal(sem);
    });
    if (reg != NOTIFY_STATUS_OK) return NO;
    axs_dialmate_postDarwinNotify(AxsDialMateRecordCmdPingNotify);
    long waitResult = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(fmax(0.2, timeoutSeconds) * NSEC_PER_SEC)));
    notify_cancel(token);
    return waitResult == 0;
}

static int axs_dialmate_persistentUicacheStateToken(void) {
    static int sToken = NOTIFY_TOKEN_INVALID;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(AxsDialMateSystemUicacheStateTokenName, &tok) == NOTIFY_STATUS_OK) {
            sToken = tok;
        }
    });
    return sToken;
}

void axs_dialmate_publishUicacheState(AxsDialMateUicacheStatus status, uint64_t seq) {
    int token = axs_dialmate_persistentUicacheStateToken();
    if (token != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 4) | ((uint64_t)status & 0xFULL);
        notify_set_state(token, packed);
    }
    if (status == AxsDialMateUicacheStatusSucceeded || status == AxsDialMateUicacheStatusFailed) {
        axs_dialmate_postDarwinNotify(AxsDialMateSystemUicacheDoneNotify);
    }
}

BOOL axs_dialmate_readUicacheState(AxsDialMateUicacheStatus *statusOut, uint64_t *seqOut) {
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(AxsDialMateSystemUicacheStateTokenName, &token) != NOTIFY_STATUS_OK) {
        return NO;
    }
    uint64_t state = 0;
    uint32_t st = notify_get_state(token, &state);
    notify_cancel(token);
    if (st != NOTIFY_STATUS_OK) return NO;
    if (statusOut) *statusOut = (AxsDialMateUicacheStatus)(state & 0xFULL);
    if (seqOut) *seqOut = (state >> 4);
    return YES;
}

void axs_dialmate_sendUicacheCommand(void) {
    axs_dialmate_postDarwinNotify(AxsDialMateSystemCmdUicacheNotify);
}
