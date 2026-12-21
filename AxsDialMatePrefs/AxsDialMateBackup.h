#pragma once

#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *axs_dialmate_backupDirectory(void);
FOUNDATION_EXPORT NSString *axs_dialmate_backupFileName(void);
FOUNDATION_EXPORT NSString *axs_dialmate_backupFileNameForDate(NSDate *date);
FOUNDATION_EXPORT BOOL axs_dialmate_saveBackupDictionaryToDirectory(NSDictionary *settings,
                                                                    NSString *directory,
                                                                    NSString **savedPathOut,
                                                                    NSError **error);
FOUNDATION_EXPORT NSArray<NSString *> *axs_dialmate_listBackupFilesInDirectory(NSString *directory);
FOUNDATION_EXPORT NSDictionary *axs_dialmate_loadBackupDictionaryFromPath(NSString *filePath,
                                                                          NSError **error);
