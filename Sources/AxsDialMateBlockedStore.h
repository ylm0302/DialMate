#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const AxsDialMateBlockedListChangedNotify;

@interface AxsDialMateBlockedCallRecord : NSObject
@property (nonatomic, copy) NSString *recordID;
@property (nonatomic, copy) NSString *callUUID;
@property (nonatomic, copy) NSString *phoneNumber;
@property (nonatomic, copy) NSString *normalizedNumber;
@property (nonatomic, copy) NSString *location;
@property (nonatomic, copy) NSString *reasonTitle;
@property (nonatomic, copy) NSString *guardLabel;
@property (nonatomic, copy) NSString *guardSource;
@property (nonatomic) NSTimeInterval blockedAt;

- (NSString *)axs_dialmate_displayNumber;
- (NSString *)axs_dialmate_badgeSummary;
- (NSString *)axs_dialmate_formattedDate;
- (NSDictionary *)axs_dialmate_toDictionary;
+ (nullable instancetype)axs_dialmate_recordFromDictionary:(NSDictionary *)dict;
@end

#ifdef __cplusplus
extern "C" {
#endif

NSString *axs_dialmate_blockedStorePath(void);
NSArray<AxsDialMateBlockedCallRecord *> *axs_dialmate_loadBlockedCallRecords(void);
BOOL axs_dialmate_appendBlockedCallRecord(NSString * _Nullable callUUID,
                                          NSString * _Nullable phoneNumber,
                                          NSString * _Nullable location,
                                          NSString * _Nullable reasonTitle,
                                          NSString * _Nullable guardLabel,
                                          NSString * _Nullable guardSource,
                                          NSTimeInterval blockedAt);
BOOL axs_dialmate_deleteBlockedCallRecordWithID(NSString *recordID);
BOOL axs_dialmate_clearAllBlockedCallRecords(void);

// 快速内存缓存匹配（用于最近通话列表无卡顿显示 [已拦截 · 原因] 标记）。
AxsDialMateBlockedCallRecord * _Nullable axs_dialmate_findBlockedCallRecord(NSString * _Nullable callUUID,
                                                                             NSString * _Nullable phoneNumber,
                                                                             NSDate * _Nullable callDate);
void axs_dialmate_invalidateBlockedCallCache(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
