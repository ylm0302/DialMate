#pragma once

#import <Foundation/Foundation.h>
#import "../Sources/AxsDialMateRecordStore.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// Mixes two mono Int16 PCM files (downlink speaker + uplink microphone) into a stereo output file
// (MP3 via libmp3lame or lossless 16-bit WAV) and returns duration in seconds.
BOOL axs_dialmate_encodeStereoRecordingFromPCM(NSString * _Nullable downlinkPCMPath,
                                               NSString * _Nullable uplinkPCMPath,
                                               NSString *outputPath,
                                               int sampleRate,
                                               AxsDialMateRecordFormat format,
                                               NSString * _Nullable id3Title,
                                               NSString * _Nullable id3Artist,
                                               NSTimeInterval * _Nullable durationOut,
                                               NSError ** _Nullable error);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
