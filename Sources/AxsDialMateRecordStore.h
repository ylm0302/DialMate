#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const AxsDialMateRecordCmdStartNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordCmdStopNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordCmdToggleNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordToggleFromInCallNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordCmdPingNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordPongNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordStateChangedNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateRecordListChangedNotify;
FOUNDATION_EXPORT const char * const AxsDialMateRecordStateTokenName;
FOUNDATION_EXPORT NSString * const AxsDialMateSystemCmdUicacheNotify;
FOUNDATION_EXPORT NSString * const AxsDialMateSystemUicacheDoneNotify;
FOUNDATION_EXPORT const char * const AxsDialMateSystemUicacheStateTokenName;

typedef NS_ENUM(uint32_t, AxsDialMateUicacheStatus) {
    AxsDialMateUicacheStatusIdle = 0,
    AxsDialMateUicacheStatusRunning = 1,
    AxsDialMateUicacheStatusSucceeded = 2,
    AxsDialMateUicacheStatusFailed = 3,
};

typedef NS_ENUM(NSInteger, AxsDialMateRecordMode) {
    AxsDialMateRecordModeAuto = 0,
    AxsDialMateRecordModeManual = 1,
};

typedef NS_ENUM(NSInteger, AxsDialMateRecordFormat) {
    AxsDialMateRecordFormatStereoMP3 = 0,
    AxsDialMateRecordFormatSplitStereoMP3 = 1,
    AxsDialMateRecordFormatStereoWAV = 2,
};

typedef NS_ENUM(NSInteger, AxsDialMateRecordStatusIcon) {
    AxsDialMateRecordStatusIconMic = 0,
    AxsDialMateRecordStatusIconDot = 1,
};

typedef NS_ENUM(NSInteger, AxsDialMateRecordPhoneTabTarget) {
    AxsDialMateRecordPhoneTabVoicemail = 1,
    AxsDialMateRecordPhoneTabFavorites = 2,
};

@interface AxsDialMateRecordingItem : NSObject
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, copy) NSString *callerName;
@property (nonatomic, copy) NSString *phoneNumber;
@property (nonatomic, copy) NSString *direction;    // @"incoming" / @"outgoing" / @"call"
@property (nonatomic, copy) NSString *callSource;   // @"原生通话" / @"微信" / @"CallKit"
@property (nonatomic, copy) NSString *formatLabel;  // @"立体声 MP3" / @"左右分轨 MP3" / @"立体声 WAV"
@property (nonatomic) NSTimeInterval startedAt;
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) unsigned long long fileSize;

- (NSString *)axs_dialmate_displayTitle;
- (NSString *)axs_dialmate_directionBadge;
- (NSString *)axs_dialmate_formattedDuration;
- (NSString *)axs_dialmate_formattedFileSize;
- (NSString *)axs_dialmate_formattedDate;
- (NSDictionary *)axs_dialmate_toDictionary;
+ (nullable instancetype)axs_dialmate_itemFromDictionary:(NSDictionary *)dict
                                               directory:(NSString *)directory;
@end

#ifdef __cplusplus
extern "C" {
#endif

NSString *axs_dialmate_recordingsDirectory(void);
NSString *axs_dialmate_recordCommandPath(void);
NSString *axs_dialmate_recordStatePath(void);
NSString *axs_dialmate_recordIndexPathInDirectory(NSString *directory);
BOOL axs_dialmate_ensureRecordingsDirectoryAtPath(NSString *directory, NSError ** _Nullable error);

NSString *axs_dialmate_recordFormatDisplayName(AxsDialMateRecordFormat format);
NSString *axs_dialmate_recordFormatFileExtension(AxsDialMateRecordFormat format);
NSString *axs_dialmate_sanitizedRecordingFileComponent(NSString * _Nullable raw);

NSArray<AxsDialMateRecordingItem *> *axs_dialmate_loadRecordingItemsInDirectory(NSString *directory);
NSArray<AxsDialMateRecordingItem *> *axs_dialmate_loadRecordingItems(void);
BOOL axs_dialmate_saveRecordingMetadataItem(AxsDialMateRecordingItem *item,
                                            NSString *directory,
                                            NSError ** _Nullable error);
BOOL axs_dialmate_deleteRecordingItems(NSArray<AxsDialMateRecordingItem *> *items,
                                       NSString *directory,
                                       NSError ** _Nullable error);

// Cross-process recording control & state query (Darwin notify + shared plist)
BOOL axs_dialmate_isRecordingActive(NSTimeInterval * _Nullable startedAtOut);
NSDictionary * _Nullable axs_dialmate_readRecordingStateDictionary(void);
void axs_dialmate_publishRecordingState(BOOL active,
                                        NSTimeInterval startedAt,
                                        NSString * _Nullable callerName,
                                        NSString * _Nullable phoneNumber,
                                        NSString * _Nullable callSource);
void axs_dialmate_sendStartRecordingCommand(NSString * _Nullable callerName,
                                            NSString * _Nullable phoneNumber,
                                            NSString * _Nullable direction,
                                            NSString * _Nullable callSource,
                                            AxsDialMateRecordFormat format,
                                            NSString * _Nullable callUUID);
void axs_dialmate_sendStopRecordingCommand(void);
void axs_dialmate_sendToggleRecordingCommand(NSString * _Nullable callerName,
                                             NSString * _Nullable phoneNumber,
                                             NSString * _Nullable direction,
                                             NSString * _Nullable callSource,
                                             AxsDialMateRecordFormat format,
                                             NSString * _Nullable callUUID);
BOOL axs_dialmate_pingAudioServiceSync(NSTimeInterval timeoutSeconds);

// Cross-process icon cache rebuild control & state query (Darwin notify + notify_set_state)
void axs_dialmate_publishUicacheState(AxsDialMateUicacheStatus status, uint64_t seq);
BOOL axs_dialmate_readUicacheState(AxsDialMateUicacheStatus * _Nullable statusOut,
                                   uint64_t * _Nullable seqOut);
void axs_dialmate_sendUicacheCommand(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
