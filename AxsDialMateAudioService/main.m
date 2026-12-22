#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import <errno.h>
#import <notify.h>
#import <objc/message.h>
#import <os/log.h>
#import <signal.h>
#import <spawn.h>
#import <stdio.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <unistd.h>
#import "../Sources/AxsDialMatePaths.h"
#import "../Sources/AxsDialMateRecordStore.h"
#import "AxsDialMateMP3Encoder.h"

extern char **environ;

static const AudioQueuePropertyID kAxsDialMateAQPropProcessTapObject = 'qtob'; // 0x71746f62
static const UInt32 kAxsDialMateAQFlagProcessTap = 0x800;
static const int kAxsDialMateSampleRate = 24000;

@interface ATAudioTapDescription : NSObject
- (instancetype)initTapInternalWithFormat:(AVAudioFormat *)format PIDs:(NSArray<NSNumber *> *)pids;
- (instancetype)initProcessTapInternalWithFormat:(AVAudioFormat *)format PID:(pid_t)pid;
@end

@interface ATAudioTap : NSObject
- (instancetype)initWithTapDescription:(ATAudioTapDescription *)tapDescription;
@end

typedef struct {
    FILE *fp;
    volatile uint64_t bytesWritten;
    volatile BOOL stopping;
} AxsDialMateStreamSink;

@interface AxsDialMateTapStream : NSObject {
    AudioQueueRef _queue;
    AudioQueueBufferRef _buffers[4];
    AxsDialMateStreamSink _sink;
    id _tapObject;
}
@property (nonatomic, copy) NSString *pcmPath;
@property (nonatomic, readonly) uint64_t bytesWritten;
- (BOOL)axs_dialmate_startWithTapPID:(pid_t)pid fallbackStandardMic:(BOOL)fallbackMic;
- (BOOL)axs_dialmate_startStandardMic;
- (void)axs_dialmate_stop;
@end

static void axs_dialmate_audioQueueCallback(void *inUserData,
                                            AudioQueueRef inAQ,
                                            AudioQueueBufferRef inBuffer,
                                            const AudioTimeStamp *inStartTime,
                                            UInt32 inNumPackets,
                                            const AudioStreamPacketDescription *inPacketDesc) {
    (void)inStartTime;
    (void)inNumPackets;
    (void)inPacketDesc;
    AxsDialMateStreamSink *sink = (AxsDialMateStreamSink *)inUserData;
    if (!sink || sink->stopping) return;
    if (sink->fp && inBuffer && inBuffer->mAudioData && inBuffer->mAudioDataByteSize > 0) {
        size_t written = fwrite(inBuffer->mAudioData, 1, inBuffer->mAudioDataByteSize, sink->fp);
        sink->bytesWritten += written;
    }
    if (!sink->stopping) {
        AudioQueueEnqueueBuffer(inAQ, inBuffer, 0, NULL);
    }
}

@implementation AxsDialMateTapStream

- (uint64_t)bytesWritten {
    return _sink.bytesWritten;
}

- (AudioStreamBasicDescription)axs_dialmate_pcmASBD {
    AudioStreamBasicDescription asbd = {0};
    asbd.mSampleRate = (Float64)kAxsDialMateSampleRate;
    asbd.mFormatID = kAudioFormatLinearPCM;
    asbd.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
    asbd.mChannelsPerFrame = 1;
    asbd.mBitsPerChannel = 16;
    asbd.mFramesPerPacket = 1;
    asbd.mBytesPerFrame = 2;
    asbd.mBytesPerPacket = 2;
    return asbd;
}

- (id)axs_dialmate_createTapObjectForPID:(pid_t)pid {
    Class descCls = NSClassFromString(@"ATAudioTapDescription");
    Class tapCls = NSClassFromString(@"ATAudioTap");
    if (!descCls || !tapCls) return nil;

    AVAudioFormat *tapFmt = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                             sampleRate:(double)kAxsDialMateSampleRate
                                                               channels:1
                                                            interleaved:YES];
    id desc = nil;
    if ([descCls instancesRespondToSelector:@selector(initTapInternalWithFormat:PIDs:)]) {
        desc = [[descCls alloc] initTapInternalWithFormat:tapFmt PIDs:@[@(pid)]];
    }
    if (!desc && [descCls instancesRespondToSelector:@selector(initProcessTapInternalWithFormat:PID:)]) {
        desc = [[descCls alloc] initProcessTapInternalWithFormat:tapFmt PID:pid];
    }
    if (!desc) return nil;
    return [[tapCls alloc] initWithTapDescription:desc];
}

- (BOOL)axs_dialmate_startQueueWithTap:(id)tapObject useTapFlag:(BOOL)useTapFlag {
    AudioStreamBasicDescription asbd = [self axs_dialmate_pcmASBD];
    UInt32 flags = useTapFlag ? kAxsDialMateAQFlagProcessTap : 0;
    AudioQueueRef q = NULL;
    OSStatus st = AudioQueueNewInput(&asbd, axs_dialmate_audioQueueCallback, &_sink,
                                     NULL, NULL, flags, &q);
    if (st != noErr || !q) {
        os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] AudioQueueNewInput failed: %d (tapFlag=%d)",
                     (int)st, useTapFlag);
        return NO;
    }

    if (tapObject) {
        st = AudioQueueSetProperty(q, kAxsDialMateAQPropProcessTapObject,
                                   (__bridge const void *)tapObject, sizeof(tapObject));
        if (st != noErr) {
            os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] AudioQueueSetProperty('qtob') failed: %d", (int)st);
            AudioQueueDispose(q, true);
            return NO;
        }
        _tapObject = tapObject;
    }

    for (int i = 0; i < 4; i++) {
        st = AudioQueueAllocateBuffer(q, 4096, &_buffers[i]);
        if (st != noErr || !_buffers[i]) {
            AudioQueueDispose(q, true);
            _tapObject = nil;
            return NO;
        }
        AudioQueueEnqueueBuffer(q, _buffers[i], 0, NULL);
    }

    st = AudioQueueStart(q, NULL);
    if (st != noErr) {
        os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] AudioQueueStart failed: %d", (int)st);
        AudioQueueDispose(q, true);
        _tapObject = nil;
        return NO;
    }
    _queue = q;
    return YES;
}

- (BOOL)axs_dialmate_startStandardMic {
    if (!self.pcmPath.length) return NO;
    memset(&_sink, 0, sizeof(_sink));
    _sink.fp = fopen(self.pcmPath.fileSystemRepresentation, "wb");
    if (!_sink.fp) return NO;
    if ([self axs_dialmate_startQueueWithTap:nil useTapFlag:NO]) {
        return YES;
    }
    fclose(_sink.fp);
    _sink.fp = NULL;
    return NO;
}

- (BOOL)axs_dialmate_startWithTapPID:(pid_t)pid fallbackStandardMic:(BOOL)fallbackMic {
    if (!self.pcmPath.length) return NO;
    memset(&_sink, 0, sizeof(_sink));
    _sink.fp = fopen(self.pcmPath.fileSystemRepresentation, "wb");
    if (!_sink.fp) return NO;

    id tap = [self axs_dialmate_createTapObjectForPID:pid];
    if (tap && [self axs_dialmate_startQueueWithTap:tap useTapFlag:YES]) {
        return YES;
    }
    if (fallbackMic && [self axs_dialmate_startQueueWithTap:nil useTapFlag:NO]) {
        os_log(OS_LOG_DEFAULT, "[DialMateAudio] Tap PID %d unavailable, fell back to standard mic input", pid);
        return YES;
    }

    fclose(_sink.fp);
    _sink.fp = NULL;
    return NO;
}

- (void)axs_dialmate_stop {
    _sink.stopping = YES;
    if (_queue) {
        AudioQueueStop(_queue, true);
        AudioQueueDispose(_queue, true);
        _queue = NULL;
    }
    _tapObject = nil;
    if (_sink.fp) {
        fflush(_sink.fp);
        fclose(_sink.fp);
        _sink.fp = NULL;
    }
}

- (void)dealloc {
    [self axs_dialmate_stop];
}

@end

static BOOL axs_dialmate_pcmHasAudioEnergy(NSString *path, int16_t *peakOut) {
    if (peakOut) *peakOut = 0;
    if (!path.length) return NO;
    FILE *fp = fopen(path.fileSystemRepresentation, "rb");
    if (!fp) return NO;
    int16_t buf[2048];
    int16_t peak = 0;
    size_t n = 0;
    while ((n = fread(buf, sizeof(int16_t), 2048, fp)) > 0) {
        for (size_t i = 0; i < n; i++) {
            int v = buf[i] < 0 ? -buf[i] : buf[i];
            if (v > peak) peak = (int16_t)v;
        }
        if (peak >= 200) break;
    }
    fclose(fp);
    if (peakOut) *peakOut = peak;
    return peak >= 32;
}

@interface AxsDialMateAudioDaemon : NSObject
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, strong) dispatch_queue_t systemQueue;
@property (nonatomic) BOOL uicacheRunning;
@property (nonatomic) uint64_t uicacheSeq;
@property (nonatomic) BOOL recording;
@property (nonatomic) NSTimeInterval startedAt;
@property (nonatomic, copy) NSString *callerName;
@property (nonatomic, copy) NSString *phoneNumber;
@property (nonatomic, copy) NSString *direction;
@property (nonatomic, copy) NSString *callSource;
@property (nonatomic) AxsDialMateRecordFormat format;
@property (nonatomic, strong) AxsDialMateTapStream *telephonyDownlinkStream; // PID -2 (cellular remote voice)
@property (nonatomic, strong) AxsDialMateTapStream *systemDownlinkStream;    // PID -1 (WeChat/VoIP/FaceTime speaker)
@property (nonatomic, strong) AxsDialMateTapStream *telephonyUplinkStream;   // PID -3 (cellular local mic)
@property (nonatomic, strong) AxsDialMateTapStream *micFallbackStream;       // StdMic (VoIP/CallKit local mic)
@end

@implementation AxsDialMateAudioDaemon

- (instancetype)init {
    self = [super init];
    if (self) {
        _workQueue = dispatch_queue_create("com.nelson.dialmate.audioservice.work", DISPATCH_QUEUE_SERIAL);
        _systemQueue = dispatch_queue_create("com.nelson.dialmate.audioservice.system", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)axs_dialmate_startWithCommandDict:(NSDictionary *)cmd {
    if (self.recording) return;
    NSString *dir = axs_dialmate_recordingsDirectory();
    NSError *dirErr = nil;
    if (!axs_dialmate_ensureRecordingsDirectoryAtPath(dir, &dirErr)) {
        os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] Failed creating recordings dir: %{public}@", dirErr);
        return;
    }

    self.callerName = [cmd[@"callerName"] isKindOfClass:[NSString class]] ? cmd[@"callerName"] : @"";
    self.phoneNumber = [cmd[@"phoneNumber"] isKindOfClass:[NSString class]] ? cmd[@"phoneNumber"] : @"";
    self.direction = [cmd[@"direction"] isKindOfClass:[NSString class]] ? cmd[@"direction"] : @"call";
    self.callSource = [cmd[@"callSource"] isKindOfClass:[NSString class]] ? cmd[@"callSource"] : @"原生通话";
    NSInteger fmtRaw = [cmd[@"format"] isKindOfClass:[NSNumber class]] ? [cmd[@"format"] integerValue] : 0;
    if (fmtRaw < 0 || fmtRaw > 2) fmtRaw = 0;
    self.format = (AxsDialMateRecordFormat)fmtRaw;

    BOOL isCellular = [self.callSource isEqualToString:@"原生通话"];
    NSString *token = [[NSUUID UUID] UUIDString];

    AxsDialMateTapStream *telDown = [[AxsDialMateTapStream alloc] init];
    telDown.pcmPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".tmp_%@_teldown.pcm", token]];
    AxsDialMateTapStream *sysDown = [[AxsDialMateTapStream alloc] init];
    sysDown.pcmPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".tmp_%@_sysdown.pcm", token]];
    AxsDialMateTapStream *telUp = [[AxsDialMateTapStream alloc] init];
    telUp.pcmPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".tmp_%@_telup.pcm", token]];
    AxsDialMateTapStream *mic = [[AxsDialMateTapStream alloc] init];
    mic.pcmPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".tmp_%@_mic.pcm", token]];

    // Cellular telephony uses CoreAudio non-intrusive process taps: PID -2 (downlink) + PID -3 (uplink).
    // VoIP / WeChat CallKit / FaceTime uses PID -1 (system downlink) + standard mic (avoid StdMic during cellular!).
    BOOL telDownOK = [telDown axs_dialmate_startWithTapPID:-2 fallbackStandardMic:NO];
    BOOL sysDownOK = [sysDown axs_dialmate_startWithTapPID:-1 fallbackStandardMic:NO];
    BOOL telUpOK = [telUp axs_dialmate_startWithTapPID:-3 fallbackStandardMic:NO];
    BOOL micOK = (!isCellular || !telUpOK) ? [mic axs_dialmate_startStandardMic] : NO;

    if (!telDownOK && !sysDownOK && !telUpOK && !micOK) {
        os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] No audio stream could start");
        unlink(telDown.pcmPath.fileSystemRepresentation);
        unlink(sysDown.pcmPath.fileSystemRepresentation);
        unlink(telUp.pcmPath.fileSystemRepresentation);
        unlink(mic.pcmPath.fileSystemRepresentation);
        axs_dialmate_publishRecordingState(NO, 0, nil, nil, nil);
        return;
    }

    self.telephonyDownlinkStream = telDownOK ? telDown : nil;
    self.systemDownlinkStream = sysDownOK ? sysDown : nil;
    self.telephonyUplinkStream = telUpOK ? telUp : nil;
    self.micFallbackStream = micOK ? mic : nil;
    if (!telDownOK) unlink(telDown.pcmPath.fileSystemRepresentation);
    if (!sysDownOK) unlink(sysDown.pcmPath.fileSystemRepresentation);
    if (!telUpOK) unlink(telUp.pcmPath.fileSystemRepresentation);
    if (!micOK) unlink(mic.pcmPath.fileSystemRepresentation);

    self.startedAt = [NSDate date].timeIntervalSince1970;
    self.recording = YES;
    axs_dialmate_publishRecordingState(YES, self.startedAt, self.callerName, self.phoneNumber, self.callSource);
    os_log(OS_LOG_DEFAULT, "[DialMateAudio] Started (telDown=%d sysDown=%d telUp=%d mic=%d cellular=%d fmt=%ld)",
           telDownOK, sysDownOK, telUpOK, micOK, isCellular, (long)self.format);
}

- (void)axs_dialmate_stopAndFinalize {
    if (!self.recording) {
        axs_dialmate_publishRecordingState(NO, 0, nil, nil, nil);
        return;
    }
    self.recording = NO;

    AxsDialMateTapStream *telDown = self.telephonyDownlinkStream;
    AxsDialMateTapStream *sysDown = self.systemDownlinkStream;
    AxsDialMateTapStream *telUp = self.telephonyUplinkStream;
    AxsDialMateTapStream *mic = self.micFallbackStream;
    self.telephonyDownlinkStream = nil;
    self.systemDownlinkStream = nil;
    self.telephonyUplinkStream = nil;
    self.micFallbackStream = nil;

    [telDown axs_dialmate_stop];
    [sysDown axs_dialmate_stop];
    [telUp axs_dialmate_stop];
    [mic axs_dialmate_stop];

    // Pick best downlink stream: prefer PID -2 (cellular telephony) when it has real audio energy, else PID -1.
    int16_t telDownPeak = 0, sysDownPeak = 0, telUpPeak = 0, micPeak = 0;
    BOOL telDownAudio = (telDown && telDown.bytesWritten > 0 && axs_dialmate_pcmHasAudioEnergy(telDown.pcmPath, &telDownPeak));
    BOOL sysDownAudio = (sysDown && sysDown.bytesWritten > 0 && axs_dialmate_pcmHasAudioEnergy(sysDown.pcmPath, &sysDownPeak));
    BOOL telUpAudio = (telUp && telUp.bytesWritten > 0 && axs_dialmate_pcmHasAudioEnergy(telUp.pcmPath, &telUpPeak));
    BOOL micAudio = (mic && mic.bytesWritten > 0 && axs_dialmate_pcmHasAudioEnergy(mic.pcmPath, &micPeak));

    NSString *downPath = nil;
    if (telDownAudio) downPath = telDown.pcmPath;
    else if (sysDownAudio) downPath = sysDown.pcmPath;
    else if (telDown && telDown.bytesWritten > 0) downPath = telDown.pcmPath;
    else if (sysDown && sysDown.bytesWritten > 0) downPath = sysDown.pcmPath;

    NSString *upPath = nil;
    if (telUpAudio) upPath = telUp.pcmPath;
    else if (micAudio) upPath = mic.pcmPath;
    else if (telUp && telUp.bytesWritten > 0) upPath = telUp.pcmPath;
    else if (mic && mic.bytesWritten > 0) upPath = mic.pcmPath;

    os_log(OS_LOG_DEFAULT, "[DialMateAudio] Streams bytes/peak: telDown=%llu/%d sysDown=%llu/%d telUp=%llu/%d mic=%llu/%d",
           telDown.bytesWritten, telDownPeak, sysDown.bytesWritten, sysDownPeak,
           telUp.bytesWritten, telUpPeak, mic.bytesWritten, micPeak);

    NSTimeInterval startedAt = self.startedAt;
    NSString *callerName = self.callerName ?: @"";
    NSString *phoneNumber = self.phoneNumber ?: @"";
    NSString *direction = self.direction ?: @"call";
    NSString *callSource = self.callSource ?: @"原生通话";
    AxsDialMateRecordFormat format = self.format;

    axs_dialmate_publishRecordingState(NO, 0, nil, nil, nil);

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    df.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *stamp = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:startedAt]];
    NSString *tag = axs_dialmate_sanitizedRecordingFileComponent(callerName.length ? callerName : phoneNumber);
    NSString *ext = axs_dialmate_recordFormatFileExtension(format);
    NSString *dir = axs_dialmate_recordingsDirectory();
    NSString *fileName = [NSString stringWithFormat:@"%@_%@.%@", stamp, tag, ext];
    NSString *outputPath = [dir stringByAppendingPathComponent:fileName];
    NSUInteger suffix = 1;
    NSFileManager *fm = [NSFileManager defaultManager];
    while ([fm fileExistsAtPath:outputPath] && suffix < 100) {
        fileName = [NSString stringWithFormat:@"%@_%@_%lu.%@", stamp, tag, (unsigned long)suffix, ext];
        outputPath = [dir stringByAppendingPathComponent:fileName];
        suffix++;
    }

    NSTimeInterval duration = 0;
    NSError *encErr = nil;
    NSString *id3Title = callerName.length ? callerName : (phoneNumber.length ? phoneNumber : @"DialMate Call");
    BOOL encoded = axs_dialmate_encodeStereoRecordingFromPCM(
        downPath, upPath, outputPath, kAxsDialMateSampleRate, format,
        id3Title, callSource, &duration, &encErr);

    if (telDown.pcmPath.length) unlink(telDown.pcmPath.fileSystemRepresentation);
    if (sysDown.pcmPath.length) unlink(sysDown.pcmPath.fileSystemRepresentation);
    if (telUp.pcmPath.length) unlink(telUp.pcmPath.fileSystemRepresentation);
    if (mic.pcmPath.length) unlink(mic.pcmPath.fileSystemRepresentation);

    if (encoded) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:outputPath error:nil];
        AxsDialMateRecordingItem *item = [[AxsDialMateRecordingItem alloc] init];
        item.fileName = fileName;
        item.filePath = outputPath;
        item.callerName = callerName;
        item.phoneNumber = phoneNumber;
        item.direction = direction;
        item.callSource = callSource;
        item.formatLabel = axs_dialmate_recordFormatDisplayName(format);
        item.startedAt = startedAt;
        item.duration = duration;
        item.fileSize = attrs.fileSize;
        axs_dialmate_saveRecordingMetadataItem(item, dir, nil);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)AxsDialMateRecordListChangedNotify, NULL, NULL, true);
        os_log(OS_LOG_DEFAULT, "[DialMateAudio] Saved %{public}@ (%.1fs, %llu bytes)",
               fileName, duration, item.fileSize);
    } else {
        os_log_error(OS_LOG_DEFAULT, "[DialMateAudio] Encode failed: %{public}@", encErr);
    }
}

- (NSDictionary *)axs_dialmate_readCommandDict {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:axs_dialmate_recordCommandPath()];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}

- (void)axs_dialmate_handleStart {
    dispatch_async(self.workQueue, ^{
        [self axs_dialmate_startWithCommandDict:[self axs_dialmate_readCommandDict]];
    });
}

- (void)axs_dialmate_handleStop {
    dispatch_async(self.workQueue, ^{
        [self axs_dialmate_stopAndFinalize];
    });
}

- (void)axs_dialmate_handleToggle {
    dispatch_async(self.workQueue, ^{
        if (self.recording) {
            [self axs_dialmate_stopAndFinalize];
        } else {
            [self axs_dialmate_startWithCommandDict:[self axs_dialmate_readCommandDict]];
        }
    });
}

static NSString *axs_dialmate_findExecutable(NSString *rootfsPath) {
    if (!rootfsPath.length) return nil;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *resolved = axs_dialmate_resourcePath(rootfsPath);
    if (resolved.length) [candidates addObject:resolved];
    NSString *jbFallback = [@"/var/jb" stringByAppendingPathComponent:rootfsPath];
    if (jbFallback.length && ![candidates containsObject:jbFallback]) [candidates addObject:jbFallback];
    if (![candidates containsObject:rootfsPath]) [candidates addObject:rootfsPath];
    for (NSString *path in candidates) {
        if (access(path.fileSystemRepresentation, X_OK) == 0) {
            return path;
        }
    }
    return nil;
}

static BOOL axs_dialmate_spawnWait(NSString *execPath, NSArray<NSString *> *args, int *exitCodeOut) {
    if (exitCodeOut) *exitCodeOut = -1;
    if (!execPath.length || access(execPath.fileSystemRepresentation, X_OK) != 0) return NO;
    size_t count = args.count;
    char **argv = calloc(count + 2, sizeof(char *));
    if (!argv) return NO;
    argv[0] = strdup(execPath.fileSystemRepresentation);
    for (size_t i = 0; i < count; i++) {
        argv[i + 1] = strdup(args[i].fileSystemRepresentation);
    }
    pid_t pid = 0;
    int spawnErr = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
    for (size_t i = 0; i < count + 1; i++) free(argv[i]);
    free(argv);
    if (spawnErr != 0) {
        os_log_error(OS_LOG_DEFAULT, "[DialMateSystem] posix_spawn(%{public}@) failed: %d", execPath, spawnErr);
        return NO;
    }
    int wstatus = 0;
    while (waitpid(pid, &wstatus, 0) < 0 && errno == EINTR) {}
    if (WIFEXITED(wstatus)) {
        int code = WEXITSTATUS(wstatus);
        if (exitCodeOut) *exitCodeOut = code;
        return code == 0;
    }
    os_log_error(OS_LOG_DEFAULT, "[DialMateSystem] %{public}@ terminated abnormally (status=0x%x)", execPath, wstatus);
    return NO;
}

static void axs_dialmate_ensureCoreServicesLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
    });
}

static NSString *axs_dialmate_findTrollStoreHelper(void) {
    axs_dialmate_ensureCoreServicesLoaded();
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    SEL proxySel = @selector(applicationProxyForIdentifier:);
    if (proxyCls && [proxyCls respondsToSelector:proxySel]) {
        for (NSString *bid in @[@"com.opa334.TrollStore", @"com.opa334.TrollStoreLite"]) {
            id proxy = ((id(*)(id, SEL, id))objc_msgSend)(proxyCls, proxySel, bid);
            if (proxy && [proxy respondsToSelector:@selector(bundleURL)]) {
                NSURL *url = ((id(*)(id, SEL))objc_msgSend)(proxy, @selector(bundleURL));
                if ([url isKindOfClass:[NSURL class]] && url.path.length) {
                    NSString *helper = [url.path stringByAppendingPathComponent:@"trollstorehelper"];
                    if (access(helper.fileSystemRepresentation, X_OK) == 0) {
                        return helper;
                    }
                }
            }
        }
    }
    NSString *bundleRoot = @"/var/containers/Bundle/Application";
    NSArray<NSString *> *uuids = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:bundleRoot error:nil];
    for (NSString *uuid in uuids) {
        NSString *dir = [bundleRoot stringByAppendingPathComponent:uuid];
        for (NSString *appName in @[@"TrollStore.app", @"TrollStoreLite.app"]) {
            NSString *helper = [[dir stringByAppendingPathComponent:appName] stringByAppendingPathComponent:@"trollstorehelper"];
            if (access(helper.fileSystemRepresentation, X_OK) == 0) {
                return helper;
            }
        }
    }
    return nil;
}

static BOOL axs_dialmate_rebuildLSFallback(void) {
    axs_dialmate_ensureCoreServicesLoaded();
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls || ![wsCls respondsToSelector:@selector(defaultWorkspace)]) return NO;
    id ws = ((id(*)(id, SEL))objc_msgSend)(wsCls, @selector(defaultWorkspace));
    SEL sel = @selector(_LSPrivateRebuildApplicationDatabasesForSystemApps:internal:user:);
    if (!ws || ![ws respondsToSelector:sel]) return NO;
    return ((BOOL(*)(id, SEL, BOOL, BOOL, BOOL))objc_msgSend)(ws, sel, YES, YES, NO);
}

- (void)axs_dialmate_handleUicache {
    dispatch_async(self.systemQueue, ^{
        if (self.uicacheRunning) return;
        self.uicacheRunning = YES;
        self.uicacheSeq += 1;
        uint64_t seq = self.uicacheSeq;
        axs_dialmate_publishUicacheState(AxsDialMateUicacheStatusRunning, seq);
        os_log(OS_LOG_DEFAULT, "[DialMateSystem] Starting icon cache rebuild (seq=%llu, uid=%d)", seq, geteuid());

        // Locate trollstorehelper before rebuilding LS database (which unregisters system-registered TS apps).
        NSString *tsHelperPath = axs_dialmate_findTrollStoreHelper();
        NSString *uicachePath = axs_dialmate_findExecutable(@"/usr/bin/uicache");
        NSString *killallPath = axs_dialmate_findExecutable(@"/usr/bin/killall");

        // Remove stale on-disk icon cache and reset iconservicesagent so it drops any open cache mapping.
        NSString *iconsCachePath = @"/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache/Library/Caches/com.apple.IconsCache";
        [[NSFileManager defaultManager] removeItemAtPath:iconsCachePath error:nil];
        if (killallPath.length) {
            (void)axs_dialmate_spawnWait(killallPath, @[@"-TERM", @"iconservicesagent"], NULL);
        }

        BOOL ok = NO;
        if (uicachePath.length) {
            int forceRC = -1;
            BOOL forceOK = axs_dialmate_spawnWait(uicachePath, @[@"-a", @"-f"], &forceRC);
            if (!forceOK) {
                os_log_error(OS_LOG_DEFAULT, "[DialMateSystem] uicache -a -f exited %d, trying LS fallback", forceRC);
                forceOK = axs_dialmate_rebuildLSFallback();
            }
            // On Procursus rootless/rootful, `uicache -a -f` returns early after rebuilding system apps
            // without re-registering jailbreak apps, so always follow with `uicache -a`.
            int allRC = -1;
            BOOL allOK = axs_dialmate_spawnWait(uicachePath, @[@"-a"], &allRC);
            ok = forceOK || allOK;
            os_log(OS_LOG_DEFAULT, "[DialMateSystem] uicache done (forceOK=%d rc=%d, allOK=%d rc=%d)",
                   forceOK, forceRC, allOK, allRC);
        } else {
            ok = axs_dialmate_rebuildLSFallback();
            os_log(OS_LOG_DEFAULT, "[DialMateSystem] uicache binary not found, LS fallback ok=%d", ok);
        }

        if (tsHelperPath.length) {
            int tsRC = -1;
            BOOL tsOK = axs_dialmate_spawnWait(tsHelperPath, @[@"refresh"], &tsRC);
            os_log(OS_LOG_DEFAULT, "[DialMateSystem] trollstorehelper refresh ok=%d rc=%d", tsOK, tsRC);
        }

        axs_dialmate_publishUicacheState(ok ? AxsDialMateUicacheStatusSucceeded : AxsDialMateUicacheStatusFailed, seq);
        self.uicacheRunning = NO;

        if (ok) {
            usleep(350000);
            NSString *sbreloadPath = axs_dialmate_findExecutable(@"/usr/bin/sbreload");
            if (sbreloadPath.length) {
                (void)axs_dialmate_spawnWait(sbreloadPath, @[], NULL);
            } else if (killallPath.length) {
                (void)axs_dialmate_spawnWait(killallPath, @[@"-TERM", @"SpringBoard"], NULL);
            }
        }
    });
}

@end

static AxsDialMateAudioDaemon *gDaemon = nil;

static void axs_dialmate_darwinCallback(CFNotificationCenterRef center, void *observer,
                                        CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)object; (void)info;
    NSString *notifyName = (__bridge NSString *)name;
    if ([notifyName isEqualToString:AxsDialMateRecordCmdStartNotify]) {
        [gDaemon axs_dialmate_handleStart];
    } else if ([notifyName isEqualToString:AxsDialMateRecordCmdStopNotify]) {
        [gDaemon axs_dialmate_handleStop];
    } else if ([notifyName isEqualToString:AxsDialMateRecordCmdToggleNotify]) {
        [gDaemon axs_dialmate_handleToggle];
    } else if ([notifyName isEqualToString:AxsDialMateRecordCmdPingNotify]) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)AxsDialMateRecordPongNotify, NULL, NULL, true);
    } else if ([notifyName isEqualToString:AxsDialMateSystemCmdUicacheNotify]) {
        [gDaemon axs_dialmate_handleUicache];
    }
}

static void axs_dialmate_handleSignal(int sig) {
    (void)sig;
    if (gDaemon) {
        dispatch_sync(gDaemon.workQueue, ^{
            [gDaemon axs_dialmate_stopAndFinalize];
        });
    }
    _exit(0);
}

int main(int argc, char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        gDaemon = [[AxsDialMateAudioDaemon alloc] init];
        axs_dialmate_ensureRecordingsDirectoryAtPath(axs_dialmate_recordingsDirectory(), nil);
        axs_dialmate_publishRecordingState(NO, 0, nil, nil, nil);

        signal(SIGTERM, axs_dialmate_handleSignal);
        signal(SIGINT, axs_dialmate_handleSignal);

        CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
        NSArray<NSString *> *names = @[
            AxsDialMateRecordCmdStartNotify,
            AxsDialMateRecordCmdStopNotify,
            AxsDialMateRecordCmdToggleNotify,
            AxsDialMateRecordCmdPingNotify,
            AxsDialMateSystemCmdUicacheNotify,
        ];
        for (NSString *n in names) {
            CFNotificationCenterAddObserver(center, NULL, axs_dialmate_darwinCallback,
                                            (__bridge CFStringRef)n, NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        }

        os_log(OS_LOG_DEFAULT, "[DialMateAudio] Service started (uid=%d)", geteuid());
        CFRunLoopRun();
    }
    return 0;
}
