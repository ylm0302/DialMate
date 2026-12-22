#import "AxsDialMateGuardDatabase.h"
#import "AxsDialMateNumberSearch.h"
#import "AxsDialMatePaths.h"
#import <sqlite3.h>
#import <sys/stat.h>

static NSString * const AxsDialMateUserGuardDirectory = @"/var/mobile/Documents/DialMate/GuardDB";
static NSString * const AxsDialMateSharedGuardDirectory = @"/var/mobile/Media/Recordings/DialMate/GuardDB";
static NSString * const AxsDialMateSystemCallDirectoryPath = @"/var/mobile/Library/CallDirectory/CallDirectory.db";

@implementation AxsDialMateGuardMatch

- (instancetype)initWithLabel:(NSString *)label
               sourceBundleID:(NSString *)sourceBundleID
             databaseFileName:(NSString *)databaseFileName
               blockedByGuard:(BOOL)blockedByGuard {
    self = [super init];
    if (self) {
        _label = [label copy];
        _sourceBundleID = [sourceBundleID copy];
        _databaseFileName = [databaseFileName copy];
        _blockedByGuard = blockedByGuard;
    }
    return self;
}

@end

@interface AxsDialMateGuardDatabaseFileInfo ()
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSString *fullPath;
@property (nonatomic, copy) NSString *schemaName;
@property (nonatomic) BOOL readable;
@property (nonatomic) NSInteger recordCount;
@property (nonatomic) NSInteger blockingCount;
@property (nonatomic, copy) NSArray<NSString *> *sourceNames;
@end

@implementation AxsDialMateGuardDatabaseFileInfo
@end

@interface AxsDialMateGuardDatabaseStatus ()
@property (nonatomic) BOOL databaseReadable;
@property (nonatomic, copy) NSString *directoryPath;
@property (nonatomic, copy) NSString *databasePath;
@property (nonatomic) NSInteger extensionCount;
@property (nonatomic) NSInteger identificationCount;
@property (nonatomic) NSInteger blockingCount;
@property (nonatomic, copy) NSArray<NSString *> *extensionNames;
@property (nonatomic, copy) NSArray<AxsDialMateGuardDatabaseFileInfo *> *files;
@end

@implementation AxsDialMateGuardDatabaseStatus

- (NSString *)axs_dialmate_summaryText {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"本地数据库目录（直接放入 .db 文件即生效）：\n%@", self.directoryPath]];
    if (self.files.count == 0) {
        [lines addObject:@"\n当前目录及系统未发现可用数据库文件。"];
        [lines addObject:@"直接将管家 .db / .sqlite 文件拷贝至上述目录即可读取，无需在系统「设置 → 电话 → 来电阻止与身份识别」开启。"];
        return [lines componentsJoinedByString:@"\n"];
    }

    [lines addObject:[NSString stringWithFormat:@"\n已加载数据库：%lu 个（共 %ld 条标记 / %ld 条黑名单）",
                      (unsigned long)self.files.count, (long)self.identificationCount, (long)self.blockingCount]];
    for (AxsDialMateGuardDatabaseFileInfo *fi in self.files) {
        NSString *locTag = [fi.fullPath hasPrefix:self.directoryPath] ? @"本地目录"
                         : ([fi.fullPath isEqualToString:AxsDialMateSystemCallDirectoryPath] ? @"系统库" : @"插件目录");
        NSString *src = fi.sourceNames.count
            ? [NSString stringWithFormat:@" [%@]", [fi.sourceNames componentsJoinedByString:@"、"]]
            : @"";
        [lines addObject:[NSString stringWithFormat:@"• %@（%@ · %@）：%ld 条%@",
                          fi.fileName, locTag, fi.schemaName,
                          (long)(fi.recordCount + fi.blockingCount), src]];
    }
    if (self.identificationCount == 0 && self.blockingCount == 0) {
        [lines addObject:@"\n提示：请将包含号码标记表的 .db / .sqlite 文件直接放入上述目录（支持 CallDirectory、腾讯/360/百度管家及通用 phone+label 表结构），放置后立即自动识别，无需注销。"];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@end

NSString *axs_dialmate_guardDatabaseDirectory(void) {
    return AxsDialMateUserGuardDirectory;
}

BOOL axs_dialmate_ensureGuardDatabaseDirectory(NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    return [fm createDirectoryAtPath:AxsDialMateUserGuardDirectory
         withIntermediateDirectories:YES
                          attributes:@{NSFilePosixPermissions: @(0755)}
                               error:error];
}

static BOOL axs_dialmate_isSupportedDBFilename(NSString *name) {
    NSString *lower = name.lowercaseString;
    if ([lower hasPrefix:@"."]) return NO;
    return [lower hasSuffix:@".db"] || [lower hasSuffix:@".sqlite"] || [lower hasSuffix:@".sqlite3"];
}

NSArray<NSString *> *axs_dialmate_listGuardDatabaseFilesInDirectory(NSString *directory) {
    if (!directory.length) return @[];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:directory error:nil];
    if (!items.count) return @[];
    NSArray<NSString *> *sorted = [items sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (NSString *name in sorted) {
        if (!axs_dialmate_isSupportedDBFilename(name)) continue;
        NSString *full = [directory stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && !isDir && [fm isReadableFileAtPath:full]) {
            [result addObject:full];
        }
    }
    return result;
}

NSArray<NSString *> *axs_dialmate_allGuardDatabaseFiles(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. 优先读取用户直接放入 /var/mobile/Documents/DialMate/GuardDB/ 与共享目录的全部 .db/.sqlite 文件。
    for (NSString *p in axs_dialmate_listGuardDatabaseFilesInDirectory(AxsDialMateUserGuardDirectory)) {
        if (![paths containsObject:p]) [paths addObject:p];
    }
    for (NSString *p in axs_dialmate_listGuardDatabaseFilesInDirectory(AxsDialMateSharedGuardDirectory)) {
        if (![paths containsObject:p]) [paths addObject:p];
    }

    // 2. 次优读取插件自带/手动放入的 jbroot GuardDB 目录。
    NSString *jbGuardDir = axs_dialmate_resourcePath(@"/Library/Application Support/DialMate/GuardDB");
    for (NSString *p in axs_dialmate_listGuardDatabaseFilesInDirectory(jbGuardDir)) {
        if (![paths containsObject:p]) [paths addObject:p];
    }

    // 3. 兼容直接放在插件资源根目录的 guard_numbers.db。
    NSString *legacyCustom = axs_dialmate_resourcePath(@"/Library/Application Support/DialMate/guard_numbers.db");
    if (legacyCustom.length && [fm isReadableFileAtPath:legacyCustom] && ![paths containsObject:legacyCustom]) {
        [paths addObject:legacyCustom];
    }

    // 4. 自动兜底系统 CallDirectory.db（如果存在）。
    if ([fm isReadableFileAtPath:AxsDialMateSystemCallDirectoryPath] &&
        ![paths containsObject:AxsDialMateSystemCallDirectoryPath]) {
        [paths addObject:AxsDialMateSystemCallDirectoryPath];
    }
    return paths;
}

BOOL axs_dialmate_copySystemCallDirectoryToFolder(NSString **copiedPathOut, NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm isReadableFileAtPath:AxsDialMateSystemCallDirectoryPath]) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.guarddb" code:1
                                    userInfo:@{NSLocalizedDescriptionKey: @"未找到系统 CallDirectory.db 文件"}];
        }
        return NO;
    }
    if (!axs_dialmate_ensureGuardDatabaseDirectory(error)) return NO;
    NSString *dst = [AxsDialMateUserGuardDirectory stringByAppendingPathComponent:@"CallDirectory.db"];
    if ([fm fileExistsAtPath:dst]) {
        [fm removeItemAtPath:dst error:nil];
    }
    if (![fm copyItemAtPath:AxsDialMateSystemCallDirectoryPath toPath:dst error:error]) {
        return NO;
    }
    if (copiedPathOut) *copiedPathOut = dst;
    return YES;
}

NSString *axs_dialmate_friendlyGuardNameForBundleID(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || !bundleID.length) return @"本地号码库";
    NSString *lower = bundleID.lowercaseString;
    if ([lower containsString:@"tencent"] || [lower containsString:@"mqqsecure"] || [lower containsString:@"weishi"]) {
        return @"腾讯手机管家";
    }
    if ([lower containsString:@"qihoo"] || [lower containsString:@"360"]) {
        return @"360手机卫士";
    }
    if ([lower containsString:@"baidu"]) {
        return @"百度手机卫士";
    }
    if ([lower containsString:@"antifraud"] || [lower containsString:@"hicore"]) {
        return @"国家反诈中心";
    }
    if ([lower containsString:@"touchpal"] || [lower containsString:@"cootek"]) {
        return @"触宝电话";
    }
    if ([lower containsString:@"sogou"]) {
        return @"搜狗号码通";
    }
    if ([lower containsString:@"cmcc"] || [lower containsString:@"10086"]) {
        return @"中国移动高频防骚扰";
    }
    if ([lower containsString:@"telecom"] || [lower containsString:@"189"] || [lower containsString:@"tianyi"]) {
        return @"天翼防骚扰";
    }
    if ([lower containsString:@"unicom"] || [lower containsString:@"10010"]) {
        return @"联通来电管家";
    }
    return bundleID;
}

static void axs_dialmate_appendPositiveKey(NSMutableArray<NSNumber *> *keys, NSString *digits) {
    if (!digits.length || digits.length > 18) return;
    long long value = [digits longLongValue];
    if (value <= 0) return;
    NSNumber *num = @(value);
    if (![keys containsObject:num]) [keys addObject:num];
}

static void axs_dialmate_appendUniqueString(NSMutableArray<NSString *> *arr, NSString *val) {
    if (val.length && ![arr containsObject:val]) [arr addObject:val];
}

NSArray<NSNumber *> *axs_dialmate_guardLookupKeysForNumber(NSString *number) {
    NSString *norm = axs_dialmate_normalizedNumber(number);
    if (!norm.length) return @[];
    NSMutableArray<NSNumber *> *keys = [NSMutableArray array];

    if ([norm hasPrefix:@"+"]) {
        NSString *digits = [norm substringFromIndex:1];
        axs_dialmate_appendPositiveKey(keys, digits);
        if ([digits hasPrefix:@"86"] && digits.length > 2) {
            NSString *national = [digits substringFromIndex:2];
            axs_dialmate_appendPositiveKey(keys, national);
            if ([national hasPrefix:@"0"] && national.length > 1) {
                axs_dialmate_appendPositiveKey(keys, [@"86" stringByAppendingString:[national substringFromIndex:1]]);
            }
        }
        return keys;
    }

    if ([norm hasPrefix:@"00"] && norm.length > 2) {
        NSString *digits = [norm substringFromIndex:2];
        axs_dialmate_appendPositiveKey(keys, digits);
        if ([digits hasPrefix:@"86"] && digits.length > 2) {
            axs_dialmate_appendPositiveKey(keys, [digits substringFromIndex:2]);
        }
        return keys;
    }

    if ([norm hasPrefix:@"0"] && norm.length > 1) {
        NSString *noZero = [norm substringFromIndex:1];
        axs_dialmate_appendPositiveKey(keys, [@"86" stringByAppendingString:noZero]);
        axs_dialmate_appendPositiveKey(keys, [@"86" stringByAppendingString:norm]);
        axs_dialmate_appendPositiveKey(keys, noZero);
    } else {
        axs_dialmate_appendPositiveKey(keys, [@"86" stringByAppendingString:norm]);
        axs_dialmate_appendPositiveKey(keys, norm);
    }
    return keys;
}

NSArray<NSString *> *axs_dialmate_guardLookupStringsForNumber(NSString *number) {
    NSString *norm = axs_dialmate_normalizedNumber(number);
    if (!norm.length) return @[];
    NSMutableArray<NSString *> *vals = [NSMutableArray array];
    axs_dialmate_appendUniqueString(vals, norm);

    if ([norm hasPrefix:@"+86"] && norm.length > 3) {
        NSString *national = [norm substringFromIndex:3];
        axs_dialmate_appendUniqueString(vals, national);
        axs_dialmate_appendUniqueString(vals, [@"86" stringByAppendingString:national]);
        if (![national hasPrefix:@"0"] && national.length >= 9 && national.length <= 11 && ![national hasPrefix:@"1"]) {
            axs_dialmate_appendUniqueString(vals, [@"0" stringByAppendingString:national]);
        }
    } else if ([norm hasPrefix:@"0086"] && norm.length > 4) {
        NSString *national = [norm substringFromIndex:4];
        axs_dialmate_appendUniqueString(vals, national);
        axs_dialmate_appendUniqueString(vals, [@"+86" stringByAppendingString:national]);
        axs_dialmate_appendUniqueString(vals, [@"86" stringByAppendingString:national]);
    } else if (![norm hasPrefix:@"+"] && ![norm hasPrefix:@"00"]) {
        if ([norm hasPrefix:@"0"] && norm.length > 1) {
            NSString *noZero = [norm substringFromIndex:1];
            axs_dialmate_appendUniqueString(vals, [@"86" stringByAppendingString:noZero]);
            axs_dialmate_appendUniqueString(vals, [@"+86" stringByAppendingString:noZero]);
            axs_dialmate_appendUniqueString(vals, noZero);
        } else {
            axs_dialmate_appendUniqueString(vals, [@"86" stringByAppendingString:norm]);
            axs_dialmate_appendUniqueString(vals, [@"+86" stringByAppendingString:norm]);
        }
    }
    return vals;
}

static BOOL axs_dialmate_isSafeSQLIdentifier(NSString *ident) {
    if (!ident.length || ident.length > 128) return NO;
    for (NSUInteger i = 0; i < ident.length; i++) {
        unichar ch = [ident characterAtIndex:i];
        if (ch == '"' || ch == ';' || ch == '\0' || ch < 0x20) return NO;
    }
    return YES;
}

static NSInteger axs_dialmate_sqliteCount(sqlite3 *db, const char *sql) {
    sqlite3_stmt *stmt = NULL;
    NSInteger count = 0;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            count = (NSInteger)sqlite3_column_int64(stmt, 0);
        }
        sqlite3_finalize(stmt);
    }
    return count;
}

static NSArray<NSString *> *axs_dialmate_listTables(sqlite3 *db) {
    NSMutableArray<NSString *> *tables = [NSMutableArray array];
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';",
                           -1, &stmt, NULL) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *raw = sqlite3_column_text(stmt, 0);
            if (!raw) continue;
            NSString *name = [NSString stringWithUTF8String:(const char *)raw];
            if (axs_dialmate_isSafeSQLIdentifier(name)) [tables addObject:name];
        }
        sqlite3_finalize(stmt);
    }
    return tables;
}

static NSArray<NSString *> *axs_dialmate_columnsForTable(sqlite3 *db, NSString *table) {
    if (!axs_dialmate_isSafeSQLIdentifier(table)) return @[];
    NSMutableArray<NSString *> *cols = [NSMutableArray array];
    NSString *sql = [NSString stringWithFormat:@"PRAGMA table_info(\"%@\");", table];
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *raw = sqlite3_column_text(stmt, 1);
            if (!raw) continue;
            NSString *col = [NSString stringWithUTF8String:(const char *)raw];
            if (axs_dialmate_isSafeSQLIdentifier(col)) [cols addObject:col];
        }
        sqlite3_finalize(stmt);
    }
    return cols;
}

static NSString *axs_dialmate_findColumn(NSArray<NSString *> *cols, NSArray<NSString *> *candidates) {
    for (NSString *cand in candidates) {
        for (NSString *col in cols) {
            if ([col caseInsensitiveCompare:cand] == NSOrderedSame) return col;
        }
    }
    return nil;
}

static NSString *axs_dialmate_labelForNumericType(NSInteger code) {
    switch (code) {
        case 1: return @"骚扰电话";
        case 2: return @"诈骗电话";
        case 3: return @"广告骚扰";
        case 4: return @"中介电话";
        case 5: return @"保险骚扰";
        case 6: return @"金融诈骗";
        case 7: return @"网络电话";
        default: return code > 0 ? @"骚扰电话" : nil;
    }
}

static BOOL axs_dialmate_isCallDirectorySchema(NSArray<NSString *> *tables) {
    return [tables containsObject:@"PhoneNumber"] &&
           ([tables containsObject:@"PhoneNumberIdentificationEntry"] ||
            [tables containsObject:@"PhoneNumberBlockingEntry"]);
}

static AxsDialMateGuardMatch *axs_dialmate_lookupCallDirectory(sqlite3 *db,
                                                               NSArray<NSString *> *tables,
                                                               NSArray<NSNumber *> *keys,
                                                               NSString *fileName) {
    BOOL hasExt = [tables containsObject:@"Extension"];
    sqlite3_stmt *stmt = NULL;

    if ([tables containsObject:@"PhoneNumberIdentificationEntry"] && [tables containsObject:@"Label"]) {
        const char *sql = hasExt
            ? "SELECT l.localized_label, e.bundle_id "
              "FROM PhoneNumber p "
              "JOIN PhoneNumberIdentificationEntry ie ON ie.phone_number_id = p.id "
              "JOIN Label l ON l.id = ie.label_id "
              "LEFT JOIN Extension e ON e.id = ie.extension_id "
              "WHERE p.number = ?1 "
              "ORDER BY COALESCE(e.priority, 999) ASC LIMIT 8;"
            : "SELECT l.localized_label, '' "
              "FROM PhoneNumber p "
              "JOIN PhoneNumberIdentificationEntry ie ON ie.phone_number_id = p.id "
              "JOIN Label l ON l.id = ie.label_id "
              "WHERE p.number = ?1 LIMIT 8;";
        if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
            NSMutableArray<NSString *> *labels = [NSMutableArray array];
            NSString *firstBid = nil;
            for (NSNumber *key in keys) {
                sqlite3_reset(stmt);
                sqlite3_bind_int64(stmt, 1, [key longLongValue]);
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *lblRaw = sqlite3_column_text(stmt, 0);
                    const unsigned char *bidRaw = sqlite3_column_text(stmt, 1);
                    NSString *label = lblRaw ? [NSString stringWithUTF8String:(const char *)lblRaw] : nil;
                    NSString *bid = (bidRaw && bidRaw[0]) ? [NSString stringWithUTF8String:(const char *)bidRaw] : fileName;
                    if (label.length && ![labels containsObject:label]) {
                        [labels addObject:label];
                        if (!firstBid) firstBid = bid;
                    }
                }
                if (labels.count > 0) break;
            }
            sqlite3_finalize(stmt);
            if (labels.count > 0) {
                return [[AxsDialMateGuardMatch alloc] initWithLabel:[labels componentsJoinedByString:@" / "]
                                                     sourceBundleID:firstBid ?: fileName
                                                   databaseFileName:fileName
                                                     blockedByGuard:NO];
            }
        }
    }

    if ([tables containsObject:@"PhoneNumberBlockingEntry"]) {
        const char *blkSQL = hasExt
            ? "SELECT e.bundle_id FROM PhoneNumber p "
              "JOIN PhoneNumberBlockingEntry be ON be.phone_number_id = p.id "
              "LEFT JOIN Extension e ON e.id = be.extension_id "
              "WHERE p.number = ?1 ORDER BY COALESCE(e.priority, 999) ASC LIMIT 1;"
            : "SELECT '' FROM PhoneNumber p "
              "JOIN PhoneNumberBlockingEntry be ON be.phone_number_id = p.id "
              "WHERE p.number = ?1 LIMIT 1;";
        if (sqlite3_prepare_v2(db, blkSQL, -1, &stmt, NULL) == SQLITE_OK) {
            for (NSNumber *key in keys) {
                sqlite3_reset(stmt);
                sqlite3_bind_int64(stmt, 1, [key longLongValue]);
                if (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *bidRaw = sqlite3_column_text(stmt, 0);
                    NSString *bid = (bidRaw && bidRaw[0]) ? [NSString stringWithUTF8String:(const char *)bidRaw] : fileName;
                    sqlite3_finalize(stmt);
                    return [[AxsDialMateGuardMatch alloc] initWithLabel:@"骚扰电话（管家黑名单）"
                                                         sourceBundleID:bid
                                                       databaseFileName:fileName
                                                         blockedByGuard:YES];
                }
            }
            sqlite3_finalize(stmt);
        }
    }
    return nil;
}

static NSArray<NSDictionary *> *axs_dialmate_buildGenericQueryPlans(sqlite3 *db, NSArray<NSString *> *tables) {
    static NSArray<NSString *> *phoneCols;
    static NSArray<NSString *> *labelCols;
    static NSArray<NSString *> *typeCols;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        phoneCols = @[@"number", @"phone", @"phone_number", @"phonenumber", @"tel", @"telnum",
                      @"mobile", @"caller", @"caller_id", @"callerid", @"num",
                      @"znumber", @"zphone", @"zphonenumber"];
        labelCols = @[@"localized_label", @"label", @"tag_name", @"tagname", @"tag", @"mark_name",
                      @"markname", @"mark", @"remark", @"type_name", @"typename", @"category",
                      @"desc", @"description", @"name", @"title", @"zlabel", @"ztag", @"zname"];
        typeCols = @[@"tag_type", @"tagtype", @"mark_type", @"marktype", @"call_type", @"calltype",
                     @"type", @"category_id", @"label_id", @"ztype"];
    });

    NSMutableArray<NSDictionary *> *plans = [NSMutableArray array];
    for (NSString *table in tables) {
        NSArray<NSString *> *cols = axs_dialmate_columnsForTable(db, table);
        NSString *pCol = axs_dialmate_findColumn(cols, phoneCols);
        if (!pCol) continue;
        NSString *lCol = axs_dialmate_findColumn(cols, labelCols);
        NSString *tCol = axs_dialmate_findColumn(cols, typeCols);

        NSString *sql = nil;
        if (lCol && tCol) {
            sql = [NSString stringWithFormat:@"SELECT \"%@\", \"%@\" FROM \"%@\" WHERE \"%@\" = ?1 LIMIT 1;",
                   lCol, tCol, table, pCol];
        } else if (lCol) {
            sql = [NSString stringWithFormat:@"SELECT \"%@\", 0 FROM \"%@\" WHERE \"%@\" = ?1 LIMIT 1;",
                   lCol, table, pCol];
        } else if (tCol) {
            sql = [NSString stringWithFormat:@"SELECT '', \"%@\" FROM \"%@\" WHERE \"%@\" = ?1 LIMIT 1;",
                   tCol, table, pCol];
        } else {
            sql = [NSString stringWithFormat:@"SELECT '', 1 FROM \"%@\" WHERE \"%@\" = ?1 LIMIT 1;",
                   table, pCol];
        }
        [plans addObject:@{
            @"sql": sql,
            @"pureBlacklist": @(!lCol && !tCol),
        }];
    }
    return plans;
}

static AxsDialMateGuardMatch *axs_dialmate_lookupGenericGuardWithPlans(sqlite3 *db,
                                                                       NSArray<NSDictionary *> *plans,
                                                                       NSArray<NSNumber *> *intKeys,
                                                                       NSArray<NSString *> *strKeys,
                                                                       NSString *fileName) {
    for (NSDictionary *plan in plans) {
        NSString *sql = plan[@"sql"];
        BOOL pureBlacklist = [plan[@"pureBlacklist"] boolValue];
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) != SQLITE_OK) continue;

        AxsDialMateGuardMatch *found = nil;
        // 先用文本键匹配，再尝试整数键匹配（兼容 TEXT 与 INTEGER 号码列）。
        for (NSString *sKey in strKeys) {
            sqlite3_reset(stmt);
            sqlite3_bind_text(stmt, 1, sKey.UTF8String, -1, SQLITE_TRANSIENT);
            if (sqlite3_step(stmt) == SQLITE_ROW) {
                const unsigned char *lblRaw = sqlite3_column_text(stmt, 0);
                NSInteger typeCode = (NSInteger)sqlite3_column_int64(stmt, 1);
                NSString *label = (lblRaw && lblRaw[0]) ? [NSString stringWithUTF8String:(const char *)lblRaw] : nil;
                if (!label.length) label = axs_dialmate_labelForNumericType(typeCode);
                found = [[AxsDialMateGuardMatch alloc] initWithLabel:label ?: @"骚扰电话"
                                                      sourceBundleID:fileName
                                                    databaseFileName:fileName
                                                      blockedByGuard:pureBlacklist];
                break;
            }
        }
        if (!found) {
            for (NSNumber *iKey in intKeys) {
                sqlite3_reset(stmt);
                sqlite3_bind_int64(stmt, 1, [iKey longLongValue]);
                if (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *lblRaw = sqlite3_column_text(stmt, 0);
                    NSInteger typeCode = (NSInteger)sqlite3_column_int64(stmt, 1);
                    NSString *label = (lblRaw && lblRaw[0]) ? [NSString stringWithUTF8String:(const char *)lblRaw] : nil;
                    if (!label.length) label = axs_dialmate_labelForNumericType(typeCode);
                    found = [[AxsDialMateGuardMatch alloc] initWithLabel:label ?: @"骚扰电话"
                                                          sourceBundleID:fileName
                                                        databaseFileName:fileName
                                                          blockedByGuard:pureBlacklist];
                    break;
                }
            }
        }
        sqlite3_finalize(stmt);
        if (found) return found;
    }
    return nil;
}

@interface AxsDialMateGuardDBHandle : NSObject
@property (nonatomic) sqlite3 *db;
@property (nonatomic) time_t mtime;
@property (nonatomic) off_t size;
@property (nonatomic) NSTimeInterval lastStatAt;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSArray<NSString *> *tables;
@property (nonatomic) BOOL isCallDirectory;
@property (nonatomic, copy) NSArray<NSDictionary *> *genericPlans;
@end

@implementation AxsDialMateGuardDBHandle
- (void)dealloc {
    if (_db) {
        sqlite3_close(_db);
        _db = NULL;
    }
}
@end

static NSLock *axs_dialmate_guardPoolLock(void) {
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [[NSLock alloc] init];
    });
    return lock;
}

static NSMutableDictionary<NSString *, AxsDialMateGuardDBHandle *> *axs_dialmate_guardHandlePool(void) {
    static NSMutableDictionary<NSString *, AxsDialMateGuardDBHandle *> *pool;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        pool = [NSMutableDictionary dictionary];
    });
    return pool;
}

static NSArray<NSString *> *gCachedGuardDBFiles = nil;
static NSTimeInterval gCachedGuardDBFilesAt = 0;

static NSArray<NSString *> *axs_dialmate_cachedAllGuardDatabaseFiles(void) {
    NSLock *lock = axs_dialmate_guardPoolLock();
    [lock lock];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gCachedGuardDBFiles && (now - gCachedGuardDBFilesAt) < 3.0) {
        NSArray<NSString *> *res = gCachedGuardDBFiles;
        [lock unlock];
        return res;
    }
    [lock unlock];

    NSArray<NSString *> *fresh = axs_dialmate_allGuardDatabaseFiles();
    [lock lock];
    gCachedGuardDBFiles = [fresh copy];
    gCachedGuardDBFilesAt = [NSDate timeIntervalSinceReferenceDate];
    [lock unlock];
    return fresh;
}

static AxsDialMateGuardDBHandle *axs_dialmate_acquireHandleLocked(NSString *databasePath) {
    NSMutableDictionary<NSString *, AxsDialMateGuardDBHandle *> *pool = axs_dialmate_guardHandlePool();
    AxsDialMateGuardDBHandle *handle = pool[databasePath];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    if (handle) {
        if ((now - handle.lastStatAt) < 2.0) {
            return handle;
        }
        handle.lastStatAt = now;
        struct stat st;
        if (stat(databasePath.fileSystemRepresentation, &st) == 0 &&
            st.st_mtime == handle.mtime && st.st_size == handle.size) {
            return handle;
        }
        [pool removeObjectForKey:databasePath];
        handle = nil;
    }

    struct stat st;
    if (stat(databasePath.fileSystemRepresentation, &st) != 0) return nil;

    sqlite3 *db = NULL;
    if (sqlite3_open_v2(databasePath.fileSystemRepresentation, &db,
                        SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return nil;
    }
    sqlite3_busy_timeout(db, 150);

    NSArray<NSString *> *tables = axs_dialmate_listTables(db);
    BOOL isCallDir = axs_dialmate_isCallDirectorySchema(tables);
    NSArray<NSDictionary *> *plans = isCallDir ? @[] : axs_dialmate_buildGenericQueryPlans(db, tables);

    if (pool.count >= 8) {
        [pool removeAllObjects];
    }
    handle = [[AxsDialMateGuardDBHandle alloc] init];
    handle.db = db;
    handle.mtime = st.st_mtime;
    handle.size = st.st_size;
    handle.lastStatAt = now;
    handle.fileName = databasePath.lastPathComponent ?: @"guard.db";
    handle.tables = tables;
    handle.isCallDirectory = isCallDir;
    handle.genericPlans = plans;
    pool[databasePath] = handle;
    return handle;
}

AxsDialMateGuardMatch *axs_dialmate_lookupGuardNumberInDatabase(NSString *number, NSString *databasePath) {
    if (!databasePath.length) return nil;
    NSArray<NSNumber *> *intKeys = axs_dialmate_guardLookupKeysForNumber(number);
    NSArray<NSString *> *strKeys = axs_dialmate_guardLookupStringsForNumber(number);
    if (!intKeys.count && !strKeys.count) return nil;

    NSLock *lock = axs_dialmate_guardPoolLock();
    [lock lock];
    AxsDialMateGuardDBHandle *handle = axs_dialmate_acquireHandleLocked(databasePath);
    AxsDialMateGuardMatch *match = nil;
    if (handle && handle.db) {
        if (handle.isCallDirectory) {
            match = axs_dialmate_lookupCallDirectory(handle.db, handle.tables, intKeys, handle.fileName);
        }
        if (!match && handle.genericPlans.count > 0) {
            match = axs_dialmate_lookupGenericGuardWithPlans(handle.db, handle.genericPlans, intKeys, strKeys, handle.fileName);
        }
    }
    [lock unlock];
    return match;
}

AxsDialMateGuardMatch *axs_dialmate_lookupGuardNumberInDirectory(NSString *number, NSString *directory) {
    for (NSString *path in axs_dialmate_listGuardDatabaseFilesInDirectory(directory)) {
        AxsDialMateGuardMatch *m = axs_dialmate_lookupGuardNumberInDatabase(number, path);
        if (m) return m;
    }
    return nil;
}

static NSCache<NSString *, id> *axs_dialmate_guardResultCache(void) {
    static NSCache<NSString *, id> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 1024;
    });
    return cache;
}

static dispatch_queue_t axs_dialmate_guardLookupQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.nelson.dialmate.guard.lookup", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

void axs_dialmate_clearGuardLookupCache(void) {
    [axs_dialmate_guardResultCache() removeAllObjects];
    NSLock *lock = axs_dialmate_guardPoolLock();
    [lock lock];
    [axs_dialmate_guardHandlePool() removeAllObjects];
    gCachedGuardDBFiles = nil;
    gCachedGuardDBFilesAt = 0;
    [lock unlock];
}

AxsDialMateGuardMatch *axs_dialmate_cachedGuardLookup(NSString *number, BOOL *cacheHitOut) {
    NSString *norm = axs_dialmate_normalizedNumber(number);
    if (!norm.length) {
        if (cacheHitOut) *cacheHitOut = YES;
        return nil;
    }
    id cached = [axs_dialmate_guardResultCache() objectForKey:norm];
    if (cached) {
        if (cacheHitOut) *cacheHitOut = YES;
        return [cached isKindOfClass:[AxsDialMateGuardMatch class]] ? (AxsDialMateGuardMatch *)cached : nil;
    }
    if (cacheHitOut) *cacheHitOut = NO;
    return nil;
}

void axs_dialmate_lookupGuardNumberAsync(NSString *number,
                                         void (^completion)(AxsDialMateGuardMatch * _Nullable match)) {
    NSString *norm = axs_dialmate_normalizedNumber(number);
    if (!norm.length) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }
        return;
    }
    BOOL hit = NO;
    AxsDialMateGuardMatch *cached = axs_dialmate_cachedGuardLookup(norm, &hit);
    if (hit) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
        }
        return;
    }
    dispatch_async(axs_dialmate_guardLookupQueue(), ^{
        BOOL innerHit = NO;
        AxsDialMateGuardMatch *innerCached = axs_dialmate_cachedGuardLookup(norm, &innerHit);
        AxsDialMateGuardMatch *result = innerHit ? innerCached : axs_dialmate_lookupGuardNumber(norm);
        if (!innerHit) {
            [axs_dialmate_guardResultCache() setObject:(result ?: (id)[NSNull null]) forKey:norm];
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
        }
    });
}

AxsDialMateGuardMatch *axs_dialmate_lookupGuardNumber(NSString *number) {
    for (NSString *path in axs_dialmate_cachedAllGuardDatabaseFiles()) {
        AxsDialMateGuardMatch *match = axs_dialmate_lookupGuardNumberInDatabase(number, path);
        if (match) return match;
    }
    return nil;
}

static AxsDialMateGuardDatabaseFileInfo *axs_dialmate_inspectSingleDatabase(NSString *path) {
    AxsDialMateGuardDatabaseFileInfo *info = [[AxsDialMateGuardDatabaseFileInfo alloc] init];
    info.fileName = path.lastPathComponent ?: @"";
    info.fullPath = path ?: @"";
    info.schemaName = @"不可读";
    info.sourceNames = @[];

    sqlite3 *db = NULL;
    if (!path.length ||
        sqlite3_open_v2(path.fileSystemRepresentation, &db,
                        SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return info;
    }
    sqlite3_busy_timeout(db, 150);
    info.readable = YES;

    NSArray<NSString *> *tables = axs_dialmate_listTables(db);
    if (axs_dialmate_isCallDirectorySchema(tables)) {
        info.schemaName = @"CallDirectory";
        if ([tables containsObject:@"PhoneNumberIdentificationEntry"]) {
            info.recordCount = axs_dialmate_sqliteCount(db, "SELECT COUNT(*) FROM PhoneNumberIdentificationEntry;");
        }
        if ([tables containsObject:@"PhoneNumberBlockingEntry"]) {
            info.blockingCount = axs_dialmate_sqliteCount(db, "SELECT COUNT(*) FROM PhoneNumberBlockingEntry;");
        }
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        if ([tables containsObject:@"Extension"]) {
            sqlite3_stmt *stmt = NULL;
            if (sqlite3_prepare_v2(db, "SELECT bundle_id FROM Extension ORDER BY priority ASC;", -1, &stmt, NULL) == SQLITE_OK) {
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *raw = sqlite3_column_text(stmt, 0);
                    if (!raw) continue;
                    NSString *friendly = axs_dialmate_friendlyGuardNameForBundleID([NSString stringWithUTF8String:(const char *)raw]);
                    if (friendly.length && ![names containsObject:friendly]) [names addObject:friendly];
                }
                sqlite3_finalize(stmt);
            }
        }
        info.sourceNames = names;
    } else {
        info.schemaName = @"通用号码库";
        NSArray<NSString *> *phoneCols = @[@"number", @"phone", @"phone_number", @"phonenumber", @"tel", @"telnum",
                                           @"mobile", @"caller", @"caller_id", @"callerid", @"num",
                                           @"znumber", @"zphone", @"zphonenumber"];
        NSInteger total = 0;
        for (NSString *t in tables) {
            NSArray<NSString *> *cols = axs_dialmate_columnsForTable(db, t);
            if (axs_dialmate_findColumn(cols, phoneCols)) {
                NSString *sql = [NSString stringWithFormat:@"SELECT COUNT(*) FROM \"%@\";", t];
                total += axs_dialmate_sqliteCount(db, sql.UTF8String);
            }
        }
        info.recordCount = total;
    }
    sqlite3_close(db);
    return info;
}

static AxsDialMateGuardDatabaseStatus *axs_dialmate_buildStatusForPaths(NSArray<NSString *> *paths,
                                                                        NSString *directoryPath) {
    AxsDialMateGuardDatabaseStatus *status = [[AxsDialMateGuardDatabaseStatus alloc] init];
    status.directoryPath = directoryPath ?: AxsDialMateUserGuardDirectory;
    status.databasePath = paths.firstObject ?: status.directoryPath;

    NSMutableArray<AxsDialMateGuardDatabaseFileInfo *> *fileInfos = [NSMutableArray array];
    NSMutableArray<NSString *> *extNames = [NSMutableArray array];
    NSInteger idTotal = 0;
    NSInteger blkTotal = 0;

    for (NSString *p in paths) {
        AxsDialMateGuardDatabaseFileInfo *fi = axs_dialmate_inspectSingleDatabase(p);
        if (!fi.readable) continue;
        [fileInfos addObject:fi];
        idTotal += fi.recordCount;
        blkTotal += fi.blockingCount;
        for (NSString *n in fi.sourceNames) {
            if (![extNames containsObject:n]) [extNames addObject:n];
        }
    }

    status.files = fileInfos;
    status.databaseReadable = fileInfos.count > 0;
    status.identificationCount = idTotal;
    status.blockingCount = blkTotal;
    status.extensionNames = extNames;
    status.extensionCount = extNames.count;
    return status;
}

AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDatabaseAtPath(NSString *databasePath) {
    NSArray<NSString *> *paths = databasePath.length ? @[databasePath] : @[];
    return axs_dialmate_buildStatusForPaths(paths, databasePath.stringByDeletingLastPathComponent ?: AxsDialMateUserGuardDirectory);
}

AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDirectory(NSString *directory) {
    NSArray<NSString *> *paths = axs_dialmate_listGuardDatabaseFilesInDirectory(directory);
    return axs_dialmate_buildStatusForPaths(paths, directory);
}

AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDatabase(void) {
    axs_dialmate_ensureGuardDatabaseDirectory(nil);
    return axs_dialmate_buildStatusForPaths(axs_dialmate_allGuardDatabaseFiles(), AxsDialMateUserGuardDirectory);
}
