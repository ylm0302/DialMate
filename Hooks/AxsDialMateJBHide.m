#import "AxsDialMateConfig.h"
#import "AxsDialMatePreferences.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>
#import <substrate.h>
#import <sys/mount.h>
#import <sys/param.h>
#import <unistd.h>

#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN)
#endif
extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);

// 正式版在编译期移除日志及参数求值，避免启动和 URL 查询路径同步写盘。
#ifndef AXS_DIALMATE_JBHIDE_DIAGNOSTICS
#define AXS_DIALMATE_JBHIDE_DIAGNOSTICS 0
#endif
#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
static NSString * const AxsDialMateJBHideLogPath = @"/var/tmp/AxsJBHideDebug.log";
static void axs_dialmate_jbHideLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"HH:mm:ss.SSS";
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [fmt stringFromDate:[NSDate date]], msg];
    FILE *fp = fopen(AxsDialMateJBHideLogPath.fileSystemRepresentation, "a");
    if (fp) {
        fputs(line.fileSystemRepresentation, fp);
        fclose(fp);
    }
}

#else
#define axs_dialmate_jbHideLog(...) ((void)0)
#endif

static NSString * const AxsDialMateJBHideEnabledKey = @"jbHideEnabled";
static NSString * const AxsDialMateJBHideDisableInjectionKey = @"jbHideDisableInjection";
static NSString * const AxsDialMateJBHideBlockSchemesKey = @"jbHideBlockSchemes";
static NSString * const AxsDialMateJBHideFilterPluginsKey = @"jbHideFilterPlugins";
static NSString * const AxsDialMateJBHideBlockAllUserAppsKey = @"jbHideBlockAllUserApps";
static NSString * const AxsDialMateJBHideAppListKey = @"jbHideAppList";

static id (*axs_dialmate_origFBBootstrap)(id, SEL, id, BOOL, NSError **);
static id (*axs_dialmate_origRBExecuteLaunch)(id, SEL, id, NSError **);
static BOOL (*axs_dialmate_origLSCanOpenURL)(id, SEL, NSURL *, BOOL, BOOL, id, NSError **);
static NSDictionary *(*axs_dialmate_origLSResolveQueries)(id, SEL, NSSet *, id, NSError **);

#pragma mark - Config Helpers

static BOOL axs_dialmate_jbHideActive(void) {
    AxsDialMateConfig *config = AxsDialMateConfig.axs_dialmate_shared;
    return [config axs_dialmate_isEnabled] &&
           [config axs_dialmate_flagForKey:AxsDialMateJBHideEnabledKey defaultValue:NO];
}

static BOOL axs_dialmate_jbHideFlag(NSString *key, BOOL defaultValue) {
    return [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_flagForKey:key defaultValue:defaultValue];
}

static NSSet<NSString *> *axs_dialmate_excludedToolBundleIDs(void) {
    static NSSet<NSString *> *excluded;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excluded = [NSSet setWithArray:@[
            @"org.coolstar.SileoStore",
            @"xyz.willy.Zebra",
            @"com.tigisoftware.Filza",
            @"com.opa334.Dopamine",
            @"com.opa334.TrollStore",
            @"com.opa334.TrollStoreLite",
            @"com.ex.substitute",
            @"com.nelson.dialmate",
        ]];
    });
    return excluded;
}

static NSSet<NSString *> *axs_dialmate_blockedSchemes(void) {
    static NSSet<NSString *> *schemes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        schemes = [NSSet setWithArray:@[
            @"cydia",
            @"sileo",
            @"zbra",
            @"filza",
            @"icleaner",
            @"xina",
            @"santander",
            @"activator",
            @"installer",
            @"postbox",
            @"apt-repo",
            @"ssh",
            @"undecimus",
            @"checkra1n",
            @"dopamine",
            @"palera1n",
            @"boxsdk-810yk37nbrpwaee5907xc4iz8c1ay3my",
            @"db-lmvo0l08204d0a0",
            @"com.googleusercontent.apps.802910049260-0hf6uv6nsj21itl94v66tphcqnfl172r",
        ]];
    });
    return schemes;
}

static BOOL axs_dialmate_shouldHideForBundleID(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) {
        return NO;
    }
    if ([bundleID hasPrefix:@"com.apple."]) {
        return NO;
    }
    if ([axs_dialmate_excludedToolBundleIDs() containsObject:bundleID] ||
        [bundleID hasPrefix:@"com.roothide."]) {
        return NO;
    }
    if (axs_dialmate_jbHideFlag(AxsDialMateJBHideBlockAllUserAppsKey, NO)) {
        return YES;
    }
    id rawList = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_valueForKey:AxsDialMateJBHideAppListKey
                                                                    defaultValue:nil];
    if ([rawList isKindOfClass:[NSArray class]]) {
        return [(NSArray *)rawList containsObject:bundleID];
    }
    return NO;
}

#pragma mark - Path / Bundle Resolution (lsd)

static NSString *axs_dialmate_bundleContainerPathForExecutable(NSString *executablePath) {
    if (executablePath.length == 0) return nil;
    static NSString * const kAppContainerPrefix = @"/private/var/containers/Bundle/Application/";
    static NSString * const kVarAppContainerPrefix = @"/var/containers/Bundle/Application/";
    NSString *normalized = executablePath;
    if ([normalized hasPrefix:kVarAppContainerPrefix]) {
        normalized = [@"/private" stringByAppendingString:normalized];
    }
    if (![normalized hasPrefix:kAppContainerPrefix]) {
        return nil;
    }
    NSRange restRange = NSMakeRange(kAppContainerPrefix.length,
                                    normalized.length - kAppContainerPrefix.length);
    NSRange slash = [normalized rangeOfString:@"/" options:0 range:restRange];
    if (slash.location == NSNotFound) {
        return nil;
    }
    return [normalized substringToIndex:slash.location];
}

static BOOL axs_dialmate_isTrollStoreContainer(NSString *containerPath) {
    if (containerPath.length == 0) return NO;
    NSString *marker = [containerPath stringByAppendingPathComponent:@"_TrollStore"];
    return access(marker.fileSystemRepresentation, F_OK) == 0;
}

static BOOL axs_dialmate_isJailbreakOrTrollStorePath(NSString *path) {
    if (path.length == 0) return NO;
    if ([path containsString:@".jbroot-"] || [path containsString:@"/var/jb"]) {
        return YES;
    }
    NSString *container = axs_dialmate_bundleContainerPathForExecutable(path);
    if (container && axs_dialmate_isTrollStoreContainer(container)) {
        return YES;
    }
    struct statfs fs;
    if (statfs(path.fileSystemRepresentation, &fs) == 0) {
        if (strncmp(fs.f_mntonname, "/private/var", strlen("/private/var")) != 0 &&
            strncmp(fs.f_mntonname, "/System", strlen("/System")) != 0 &&
            strcmp(fs.f_mntonname, "/") != 0) {
            return YES;
        }
    }
    return NO;
}

static NSString *axs_dialmate_callerBundleIDFromXPC(id xpcConnection) {
    if (!xpcConnection || ![xpcConnection respondsToSelector:@selector(processIdentifier)]) {
        return nil;
    }
    pid_t pid = ((pid_t (*)(id, SEL))objc_msgSend)(xpcConnection, @selector(processIdentifier));
    if (pid <= 0) return nil;

    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
    memset(pathBuf, 0, sizeof(pathBuf));
    if (proc_pidpath(pid, pathBuf, sizeof(pathBuf)) <= 0) {
        return nil;
    }
    NSString *execPath = [NSString stringWithUTF8String:pathBuf];
    if (execPath.length == 0) return nil;

    static NSMutableDictionary<NSString *, NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    @synchronized (cache) {
        NSString *cached = cache[execPath];
        if (cached) {
            return cached.length > 0 ? cached : nil;
        }
    }

    // Do not hide jailbreak/TrollStore apps from themselves.
    NSString *container = axs_dialmate_bundleContainerPathForExecutable(execPath);
    if (container && axs_dialmate_isTrollStoreContainer(container)) {
        @synchronized (cache) {
            if (cache.count >= 256) [cache removeAllObjects];
            cache[execPath] = @"";
        }
        return nil;
    }

    NSString *bundleID = @"";
    NSRange appRange = [execPath rangeOfString:@".app/"];
    if (appRange.location != NSNotFound) {
        NSString *appPath = [execPath substringToIndex:appRange.location + 4];
        NSString *infoPath = [appPath stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        id bid = info[@"CFBundleIdentifier"];
        if ([bid isKindOfClass:[NSString class]]) {
            bundleID = bid;
        }
    }

    @synchronized (cache) {
        if (cache.count >= 256) [cache removeAllObjects];
        cache[execPath] = bundleID;
    }
    return bundleID.length > 0 ? bundleID : nil;
}

#pragma mark - Process Launch Hooks (SpringBoard / runningboardd)

static NSString *axs_dialmate_bundleIDFromIdentity(id identity) {
    if (!identity) return nil;
    SEL embeddedSel = @selector(embeddedApplicationIdentifier);
    if ([identity respondsToSelector:embeddedSel]) {
        id bid = ((id (*)(id, SEL))objc_msgSend)(identity, embeddedSel);
        if ([bid isKindOfClass:[NSString class]] && ((NSString *)bid).length > 0) {
            return bid;
        }
    }
    return nil;
}

#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
static BOOL axs_dialmate_isRootHideEnvironment(void) {
#ifdef THEOS_PACKAGE_SCHEME_ROOTHIDE
    return YES;
#else
    static BOOL isRootHide = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // RootHide Bootstrap 特征目录
        isRootHide = access("/var/mobile/Library/RootHide/cn.zqbb.inject.plist", F_OK) == 0;
    });
    return isRootHide;
#endif
}

#endif

static NSString * const AxsDialMateJBHideUseSafeModeEnvKey = @"jbHideUseSafeModeEnv";

static void axs_dialmate_applySafeModeToContext(id context, NSString *bundleID) {
    if (!context) return;
    if (([bundleID isEqualToString:@"com.icbc.iphoneclient"] &&
         axs_dialmate_jbHideFlag(@"jbHideICBCFixEnabled", YES)) ||
        ([bundleID isEqualToString:@"com.psbc.mobilebank"] &&
         axs_dialmate_jbHideFlag(@"jbHidePSBCFixEnabled", YES))) {
        return; // 银行专用模块需要正常注入，不能再施加 SafeMode。
    }
    // RootHide 的注入器不消费 _SafeMode/_MSSafeMode，这些变量会残留在目标进程环境里
    // 反而成为越狱检测证据；RootHide 已通过 cn.zqbb.inject.plist 对目标 App 禁注入。
    // 默认不再注入任何环境变量，除非 prefs 显式开启（传统 Substrate 环境可开）。
    if (!axs_dialmate_jbHideFlag(AxsDialMateJBHideUseSafeModeEnvKey, NO)) {
        axs_dialmate_jbHideLog(@"[SafeMode] 默认跳过环境变量注入（避免 getenv 检测暴露）");
        return;
    }
    SEL getEnvSel = @selector(environment);
    SEL setEnvSel = @selector(setEnvironment:);
    if (![context respondsToSelector:getEnvSel] || ![context respondsToSelector:setEnvSel]) {
        axs_dialmate_jbHideLog(@"[SafeMode] context 不响应 environment 选择器");
        return;
    }
    NSDictionary *env = ((id (*)(id, SEL))objc_msgSend)(context, getEnvSel);
    NSMutableDictionary *mutableEnv = env ? [env mutableCopy] : [NSMutableDictionary dictionary];
    if (![mutableEnv isKindOfClass:[NSMutableDictionary class]]) {
        axs_dialmate_jbHideLog(@"[SafeMode] env 类型异常跳过");
        return;
    }
    mutableEnv[@"_SafeMode"] = @"1";
    mutableEnv[@"_MSSafeMode"] = @"1";
    ((void (*)(id, SEL, id))objc_msgSend)(context, setEnvSel, [mutableEnv copy]);
    axs_dialmate_jbHideLog(@"[SafeMode] 已注入 _SafeMode/_MSSafeMode（prefs 显式开启）");
}

static id axs_dialmate_fbBootstrap(id self, SEL _cmd, id executionContext, BOOL synchronously, NSError **error) {
    @autoreleasepool {
        if (axs_dialmate_jbHideActive() &&
            axs_dialmate_jbHideFlag(AxsDialMateJBHideDisableInjectionKey, YES) &&
            executionContext &&
            [executionContext respondsToSelector:@selector(identity)]) {
            id identity = ((id (*)(id, SEL))objc_msgSend)(executionContext, @selector(identity));
            NSString *bundleID = axs_dialmate_bundleIDFromIdentity(identity);
            if (axs_dialmate_shouldHideForBundleID(bundleID)) {
                axs_dialmate_jbHideLog(@"[FB] 命中 %@ -> 隐藏", bundleID);
                axs_dialmate_applySafeModeToContext(executionContext, bundleID);
            } else {
                axs_dialmate_jbHideLog(@"[FB] 未命中 %@", bundleID);
            }
        }
    }
    return axs_dialmate_origFBBootstrap(self, _cmd, executionContext, synchronously, error);
}

static id axs_dialmate_rbExecuteLaunch(id self, SEL _cmd, id launchRequest, NSError **error) {
    @autoreleasepool {
        if (axs_dialmate_jbHideActive() &&
            axs_dialmate_jbHideFlag(AxsDialMateJBHideDisableInjectionKey, YES) &&
            launchRequest &&
            [launchRequest respondsToSelector:@selector(context)]) {
            id context = ((id (*)(id, SEL))objc_msgSend)(launchRequest, @selector(context));
            id identity = nil;
            if (context && [context respondsToSelector:@selector(identity)]) {
                identity = ((id (*)(id, SEL))objc_msgSend)(context, @selector(identity));
            }
            if (!identity && [launchRequest respondsToSelector:@selector(identity)]) {
                identity = ((id (*)(id, SEL))objc_msgSend)(launchRequest, @selector(identity));
            }
            NSString *bundleID = axs_dialmate_bundleIDFromIdentity(identity);
            axs_dialmate_jbHideLog(@"[RB] launch bundleID=%@", bundleID);
            if (axs_dialmate_shouldHideForBundleID(bundleID)) {
                axs_dialmate_jbHideLog(@"[RB] 命中 %@ -> 隐藏", bundleID);
                axs_dialmate_applySafeModeToContext(context, bundleID);
            }
        }
    }
    return axs_dialmate_origRBExecuteLaunch(self, _cmd, launchRequest, error);
}

#pragma mark - LaunchServices Hooks (lsd)

static BOOL axs_dialmate_lsCanOpenURL(id self, SEL _cmd, NSURL *url,
                                      BOOL publicSchemes, BOOL privateSchemes,
                                      id xpcConnection, NSError **error) {
    @autoreleasepool {
        if (axs_dialmate_jbHideActive() &&
            axs_dialmate_jbHideFlag(AxsDialMateJBHideBlockSchemesKey, YES) &&
            [url isKindOfClass:[NSURL class]]) {
            NSString *scheme = url.scheme.lowercaseString;
            if (scheme.length > 0 && [axs_dialmate_blockedSchemes() containsObject:scheme]) {
                NSString *callerBundleID = axs_dialmate_callerBundleIDFromXPC(xpcConnection);
                axs_dialmate_jbHideLog(@"[lsd] canOpenURL %@ caller=%@", scheme, callerBundleID);
                if (axs_dialmate_shouldHideForBundleID(callerBundleID)) {
                    axs_dialmate_jbHideLog(@"[lsd] 屏蔽 scheme %@ for %@", scheme, callerBundleID);
                    if (error) *error = nil;
                    return NO;
                }
            }
        }
    }
    return axs_dialmate_origLSCanOpenURL(self, _cmd, url, publicSchemes, privateSchemes, xpcConnection, error);
}

static NSDictionary *axs_dialmate_lsResolveQueries(id self, SEL _cmd, NSSet *queries,
                                                   id xpcConnection, NSError **error) {
    NSDictionary *result = axs_dialmate_origLSResolveQueries(self, _cmd, queries, xpcConnection, error);
    if (!result || ![result isKindOfClass:[NSDictionary class]]) {
        return result;
    }
    @autoreleasepool {
        if (!axs_dialmate_jbHideActive() ||
            !axs_dialmate_jbHideFlag(AxsDialMateJBHideFilterPluginsKey, YES)) {
            return result;
        }
        NSString *callerBundleID = axs_dialmate_callerBundleIDFromXPC(xpcConnection);
        if (!axs_dialmate_shouldHideForBundleID(callerBundleID)) {
            return result;
        }
        Class pluginQueryCls = NSClassFromString(@"LSPlugInQueryWithUnits");
        if (!pluginQueryCls) {
            return result;
        }
        NSMutableDictionary *mutableResult = nil;
        for (id query in queries) {
            if (![query isKindOfClass:pluginQueryCls]) continue;
            NSArray *items = result[query];
            if (![items isKindOfClass:[NSArray class]] || items.count == 0) continue;

            NSMutableIndexSet *dropIndexes = [NSMutableIndexSet indexSet];
            for (NSUInteger i = 0; i < items.count; i++) {
                id plugin = items[i];
                if (!plugin || ![plugin respondsToSelector:@selector(containingBundle)]) continue;
                id containingBundle = ((id (*)(id, SEL))objc_msgSend)(plugin, @selector(containingBundle));
                if (!containingBundle || ![containingBundle respondsToSelector:@selector(bundleURL)]) continue;
                NSURL *bundleURL = ((id (*)(id, SEL))objc_msgSend)(containingBundle, @selector(bundleURL));
                if ([bundleURL isKindOfClass:[NSURL class]] &&
                    axs_dialmate_isJailbreakOrTrollStorePath(bundleURL.path)) {
                    [dropIndexes addIndex:i];
                }
            }
            if (dropIndexes.count > 0) {
                if (!mutableResult) mutableResult = [result mutableCopy];
                NSMutableArray *filtered = [items mutableCopy];
                [filtered removeObjectsAtIndexes:dropIndexes];
                mutableResult[query] = filtered;
            }
        }
        return mutableResult ?: result;
    }
}

#pragma mark - Safe Hook Installer

static BOOL axs_dialmate_jbHideMethodMatches(Class cls, SEL selector, unsigned int expectedArgs) {
    if (!cls) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    return method && method_getNumberOfArguments(method) == expectedArgs + 2;
}

__attribute__((constructor)) static void axs_dialmate_initializeJBHide(void) {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        if ([bundleID isEqualToString:@"com.icbc.iphoneclient"] ||
            [bundleID isEqualToString:@"com.psbc.mobilebank"]) {
            extern void axs_dialmate_initializeBankJBHide(void);
            axs_dialmate_initializeBankJBHide();
            return;
        }
        NSString *processName = NSProcessInfo.processInfo.processName;
        BOOL debug = AXS_DIALMATE_JBHIDE_DIAGNOSTICS;
        if (debug) {
            axs_dialmate_jbHideLog(@"[init] 进程 %@ pid=%d RootHide=%d",
                                    processName, getpid(), axs_dialmate_isRootHideEnvironment());
        }
        if ([processName isEqualToString:@"SpringBoard"]) {
            (void)AxsDialMateConfig.axs_dialmate_shared;
            Class cls = objc_getClass("FBProcessManager");
            SEL sel = @selector(_bootstrapProcessWithExecutionContext:synchronously:error:);
            BOOL ok = axs_dialmate_jbHideMethodMatches(cls, sel, 3);
            if (debug) axs_dialmate_jbHideLog(@"[init] FBProcessManager hook install = %d", ok);
            if (ok) {
                MSHookMessageEx(cls, sel,
                                (IMP)axs_dialmate_fbBootstrap,
                                (IMP *)&axs_dialmate_origFBBootstrap);
            }
        } else if ([processName isEqualToString:@"runningboardd"]) {
            (void)AxsDialMateConfig.axs_dialmate_shared;
            Class cls = objc_getClass("RBProcessManager");
            SEL sel = @selector(executeLaunchRequest:withError:);
            BOOL ok = axs_dialmate_jbHideMethodMatches(cls, sel, 2);
            if (debug) axs_dialmate_jbHideLog(@"[init] RBProcessManager hook install = %d", ok);
            if (ok) {
                MSHookMessageEx(cls, sel,
                                (IMP)axs_dialmate_rbExecuteLaunch,
                                (IMP *)&axs_dialmate_origRBExecuteLaunch);
            }
        } else if ([processName isEqualToString:@"lsd"]) {
            (void)AxsDialMateConfig.axs_dialmate_shared;
            Class canOpenCls = objc_getClass("_LSCanOpenURLManager");
            SEL canOpenSel = @selector(canOpenURL:publicSchemes:privateSchemes:XPCConnection:error:);
            BOOL canOk = axs_dialmate_jbHideMethodMatches(canOpenCls, canOpenSel, 5);
            if (debug) axs_dialmate_jbHideLog(@"[init] _LSCanOpenURLManager hook install = %d", canOk);
            if (canOk) {
                MSHookMessageEx(canOpenCls, canOpenSel,
                                (IMP)axs_dialmate_lsCanOpenURL,
                                (IMP *)&axs_dialmate_origLSCanOpenURL);
            }
            Class queryCls = objc_getClass("_LSQueryContext");
            SEL querySel = @selector(_resolveQueries:XPCConnection:error:);
            BOOL queryOk = axs_dialmate_jbHideMethodMatches(queryCls, querySel, 3);
            if (debug) axs_dialmate_jbHideLog(@"[init] _LSQueryContext hook install = %d", queryOk);
            if (queryOk) {
                MSHookMessageEx(queryCls, querySel,
                                (IMP)axs_dialmate_lsResolveQueries,
                                (IMP *)&axs_dialmate_origLSResolveQueries);
            }
        }
    }
}
