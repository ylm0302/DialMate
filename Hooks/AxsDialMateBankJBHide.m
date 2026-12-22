#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <stdatomic.h>
#import <unistd.h>
#import "AxsDialMateConfig.h"

// 正式版不生成诊断日志、日志参数或调用计数。调试时显式传入 -DAXS_DIALMATE_JBHIDE_DIAGNOSTICS=1。
#ifndef AXS_DIALMATE_JBHIDE_DIAGNOSTICS
#define AXS_DIALMATE_JBHIDE_DIAGNOSTICS 0
#endif

static BOOL AxsDialMateICBCFixInstalled = NO;
#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
static atomic_uint AxsDialMateICBCFixCalls = 0;
#endif
static BOOL (*axs_dialmate_icbcfix_originalResult)(id, SEL);

typedef struct {
    const char *className;
    const char *selectorName;
    BOOL classMethod;
    SEL selector;
    BOOL (*original)(id, SEL);
    BOOL installed;
#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
    atomic_uint calls;
#endif
} AxsDialMatePSBCJBHideMethod;

static AxsDialMatePSBCJBHideMethod AxsDialMatePSBCJBHideMethods[] = {
    {.className="YBDeviceManager", .selectorName="strongJailBreak"},
    {.className="YBDeviceManager", .selectorName="isBreak"},
    {.className="Jailbreak", .selectorName="isJailbroken1", .classMethod=YES},
    {.className="Jailbreak", .selectorName="isJailbroken2", .classMethod=YES},
    {.className="Jailbreak", .selectorName="isJailbroken3", .classMethod=YES},
    {.className="Jailbreak", .selectorName="isJailbroken4", .classMethod=YES},
};

static BOOL axs_dialmate_bankJBHide_enabled(NSString *key) {
    // 同一次判定只取一份不可变快照，避免重复原子属性访问及跨快照混读。
    NSDictionary *snapshot = [AxsDialMateConfig.axs_dialmate_shared axs_dialmate_snapshot];
    id enabled = snapshot[@"enabled"];
    id hide = snapshot[@"jbHideEnabled"];
    id bank = snapshot[key];
    return [enabled isKindOfClass:NSNumber.class] && [enabled boolValue] &&
        [hide isKindOfClass:NSNumber.class] && [hide boolValue] &&
        (![bank isKindOfClass:NSNumber.class] || [bank boolValue]);
}

#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
static void axs_dialmate_icbcfix_log(NSString *message) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"AxsDialMateBankJBHide.log"];
    FILE *file = fopen(path.fileSystemRepresentation, "a");
    if (!file) return;
    fprintf(file, "%s\n", message.UTF8String);
    fclose(file);
}

#else
#define axs_dialmate_icbcfix_log(...) ((void)0)
#endif

static BOOL axs_dialmate_icbcfix_jailbreakResult(id self, SEL selector) {
    if (!axs_dialmate_bankJBHide_enabled(@"jbHideICBCFixEnabled")) {
        return axs_dialmate_icbcfix_originalResult(self, selector);
    }
#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
    if (atomic_fetch_add_explicit(&AxsDialMateICBCFixCalls, 1, memory_order_relaxed) < 3) {
        axs_dialmate_icbcfix_log(@"[检测] +[MassCemmunicasion theglobalSouth] 返回 NO");
    }
#endif
    return NO;
}

static BOOL axs_dialmate_icbcfix_install(void) {
    if (AxsDialMateICBCFixInstalled) return YES;
    Class cls = objc_getClass("MassCemmunicasion");
    SEL selector = sel_registerName("theglobalSouth");
    Method method = cls ? class_getClassMethod(cls, selector) : NULL;
    if (!method) return NO;
    char resultType[16] = {0};
    method_getReturnType(method, resultType, sizeof(resultType));
    if (method_getNumberOfArguments(method) != 2 ||
        (strcmp(resultType, @encode(BOOL)) != 0 && strcmp(resultType, "B") != 0 && strcmp(resultType, "c") != 0)) {
        axs_dialmate_icbcfix_log(@"[跳过] 检测方法签名与已验证版本不符");
        return NO;
    }
    // 只修改已核实的越狱判定方法，不拦截 UIAlertController 或其他安全检测。
    MSHookMessageEx(object_getClass(cls), selector, (IMP)axs_dialmate_icbcfix_jailbreakResult,
        (IMP *)&axs_dialmate_icbcfix_originalResult);
    AxsDialMateICBCFixInstalled = YES;
    axs_dialmate_icbcfix_log(@"[安装] 已挂接工行越狱判定入口");
    return YES;
}

static BOOL axs_dialmate_psbcJBHide_result(id self, SEL selector) {
    for (NSUInteger i=0; i<sizeof(AxsDialMatePSBCJBHideMethods)/sizeof(AxsDialMatePSBCJBHideMethods[0]); i++) {
        AxsDialMatePSBCJBHideMethod *entry = &AxsDialMatePSBCJBHideMethods[i];
        if (!entry->installed || selector != entry->selector) continue;
        if (!axs_dialmate_bankJBHide_enabled(@"jbHidePSBCFixEnabled")) {
            return entry->original(self, selector);
        }
#if AXS_DIALMATE_JBHIDE_DIAGNOSTICS
        if (atomic_fetch_add_explicit(&entry->calls, 1, memory_order_relaxed) < 3) {
            axs_dialmate_icbcfix_log([NSString stringWithFormat:@"[邮储检测] %s %s 返回 NO",
                entry->className, entry->selectorName]);
        }
#endif
        return NO;
    }
    return NO;
}

static BOOL axs_dialmate_psbcJBHide_install(void) {
    BOOL complete = YES;
    for (NSUInteger i=0; i<sizeof(AxsDialMatePSBCJBHideMethods)/sizeof(AxsDialMatePSBCJBHideMethods[0]); i++) {
        AxsDialMatePSBCJBHideMethod *entry = &AxsDialMatePSBCJBHideMethods[i];
        if (entry->installed) continue;
        Class cls = objc_getClass(entry->className);
        entry->selector = sel_registerName(entry->selectorName);
        Method method = entry->classMethod ? class_getClassMethod(cls, entry->selector) :
            class_getInstanceMethod(cls, entry->selector);
        char resultType[16] = {0};
        if (method) method_getReturnType(method, resultType, sizeof(resultType));
        if (!method || method_getNumberOfArguments(method) != 2 ||
            (strcmp(resultType, "B") && strcmp(resultType, "c"))) {
            complete = NO;
            continue;
        }
        MSHookMessageEx(entry->classMethod ? object_getClass(cls) : cls, entry->selector,
            (IMP)axs_dialmate_psbcJBHide_result, (IMP *)&entry->original);
        entry->installed = YES;
        axs_dialmate_icbcfix_log([NSString stringWithFormat:@"[邮储安装] %s %s", entry->className, entry->selectorName]);
    }
    return complete;
}

void axs_dialmate_initializeBankJBHide(void) {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        BOOL icbc = [bundleID isEqualToString:@"com.icbc.iphoneclient"];
        BOOL psbc = [bundleID isEqualToString:@"com.psbc.mobilebank"];
        if (!icbc && !psbc) return;
        axs_dialmate_icbcfix_log([NSString stringWithFormat:@"[主包加载] pid=%d version=%@ 开关=%d", getpid(),
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"未知",
            axs_dialmate_bankJBHide_enabled(icbc ? @"jbHideICBCFixEnabled" : @"jbHidePSBCFixEnabled")]);
        if (!(icbc ? axs_dialmate_icbcfix_install() : axs_dialmate_psbcJBHide_install())) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!(icbc ? axs_dialmate_icbcfix_install() : axs_dialmate_psbcJBHide_install())) {
                    axs_dialmate_icbcfix_log(@"[跳过] 当前版本未找到已核实的检测入口");
                }
            });
        }
    }
}
