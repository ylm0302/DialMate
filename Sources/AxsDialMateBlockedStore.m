#import "AxsDialMateBlockedStore.h"
#import "AxsDialMateNumberSearch.h"
#import <CoreFoundation/CoreFoundation.h>
#import <sys/stat.h>
#import <unistd.h>

NSString * const AxsDialMateBlockedListChangedNotify = @"com.nelson.dialmate.blocked.list-changed";

// 复用 MobilePhone.app 沙盒拥有读写权限的 /var/mobile/Media/Recordings/DialMate/ 目录，
// 确保 SpringBoard（写入）、MobilePhone（最近通话标记+拦截记录页）与 Settings（管理查看）均可读写。
static NSString * const AxsDialMateBlockedDirectory = @"/var/mobile/Media/Recordings/DialMate";
static NSString * const AxsDialMateBlockedFileName = @"blocked_calls.plist";
static const NSUInteger AxsDialMateMaxBlockedRecords = 500;

static NSString *axs_dialmate_comparableBlockedNumber(NSString *number) {
    NSString *norm = axs_dialmate_normalizedNumber(number);
    if (!norm.length) return @"";
    if ([norm hasPrefix:@"+86"] && norm.length > 3) {
        return [norm substringFromIndex:3];
    }
    if ([norm hasPrefix:@"0086"] && norm.length > 4) {
        return [norm substringFromIndex:4];
    }
    if ([norm hasPrefix:@"861"] && norm.length == 13) {
        return [norm substringFromIndex:2];
    }
    return norm;
}

static void axs_dialmate_postBlockedListChanged(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)AxsDialMateBlockedListChangedNotify,
                                         NULL, NULL, true);
}

static void axs_dialmate_fixMobileOwner(NSString *path) {
    if (!path.length || geteuid() != 0) return;
    chown(path.fileSystemRepresentation, 501, 501);
}

@implementation AxsDialMateBlockedCallRecord

- (NSString *)axs_dialmate_displayNumber {
    return self.phoneNumber.length ? self.phoneNumber : @"未知号码";
}

- (NSString *)axs_dialmate_badgeSummary {
    NSString *reason = self.reasonTitle.length ? self.reasonTitle : @"已拦截";
    if (self.guardLabel.length && ![self.guardLabel isEqualToString:reason] &&
        ![reason containsString:self.guardLabel]) {
        return [NSString stringWithFormat:@"已拦截 · %@（%@）", reason, self.guardLabel];
    }
    return [NSString stringWithFormat:@"已拦截 · %@", reason];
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
    NSDate *date = self.blockedAt > 0 ? [NSDate dateWithTimeIntervalSince1970:self.blockedAt] : [NSDate date];
    [lock lock];
    NSString *s = [fmt stringFromDate:date];
    [lock unlock];
    return s ?: @"";
}

- (NSDictionary *)axs_dialmate_toDictionary {
    return @{
        @"recordID": self.recordID ?: NSUUID.UUID.UUIDString,
        @"callUUID": self.callUUID ?: @"",
        @"phoneNumber": self.phoneNumber ?: @"",
        @"normalizedNumber": self.normalizedNumber ?: @"",
        @"location": self.location ?: @"",
        @"reasonTitle": self.reasonTitle ?: @"已拦截",
        @"guardLabel": self.guardLabel ?: @"",
        @"guardSource": self.guardSource ?: @"",
        @"blockedAt": @(self.blockedAt),
    };
}

+ (instancetype)axs_dialmate_recordFromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    AxsDialMateBlockedCallRecord *rec = [[AxsDialMateBlockedCallRecord alloc] init];
    rec.recordID = [dict[@"recordID"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"recordID"]).length
        ? dict[@"recordID"] : NSUUID.UUID.UUIDString;
    rec.callUUID = [dict[@"callUUID"] isKindOfClass:[NSString class]] ? dict[@"callUUID"] : @"";
    rec.phoneNumber = [dict[@"phoneNumber"] isKindOfClass:[NSString class]] ? dict[@"phoneNumber"] : @"";
    NSString *norm = [dict[@"normalizedNumber"] isKindOfClass:[NSString class]] ? dict[@"normalizedNumber"] : @"";
    rec.normalizedNumber = norm.length ? norm : axs_dialmate_comparableBlockedNumber(rec.phoneNumber);
    rec.location = [dict[@"location"] isKindOfClass:[NSString class]] ? dict[@"location"] : @"";
    rec.reasonTitle = [dict[@"reasonTitle"] isKindOfClass:[NSString class]] ? dict[@"reasonTitle"] : @"已拦截";
    rec.guardLabel = [dict[@"guardLabel"] isKindOfClass:[NSString class]] ? dict[@"guardLabel"] : @"";
    rec.guardSource = [dict[@"guardSource"] isKindOfClass:[NSString class]] ? dict[@"guardSource"] : @"";
    rec.blockedAt = [dict[@"blockedAt"] isKindOfClass:[NSNumber class]] ? [dict[@"blockedAt"] doubleValue] : 0;
    return rec;
}

@end

NSString *axs_dialmate_blockedStorePath(void) {
    return [AxsDialMateBlockedDirectory stringByAppendingPathComponent:AxsDialMateBlockedFileName];
}

static NSLock *axs_dialmate_blockedCacheLock(void) {
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [[NSLock alloc] init];
    });
    return lock;
}

static NSArray<AxsDialMateBlockedCallRecord *> *gBlockedCacheRecords = nil;
static NSDictionary<NSString *, AxsDialMateBlockedCallRecord *> *gBlockedCacheByUUID = nil;
static NSDictionary<NSString *, NSArray<AxsDialMateBlockedCallRecord *> *> *gBlockedCacheByNumber = nil;
static time_t gBlockedCacheMtime = -1;
static off_t gBlockedCacheSize = -1;
static NSTimeInterval gBlockedCacheCheckedAt = 0;

static void axs_dialmate_rebuildBlockedCacheLocked(NSArray<AxsDialMateBlockedCallRecord *> *records,
                                                   time_t mtime,
                                                   off_t size) {
    gBlockedCacheRecords = records ?: @[];
    NSMutableDictionary<NSString *, AxsDialMateBlockedCallRecord *> *byUUID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableArray<AxsDialMateBlockedCallRecord *> *> *byNum = [NSMutableDictionary dictionary];
    for (AxsDialMateBlockedCallRecord *r in gBlockedCacheRecords) {
        if (r.callUUID.length) {
            byUUID[r.callUUID.uppercaseString] = r;
        }
        NSString *key = r.normalizedNumber.length ? r.normalizedNumber : axs_dialmate_comparableBlockedNumber(r.phoneNumber);
        if (key.length) {
            NSMutableArray *list = byNum[key];
            if (!list) {
                list = [NSMutableArray array];
                byNum[key] = list;
            }
            [list addObject:r];
        }
    }
    gBlockedCacheByUUID = [byUUID copy];
    gBlockedCacheByNumber = [byNum copy];
    gBlockedCacheMtime = mtime;
    gBlockedCacheSize = size;
    gBlockedCacheCheckedAt = [NSDate timeIntervalSinceReferenceDate];
}

static NSArray<AxsDialMateBlockedCallRecord *> *axs_dialmate_readBlockedFileFromDisk(void) {
    NSString *path = axs_dialmate_blockedStorePath();
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) return @[];
    id obj = [NSPropertyListSerialization propertyListWithData:data
                                                       options:NSPropertyListImmutable
                                                        format:NULL
                                                         error:NULL];
    if (![obj isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<AxsDialMateBlockedCallRecord *> *records = [NSMutableArray array];
    for (id item in (NSArray *)obj) {
        AxsDialMateBlockedCallRecord *rec = [AxsDialMateBlockedCallRecord axs_dialmate_recordFromDictionary:item];
        if (rec) [records addObject:rec];
    }
    [records sortUsingComparator:^NSComparisonResult(AxsDialMateBlockedCallRecord *a, AxsDialMateBlockedCallRecord *b) {
        if (a.blockedAt > b.blockedAt) return NSOrderedAscending;
        if (a.blockedAt < b.blockedAt) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return records;
}

static BOOL axs_dialmate_writeBlockedRecordsToDisk(NSArray<AxsDialMateBlockedCallRecord *> *records) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:AxsDialMateBlockedDirectory
  withIntermediateDirectories:YES
                   attributes:@{NSFilePosixPermissions: @(0755)}
                        error:nil];
    axs_dialmate_fixMobileOwner(AxsDialMateBlockedDirectory);

    NSArray<AxsDialMateBlockedCallRecord *> *trimmed = records.count > AxsDialMateMaxBlockedRecords
        ? [records subarrayWithRange:NSMakeRange(0, AxsDialMateMaxBlockedRecords)]
        : records;
    NSMutableArray<NSDictionary *> *raw = [NSMutableArray arrayWithCapacity:trimmed.count];
    for (AxsDialMateBlockedCallRecord *rec in trimmed) {
        [raw addObject:[rec axs_dialmate_toDictionary]];
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:raw
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:NULL];
    if (!data) return NO;
    NSString *path = axs_dialmate_blockedStorePath();
    BOOL ok = [data writeToFile:path options:NSDataWritingAtomic error:NULL];
    if (ok) {
        chmod(path.fileSystemRepresentation, 0644);
        axs_dialmate_fixMobileOwner(path);
        struct stat st;
        time_t mt = 0;
        off_t sz = 0;
        if (stat(path.fileSystemRepresentation, &st) == 0) {
            mt = st.st_mtime;
            sz = st.st_size;
        }
        NSLock *lock = axs_dialmate_blockedCacheLock();
        [lock lock];
        axs_dialmate_rebuildBlockedCacheLocked(trimmed, mt, sz);
        [lock unlock];
        axs_dialmate_postBlockedListChanged();
    }
    return ok;
}

static void axs_dialmate_ensureBlockedCacheFreshLocked(void) {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gBlockedCacheRecords && (now - gBlockedCacheCheckedAt) < 1.0) {
        return;
    }
    gBlockedCacheCheckedAt = now;
    NSString *path = axs_dialmate_blockedStorePath();
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        if (!gBlockedCacheRecords || gBlockedCacheRecords.count > 0) {
            axs_dialmate_rebuildBlockedCacheLocked(@[], 0, 0);
        }
        return;
    }
    if (gBlockedCacheRecords && st.st_mtime == gBlockedCacheMtime && st.st_size == gBlockedCacheSize) {
        return;
    }
    NSArray<AxsDialMateBlockedCallRecord *> *records = axs_dialmate_readBlockedFileFromDisk();
    axs_dialmate_rebuildBlockedCacheLocked(records, st.st_mtime, st.st_size);
}

void axs_dialmate_invalidateBlockedCallCache(void) {
    NSLock *lock = axs_dialmate_blockedCacheLock();
    [lock lock];
    gBlockedCacheCheckedAt = 0;
    gBlockedCacheMtime = -1;
    gBlockedCacheSize = -1;
    [lock unlock];
}

NSArray<AxsDialMateBlockedCallRecord *> *axs_dialmate_loadBlockedCallRecords(void) {
    NSArray<AxsDialMateBlockedCallRecord *> *records = axs_dialmate_readBlockedFileFromDisk();
    struct stat st;
    time_t mt = 0;
    off_t sz = 0;
    if (stat(axs_dialmate_blockedStorePath().fileSystemRepresentation, &st) == 0) {
        mt = st.st_mtime;
        sz = st.st_size;
    }
    NSLock *lock = axs_dialmate_blockedCacheLock();
    [lock lock];
    axs_dialmate_rebuildBlockedCacheLocked(records, mt, sz);
    [lock unlock];
    return records;
}

BOOL axs_dialmate_appendBlockedCallRecord(NSString *callUUID,
                                          NSString *phoneNumber,
                                          NSString *location,
                                          NSString *reasonTitle,
                                          NSString *guardLabel,
                                          NSString *guardSource,
                                          NSTimeInterval blockedAt) {
    NSMutableArray<AxsDialMateBlockedCallRecord *> *records = [axs_dialmate_readBlockedFileFromDisk() mutableCopy];
    NSString *upperUUID = callUUID.length ? callUUID.uppercaseString : @"";
    if (upperUUID.length) {
        for (AxsDialMateBlockedCallRecord *existing in records) {
            if ([existing.callUUID.uppercaseString isEqualToString:upperUUID]) {
                return YES;
            }
        }
    }

    AxsDialMateBlockedCallRecord *rec = [[AxsDialMateBlockedCallRecord alloc] init];
    rec.recordID = NSUUID.UUID.UUIDString;
    rec.callUUID = upperUUID;
    rec.phoneNumber = phoneNumber ?: @"";
    rec.normalizedNumber = axs_dialmate_comparableBlockedNumber(phoneNumber);
    rec.location = location ?: @"";
    rec.reasonTitle = reasonTitle.length ? reasonTitle : @"骚扰拦截";
    rec.guardLabel = guardLabel ?: @"";
    rec.guardSource = guardSource ?: @"";
    rec.blockedAt = blockedAt > 0 ? blockedAt : [NSDate date].timeIntervalSince1970;

    [records insertObject:rec atIndex:0];
    return axs_dialmate_writeBlockedRecordsToDisk(records);
}

BOOL axs_dialmate_deleteBlockedCallRecordWithID(NSString *recordID) {
    if (!recordID.length) return NO;
    NSMutableArray<AxsDialMateBlockedCallRecord *> *records = [axs_dialmate_readBlockedFileFromDisk() mutableCopy];
    NSUInteger before = records.count;
    NSPredicate *pred = [NSPredicate predicateWithBlock:^BOOL(AxsDialMateBlockedCallRecord *rec, NSDictionary *b) {
        (void)b;
        return ![rec.recordID isEqualToString:recordID];
    }];
    [records filterUsingPredicate:pred];
    if (records.count == before) return NO;
    return axs_dialmate_writeBlockedRecordsToDisk(records);
}

BOOL axs_dialmate_clearAllBlockedCallRecords(void) {
    return axs_dialmate_writeBlockedRecordsToDisk(@[]);
}

AxsDialMateBlockedCallRecord *axs_dialmate_findBlockedCallRecord(NSString *callUUID,
                                                                 NSString *phoneNumber,
                                                                 NSDate *callDate) {
    NSLock *lock = axs_dialmate_blockedCacheLock();
    [lock lock];
    axs_dialmate_ensureBlockedCacheFreshLocked();

    AxsDialMateBlockedCallRecord *found = nil;
    if (callUUID.length) {
        found = gBlockedCacheByUUID[callUUID.uppercaseString];
    }
    if (!found && phoneNumber.length) {
        NSString *key = axs_dialmate_comparableBlockedNumber(phoneNumber);
        NSArray<AxsDialMateBlockedCallRecord *> *candidates = key.length ? gBlockedCacheByNumber[key] : nil;
        if (candidates.count > 0) {
            if (callDate) {
                NSTimeInterval targetTs = callDate.timeIntervalSince1970;
                NSTimeInterval bestDelta = 45.0; // 允许来电响铃到写入通话记录的时间差（±45秒）
                for (AxsDialMateBlockedCallRecord *cand in candidates) {
                    NSTimeInterval delta = fabs(cand.blockedAt - targetTs);
                    if (delta <= bestDelta) {
                        bestDelta = delta;
                        found = cand;
                    }
                }
            }
        }
    }
    [lock unlock];
    return found;
}
