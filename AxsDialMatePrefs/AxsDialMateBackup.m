#import "AxsDialMateBackup.h"

static NSString * const AxsDialMateBackupErrorDomain = @"com.nelson.dialmate.backup";
static NSString * const AxsDialMateDefaultBackupDirectory = @"/var/mobile/Documents/DialMate/Backup";
static NSString * const AxsDialMateSingleBackupFileName = @"DialMate_Backup.plist";

NSString *axs_dialmate_backupDirectory(void) {
    return AxsDialMateDefaultBackupDirectory;
}

NSString *axs_dialmate_backupFileName(void) {
    return AxsDialMateSingleBackupFileName;
}

NSString *axs_dialmate_backupFileNameForDate(NSDate *date) {
    (void)date;
    return AxsDialMateSingleBackupFileName;
}

static BOOL axs_dialmate_isValidBackupDictionary(id candidate) {
    if (![candidate isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *dict = (NSDictionary *)candidate;
    for (id key in dict) {
        if (![key isKindOfClass:[NSString class]]) return NO;
    }
    return [NSPropertyListSerialization propertyList:dict
                                     isValidForFormat:NSPropertyListBinaryFormat_v1_0];
}

BOOL axs_dialmate_saveBackupDictionaryToDirectory(NSDictionary *settings,
                                                  NSString *directory,
                                                  NSString **savedPathOut,
                                                  NSError **error) {
    if (!axs_dialmate_isValidBackupDictionary(settings) || directory.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AxsDialMateBackupErrorDomain
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"当前配置数据格式无效或备份目录为空。"}];
        }
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:directory
       withIntermediateDirectories:YES
                        attributes:@{NSFilePosixPermissions: @(0755)}
                             error:error]) {
        return NO;
    }

    NSString *targetPath = [directory stringByAppendingPathComponent:AxsDialMateSingleBackupFileName];

    NSData *data = [NSPropertyListSerialization dataWithPropertyList:settings
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data || ![data writeToFile:targetPath options:NSDataWritingAtomic error:error]) {
        return NO;
    }

    // 清理早期版本遗留的多份带时间戳 DialMate_*.plist 备份，仅保留唯一覆盖文件。
    NSArray<NSString *> *existing = [fm contentsOfDirectoryAtPath:directory error:nil];
    for (NSString *name in existing) {
        if ([name isEqualToString:AxsDialMateSingleBackupFileName]) continue;
        if ([name hasPrefix:@"DialMate_"] && [name.pathExtension.lowercaseString isEqualToString:@"plist"]) {
            [fm removeItemAtPath:[directory stringByAppendingPathComponent:name] error:nil];
        }
    }

    if (savedPathOut) {
        *savedPathOut = targetPath;
    }
    return YES;
}

NSArray<NSString *> *axs_dialmate_listBackupFilesInDirectory(NSString *directory) {
    if (directory.length == 0) return @[];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:directory error:nil];
    if (items.count == 0) return @[];

    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *name in items) {
        if ([name hasPrefix:@"."]) continue;
        NSString *ext = name.pathExtension.lowercaseString;
        if (![ext isEqualToString:@"plist"] && ![ext isEqualToString:@"json"]) continue;
        NSString *fullPath = [directory stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:fullPath isDirectory:&isDir] && !isDir && [fm isReadableFileAtPath:fullPath]) {
            [paths addObject:fullPath];
        }
    }

    [paths sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSDate *dateA = [fm attributesOfItemAtPath:a error:nil].fileModificationDate ?: [NSDate distantPast];
        NSDate *dateB = [fm attributesOfItemAtPath:b error:nil].fileModificationDate ?: [NSDate distantPast];
        NSComparisonResult cmp = [dateB compare:dateA];
        if (cmp != NSOrderedSame) return cmp;
        return [b.lastPathComponent localizedStandardCompare:a.lastPathComponent];
    }];
    return paths;
}

NSDictionary *axs_dialmate_loadBackupDictionaryFromPath(NSString *filePath, NSError **error) {
    if (filePath.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AxsDialMateBackupErrorDomain
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"备份文件路径为空。"}];
        }
        return nil;
    }

    NSData *data = [NSData dataWithContentsOfFile:filePath options:0 error:error];
    if (!data) return nil;
    if (data.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AxsDialMateBackupErrorDomain
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey: @"配置文件为空，无法恢复。"}];
        }
        return nil;
    }

    NSError *plistError = nil;
    id decoded = [NSPropertyListSerialization propertyListWithData:data
                                                           options:NSPropertyListImmutable
                                                            format:NULL
                                                             error:&plistError];
    if (!decoded) {
        NSError *jsonError = nil;
        id jsonObj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (jsonObj) {
            decoded = jsonObj;
        }
    }

    if (!axs_dialmate_isValidBackupDictionary(decoded)) {
        if (error) {
            NSString *msg = @"所选文件不是有效的属性列表（.plist）配置字典，请确认备份文件未损坏。";
            *error = [NSError errorWithDomain:AxsDialMateBackupErrorDomain
                                         code:4
                                     userInfo:@{NSLocalizedDescriptionKey: msg}];
        }
        return nil;
    }
    return (NSDictionary *)decoded;
}
