#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AxsDialMateGuardMatch : NSObject
@property (nonatomic, copy, readonly, nullable) NSString *label;
@property (nonatomic, copy, readonly, nullable) NSString *sourceBundleID;
@property (nonatomic, copy, readonly, nullable) NSString *databaseFileName;
@property (nonatomic, readonly) BOOL blockedByGuard;
- (instancetype)initWithLabel:(NSString * _Nullable)label
               sourceBundleID:(NSString * _Nullable)sourceBundleID
             databaseFileName:(NSString * _Nullable)databaseFileName
               blockedByGuard:(BOOL)blockedByGuard;
@end

@interface AxsDialMateGuardDatabaseFileInfo : NSObject
@property (nonatomic, copy, readonly) NSString *fileName;
@property (nonatomic, copy, readonly) NSString *fullPath;
@property (nonatomic, copy, readonly) NSString *schemaName;
@property (nonatomic, readonly) BOOL readable;
@property (nonatomic, readonly) NSInteger recordCount;
@property (nonatomic, readonly) NSInteger blockingCount;
@property (nonatomic, copy, readonly) NSArray<NSString *> *sourceNames;
@end

@interface AxsDialMateGuardDatabaseStatus : NSObject
@property (nonatomic, readonly) BOOL databaseReadable;
@property (nonatomic, copy, readonly) NSString *directoryPath;
@property (nonatomic, copy, readonly) NSString *databasePath;
@property (nonatomic, readonly) NSInteger extensionCount;
@property (nonatomic, readonly) NSInteger identificationCount;
@property (nonatomic, readonly) NSInteger blockingCount;
@property (nonatomic, copy, readonly) NSArray<NSString *> *extensionNames;
@property (nonatomic, copy, readonly) NSArray<AxsDialMateGuardDatabaseFileInfo *> *files;
- (NSString *)axs_dialmate_summaryText;
@end

#ifdef __cplusplus
extern "C" {
#endif

NSString *axs_dialmate_guardDatabaseDirectory(void);
BOOL axs_dialmate_ensureGuardDatabaseDirectory(NSError **error);
NSArray<NSString *> *axs_dialmate_listGuardDatabaseFilesInDirectory(NSString *directory);
NSArray<NSString *> *axs_dialmate_allGuardDatabaseFiles(void);
BOOL axs_dialmate_copySystemCallDirectoryToFolder(NSString * _Nullable * _Nullable copiedPathOut, NSError **error);

NSArray<NSNumber *> *axs_dialmate_guardLookupKeysForNumber(NSString * _Nullable number);
NSArray<NSString *> *axs_dialmate_guardLookupStringsForNumber(NSString * _Nullable number);
AxsDialMateGuardMatch * _Nullable axs_dialmate_lookupGuardNumberInDatabase(NSString * _Nullable number,
                                                                           NSString *databasePath);
AxsDialMateGuardMatch * _Nullable axs_dialmate_lookupGuardNumberInDirectory(NSString * _Nullable number,
                                                                            NSString *directory);
AxsDialMateGuardMatch * _Nullable axs_dialmate_lookupGuardNumber(NSString * _Nullable number);
AxsDialMateGuardMatch * _Nullable axs_dialmate_cachedGuardLookup(NSString * _Nullable number, BOOL * _Nullable cacheHitOut);
void axs_dialmate_lookupGuardNumberAsync(NSString * _Nullable number,
                                         void (^completion)(AxsDialMateGuardMatch * _Nullable match));
void axs_dialmate_clearGuardLookupCache(void);
AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDatabaseAtPath(NSString *databasePath);
AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDirectory(NSString *directory);
AxsDialMateGuardDatabaseStatus *axs_dialmate_inspectGuardDatabase(void);
NSString *axs_dialmate_friendlyGuardNameForBundleID(NSString * _Nullable bundleID);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
