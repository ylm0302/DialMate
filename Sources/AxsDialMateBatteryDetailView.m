#import "AxsDialMateBatteryDetailView.h"
#import "AxsDialMateBatteryInfo.h"
#import "AxsDialMateCPUFrequency.h"
#import <mach/mach.h>
#import <sys/sysctl.h>
#import <time.h>

static NSString *axs_dialmate_sysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0 || size > 256) return @"—";
    char *buffer = calloc(size + 1, 1);
    if (!buffer) return @"—";
    NSString *result = @"—";
    if (sysctlbyname(name, buffer, &size, NULL, 0) == 0) {
        NSString *str = [NSString stringWithUTF8String:buffer];
        if (str.length) result = str;
    }
    free(buffer);
    return result;
}

static NSString *axs_dialmate_marketingModelName(NSString *machine) {
    static NSDictionary<NSString *, NSString *> *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"iPhone10,1": @"iPhone 8",
            @"iPhone10,4": @"iPhone 8",
            @"iPhone10,2": @"iPhone 8 Plus",
            @"iPhone10,5": @"iPhone 8 Plus",
            @"iPhone10,3": @"iPhone X",
            @"iPhone10,6": @"iPhone X",
            @"iPhone11,2": @"iPhone XS",
            @"iPhone11,4": @"iPhone XS Max",
            @"iPhone11,6": @"iPhone XS Max",
            @"iPhone11,8": @"iPhone XR",
            @"iPhone12,1": @"iPhone 11",
            @"iPhone12,3": @"iPhone 11 Pro",
            @"iPhone12,5": @"iPhone 11 Pro Max",
            @"iPhone12,8": @"iPhone SE 2",
            @"iPhone13,1": @"iPhone 12 mini",
            @"iPhone13,2": @"iPhone 12",
            @"iPhone13,3": @"iPhone 12 Pro",
            @"iPhone13,4": @"iPhone 12 Pro Max",
            @"iPhone14,2": @"iPhone 13 Pro",
            @"iPhone14,3": @"iPhone 13 Pro Max",
            @"iPhone14,4": @"iPhone 13 mini",
            @"iPhone14,5": @"iPhone 13",
            @"iPhone14,6": @"iPhone SE 3",
            @"iPhone14,7": @"iPhone 14",
            @"iPhone14,8": @"iPhone 14 Plus",
            @"iPhone15,2": @"iPhone 14 Pro",
            @"iPhone15,3": @"iPhone 14 Pro Max",
            @"iPhone15,4": @"iPhone 15",
            @"iPhone15,5": @"iPhone 15 Plus",
            @"iPhone16,1": @"iPhone 15 Pro",
            @"iPhone16,2": @"iPhone 15 Pro Max",
            @"iPhone17,1": @"iPhone 16 Pro",
            @"iPhone17,2": @"iPhone 16 Pro Max",
            @"iPhone17,3": @"iPhone 16",
            @"iPhone17,4": @"iPhone 16 Plus",
        };
    });
    return map[machine] ?: (machine.length ? machine : @"iPhone");
}

static uint64_t axs_dialmate_availableMemoryBytes(void) {
    vm_statistics64_data_t vmStats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vmStats, &count) != KERN_SUCCESS) {
        return 0;
    }
    uint64_t availPages = (uint64_t)vmStats.free_count + (uint64_t)vmStats.inactive_count;
    return availPages * (uint64_t)pageSize;
}

static time_t axs_dialmate_cachedBootTime(void) {
    static time_t bootSec = 0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        struct timeval boottime;
        size_t size = sizeof(boottime);
        int mib[2] = {CTL_KERN, KERN_BOOTTIME};
        if (sysctl(mib, 2, &boottime, &size, NULL, 0) == 0 && boottime.tv_sec > 0) {
            bootSec = boottime.tv_sec;
        }
    });
    return bootSec;
}

static NSString *axs_dialmate_uptimeString(void) {
    time_t bootSec = axs_dialmate_cachedBootTime();
    if (bootSec <= 0) return @"—";
    time_t now = time(NULL);
    time_t diff = now > bootSec ? now - bootSec : 0;
    long days = diff / 86400;
    long hours = (diff % 86400) / 3600;
    long mins = (diff % 3600) / 60;
    return [NSString stringWithFormat:@"%ld天%ld小时%ld分", days, hours, mins];
}

typedef struct {
    __unsafe_unretained NSString *machine;
    __unsafe_unretained NSString *modelName;
    __unsafe_unretained NSString *hwModel;
    __unsafe_unretained NSString *osVer;
    __unsafe_unretained NSString *osBuild;
    unsigned long long totalRAMMB;
    double totalDiskGB;
} AxsDialMateStaticDeviceInfo;

static AxsDialMateStaticDeviceInfo axs_dialmate_staticDeviceInfo(void) {
    static AxsDialMateStaticDeviceInfo info;
    static NSString *sMachine;
    static NSString *sModelName;
    static NSString *sHwModel;
    static NSString *sOsVer;
    static NSString *sOsBuild;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMachine = [axs_dialmate_sysctlString("hw.machine") copy];
        sModelName = [axs_dialmate_marketingModelName(sMachine) copy];
        sHwModel = [axs_dialmate_sysctlString("hw.model") copy];
        NSString *ver = UIDevice.currentDevice.systemVersion;
        sOsVer = ver.length ? [ver copy] : @"—";
        sOsBuild = [axs_dialmate_sysctlString("kern.osversion") copy];
        info.machine = sMachine;
        info.modelName = sModelName;
        info.hwModel = sHwModel;
        info.osVer = sOsVer;
        info.osBuild = sOsBuild;
        info.totalRAMMB = NSProcessInfo.processInfo.physicalMemory / (1024ULL * 1024ULL);
        NSURL *homeURL = [NSURL fileURLWithPath:NSHomeDirectory()];
        NSDictionary *res = [homeURL resourceValuesForKeys:@[NSURLVolumeTotalCapacityKey] error:nil];
        NSNumber *totalNum = res[NSURLVolumeTotalCapacityKey];
        if ([totalNum isKindOfClass:[NSNumber class]]) {
            info.totalDiskGB = totalNum.doubleValue / 1000000000.0;
        }
    });
    return info;
}

static NSString *axs_dialmate_buildDeviceDetailText(NSInteger cpuFrequencyMHz, BOOL cpuSampleAttempted) {
    AxsDialMateStaticDeviceInfo info = axs_dialmate_staticDeviceInfo();
    NSString *deviceName = UIDevice.currentDevice.name;
    if (!deviceName.length) deviceName = @"iPhone";

    unsigned long long freeRAMMB = axs_dialmate_availableMemoryBytes() / (1024ULL * 1024ULL);

    double freeDiskGB = 0.0;
    NSURL *homeURL = [NSURL fileURLWithPath:NSHomeDirectory()];
    NSDictionary *res = [homeURL resourceValuesForKeys:@[
        NSURLVolumeAvailableCapacityForImportantUsageKey,
        NSURLVolumeAvailableCapacityKey,
    ] error:nil];
    NSNumber *freeNum = res[NSURLVolumeAvailableCapacityForImportantUsageKey] ?: res[NSURLVolumeAvailableCapacityKey];
    if ([freeNum isKindOfClass:[NSNumber class]]) {
        freeDiskGB = freeNum.doubleValue / 1000000000.0;
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:11];
    [lines addObject:[NSString stringWithFormat:@"设备名称: %@", deviceName]];
    [lines addObject:[NSString stringWithFormat:@"手机型号: %@", info.modelName]];
    [lines addObject:[NSString stringWithFormat:@"产品类型: %@", info.machine]];
    [lines addObject:[NSString stringWithFormat:@"硬件模型: %@", info.hwModel]];
    [lines addObject:[NSString stringWithFormat:@"系统版本: %@ (%@)", info.osVer, info.osBuild]];
    [lines addObject:[NSString stringWithFormat:@"系统内存: %llu MB", info.totalRAMMB]];
    [lines addObject:[NSString stringWithFormat:@"剩余内存: %llu MB", freeRAMMB]];
    if (info.totalDiskGB > 0.1) {
        [lines addObject:[NSString stringWithFormat:@"本机容量: %.0f GB", info.totalDiskGB]];
    }
    if (freeDiskGB > 0.01) {
        [lines addObject:[NSString stringWithFormat:@"剩余容量: %.2f GB", freeDiskGB]];
    }
    [lines addObject:[NSString stringWithFormat:@"系统运行: %@", axs_dialmate_uptimeString()]];
    if (cpuFrequencyMHz > 0) {
        [lines addObject:[NSString stringWithFormat:@"CPU 频率: %ld MHz", (long)cpuFrequencyMHz]];
    } else if (cpuSampleAttempted) {
        [lines addObject:@"CPU 频率: —"];
    } else {
        [lines addObject:@"CPU 频率: 采样中..."];
    }
    return [lines componentsJoinedByString:@"\n"];
}

static NSAttributedString *axs_dialmate_styledColumnText(NSString *text, UIColor *primaryColor, UIColor *secondaryColor) {
    if (!text.length) return [[NSAttributedString alloc] initWithString:@""];
    static NSParagraphStyle *sharedPara;
    static UIFont *sharedRegularFont;
    static UIFont *sharedMediumFont;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.lineSpacing = 3.0;
        para.lineBreakMode = NSLineBreakByTruncatingTail;
        sharedPara = [para copy];
        sharedRegularFont = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightRegular];
        sharedMediumFont = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightMedium];
    });
    NSDictionary *prefixAttrs = @{NSFontAttributeName: sharedRegularFont, NSForegroundColorAttributeName: secondaryColor, NSParagraphStyleAttributeName: sharedPara};
    NSDictionary *valueAttrs = @{NSFontAttributeName: sharedMediumFont, NSForegroundColorAttributeName: primaryColor, NSParagraphStyleAttributeName: sharedPara};
    NSDictionary *plainAttrs = @{NSFontAttributeName: sharedRegularFont, NSForegroundColorAttributeName: primaryColor, NSParagraphStyleAttributeName: sharedPara};
    NSDictionary *newlineAttrs = @{NSFontAttributeName: sharedRegularFont, NSParagraphStyleAttributeName: sharedPara};

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = lines[i];
        NSRange colon = [line rangeOfString:@": "];
        if (colon.location != NSNotFound) {
            NSString *prefix = [line substringToIndex:colon.location + 2];
            NSString *value = [line substringFromIndex:colon.location + 2];
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:prefix attributes:prefixAttrs]];
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:value attributes:valueAttrs]];
        } else {
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:line attributes:plainAttrs]];
        }
        if (i + 1 < lines.count) {
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:newlineAttrs]];
        }
    }
    return attr;
}

static NSString *axs_dialmate_batterySymbolName(NSInteger percentage, BOOL charging) {
    if (charging) return @"battery.100.bolt";
    if (percentage >= 88) return @"battery.100";
    if (percentage >= 63) return @"battery.75";
    if (percentage >= 38) return @"battery.50";
    if (percentage >= 13) return @"battery.25";
    return @"battery.0";
}

#pragma mark - AxsDialMateBatteryDetailView

@interface AxsDialMateBatteryDetailView ()
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *headerDivider;
@property (nonatomic, strong) UIView *columnDivider;
@property (nonatomic, strong) UIView *grabberView;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UILabel *deviceLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *percentLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIImageView *batteryIconView;
@property (nonatomic, strong) UIColor *primaryTextColor;
@property (nonatomic, strong) UIColor *secondaryTextColor;
@property (nonatomic) NSInteger currentPercentage;
@property (nonatomic) BOOL currentCharging;
@property (nonatomic) CGRect lastShadowBounds;
@end

@implementation AxsDialMateBatteryDetailView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.layer.cornerRadius = 18.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.28;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 8);

        _blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        _blurView.layer.cornerRadius = 18.0;
        _blurView.layer.cornerCurve = kCACornerCurveContinuous;
        _blurView.layer.masksToBounds = YES;
        _blurView.layer.borderWidth = 0.5;
        [self addSubview:_blurView];

        UIView *content = _blurView.contentView;

        _batteryIconView = [[UIImageView alloc] init];
        _batteryIconView.contentMode = UIViewContentModeScaleAspectFit;
        [content addSubview:_batteryIconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = @"电池与设备详情";
        _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        [content addSubview:_titleLabel];

        _percentLabel = [[UILabel alloc] init];
        _percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightBold];
        _percentLabel.textAlignment = NSTextAlignmentRight;
        [content addSubview:_percentLabel];

        _headerDivider = [[UIView alloc] init];
        [content addSubview:_headerDivider];

        _columnDivider = [[UIView alloc] init];
        [content addSubview:_columnDivider];

        _batteryLabel = [[UILabel alloc] init];
        _batteryLabel.numberOfLines = 0;
        _batteryLabel.userInteractionEnabled = YES;
        [content addSubview:_batteryLabel];

        _deviceLabel = [[UILabel alloc] init];
        _deviceLabel.numberOfLines = 0;
        _deviceLabel.userInteractionEnabled = YES;
        [content addSubview:_deviceLabel];

        _hintLabel = [[UILabel alloc] init];
        _hintLabel.text = @"上划或点击空白处关闭 · 长按内容复制";
        _hintLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightRegular];
        _hintLabel.textAlignment = NSTextAlignmentCenter;
        [content addSubview:_hintLabel];

        _grabberView = [[UIView alloc] init];
        _grabberView.layer.cornerRadius = 2.0;
        [content addSubview:_grabberView];

        _toastLabel = [[UILabel alloc] init];
        _toastLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        _toastLabel.textAlignment = NSTextAlignmentCenter;
        _toastLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
        _toastLabel.textColor = UIColor.whiteColor;
        _toastLabel.layer.cornerRadius = 12.0;
        _toastLabel.layer.masksToBounds = YES;
        _toastLabel.alpha = 0.0;
        _toastLabel.userInteractionEnabled = NO;
        [content addSubview:_toastLabel];

        [self axs_dialmate_applyStyle:AxsDialMateBatteryPopupStyleSystem];
    }
    return self;
}

- (void)axs_dialmate_applyStyle:(AxsDialMateBatteryPopupStyle)style {
    UIBlurEffectStyle blurStyle = UIBlurEffectStyleSystemMaterial;
    UIColor *dividerColor = nil;
    UIColor *borderColor = nil;

    if (style == AxsDialMateBatteryPopupStyleDark) {
        blurStyle = UIBlurEffectStyleSystemMaterialDark;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        self.primaryTextColor = [UIColor colorWithWhite:0.97 alpha:1.0];
        self.secondaryTextColor = [UIColor colorWithWhite:0.72 alpha:1.0];
        dividerColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        borderColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    } else if (style == AxsDialMateBatteryPopupStyleLight) {
        blurStyle = UIBlurEffectStyleSystemMaterialLight;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        self.primaryTextColor = [UIColor colorWithWhite:0.09 alpha:1.0];
        self.secondaryTextColor = [UIColor colorWithWhite:0.38 alpha:1.0];
        dividerColor = [UIColor colorWithWhite:0.0 alpha:0.11];
        borderColor = [UIColor colorWithWhite:0.0 alpha:0.10];
    } else {
        blurStyle = UIBlurEffectStyleSystemMaterial;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        self.primaryTextColor = UIColor.labelColor;
        self.secondaryTextColor = UIColor.secondaryLabelColor;
        dividerColor = UIColor.separatorColor;
        borderColor = [UIColor colorWithWhite:0.5 alpha:0.25];
    }

    self.blurView.effect = [UIBlurEffect effectWithStyle:blurStyle];
    self.blurView.layer.borderColor = borderColor.CGColor;
    self.titleLabel.textColor = self.primaryTextColor;
    self.hintLabel.textColor = self.secondaryTextColor;
    self.headerDivider.backgroundColor = dividerColor;
    self.columnDivider.backgroundColor = dividerColor;
    self.grabberView.backgroundColor = [self.secondaryTextColor colorWithAlphaComponent:0.45];
    [self axs_dialmate_refreshBatteryTint];
}

- (void)axs_dialmate_refreshBatteryTint {
    UIColor *accent = self.currentCharging
        ? [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0]
        : (self.currentPercentage <= 20
           ? [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0]
           : self.primaryTextColor);
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIFontWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:axs_dialmate_batterySymbolName(self.currentPercentage, self.currentCharging)
                           withConfiguration:cfg];
    self.batteryIconView.image = img;
    self.batteryIconView.tintColor = accent;
    self.percentLabel.textColor = accent;
}

- (void)axs_dialmate_updateBatteryText:(NSString *)batteryText
                            deviceText:(NSString *)deviceText
                            percentage:(NSInteger)percentage
                              charging:(BOOL)charging {
    self.currentPercentage = percentage;
    self.currentCharging = charging;
    self.percentLabel.text = [NSString stringWithFormat:@"%ld%%%@", (long)MAX(0, MIN(100, percentage)), charging ? @" ⚡" : @""];
    self.batteryLabel.attributedText = axs_dialmate_styledColumnText(batteryText, self.primaryTextColor, self.secondaryTextColor);
    self.deviceLabel.attributedText = axs_dialmate_styledColumnText(deviceText, self.primaryTextColor, self.secondaryTextColor);
    [self axs_dialmate_refreshBatteryTint];
    [self setNeedsLayout];
}

- (void)axs_dialmate_showToast:(NSString *)message {
    if (!message.length) return;
    self.toastLabel.text = [NSString stringWithFormat:@"  %@  ", message];
    [self.toastLabel sizeToFit];
    CGFloat w = ceil(self.toastLabel.bounds.size.width) + 12.0;
    CGFloat h = 24.0;
    self.toastLabel.frame = CGRectMake((CGRectGetWidth(self.bounds) - w) * 0.5,
                                       CGRectGetHeight(self.bounds) - h - 28.0, w, h);
    [self.toastLabel.layer removeAllAnimations];
    self.toastLabel.alpha = 0.0;
    [UIView animateWithDuration:0.18 animations:^{
        self.toastLabel.alpha = 1.0;
    } completion:^(BOOL finished) {
        (void)finished;
        [UIView animateWithDuration:0.25 delay:0.9 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.toastLabel.alpha = 0.0;
        } completion:nil];
    }];
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat width = size.width > 120.0 ? size.width : 370.0;
    CGFloat padH = 14.0;
    CGFloat colGap = 12.0;
    CGFloat leftW = floor((width - padH * 2.0 - colGap) * 0.56);
    CGFloat rightW = (width - padH * 2.0 - colGap) - leftW;
    CGSize batFit = [self.batteryLabel sizeThatFits:CGSizeMake(leftW, 600.0)];
    CGSize devFit = [self.deviceLabel sizeThatFits:CGSizeMake(rightW, 600.0)];
    CGFloat bodyH = ceil(MAX(batFit.height, devFit.height));
    CGFloat headerH = 38.0;
    CGFloat footerH = 30.0;
    return CGSizeMake(width, headerH + 10.0 + bodyH + 10.0 + footerH);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    self.blurView.frame = self.bounds;
    if (!CGRectEqualToRect(self.lastShadowBounds, self.bounds)) {
        self.lastShadowBounds = self.bounds;
        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:18.0].CGPath;
    }

    CGFloat padH = 14.0;
    self.batteryIconView.frame = CGRectMake(padH, 10.0, 22.0, 18.0);
    self.titleLabel.frame = CGRectMake(padH + 26.0, 9.0, 180.0, 20.0);
    self.percentLabel.frame = CGRectMake(w - padH - 84.0, 9.0, 84.0, 20.0);
    self.headerDivider.frame = CGRectMake(padH, 38.0, w - padH * 2.0, 0.5);

    CGFloat colGap = 12.0;
    CGFloat leftW = floor((w - padH * 2.0 - colGap) * 0.56);
    CGFloat rightW = (w - padH * 2.0 - colGap) - leftW;
    CGFloat bodyY = 48.0;
    CGFloat bodyH = MAX(40.0, h - bodyY - 36.0);
    self.batteryLabel.frame = CGRectMake(padH, bodyY, leftW, bodyH);
    self.columnDivider.frame = CGRectMake(padH + leftW + colGap * 0.5, bodyY + 2.0, 0.5, bodyH - 4.0);
    self.deviceLabel.frame = CGRectMake(padH + leftW + colGap, bodyY, rightW, bodyH);

    self.hintLabel.frame = CGRectMake(padH, h - 26.0, w - padH * 2.0, 14.0);
    self.grabberView.frame = CGRectMake((w - 36.0) * 0.5, h - 8.5, 36.0, 4.0);
}

@end

#pragma mark - AxsDialMateBatteryDetailPresenter

@interface AxsDialMateBatteryDetailOverlayVC : UIViewController
@end

@implementation AxsDialMateBatteryDetailOverlayVC
- (BOOL)prefersStatusBarHidden { return NO; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleDefault; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
@end

@interface AxsDialMateBatteryDetailPresenter () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, strong) UIView *backdropView;
@property (nonatomic, strong) AxsDialMateBatteryDetailView *cardView;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, strong) AxsDialMateCPUFrequency *cpuSampler;
@property (nonatomic) NSInteger lastCPUMHz;
@property (nonatomic) BOOL cpuSampleAttempted;
@property (nonatomic) NSUInteger refreshGeneration;
@property (nonatomic) BOOL cpuSamplingInFlight;
@property (nonatomic) AxsDialMateBatteryPopupStyle currentStyle;
@property (nonatomic, readwrite) BOOL isVisible;
@end

@implementation AxsDialMateBatteryDetailPresenter

+ (instancetype)axs_dialmate_shared {
    static AxsDialMateBatteryDetailPresenter *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (AxsDialMateBatteryPopupStyle)axs_dialmate_normalizeStyle:(NSInteger)style {
    if (style == AxsDialMateBatteryPopupStyleDark) return AxsDialMateBatteryPopupStyleDark;
    if (style == AxsDialMateBatteryPopupStyleLight) return AxsDialMateBatteryPopupStyleLight;
    return AxsDialMateBatteryPopupStyleSystem;
}

- (UIWindowScene *)axs_dialmate_activeWindowScene {
    // SpringBoard 内优先使用主屏幕窗口所在的 UIWindowScene，避免误绑到非交互系统场景。
    Class icCls = NSClassFromString(@"SBIconController");
    if (icCls && [icCls respondsToSelector:@selector(sharedInstance)]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id ic = [icCls performSelector:@selector(sharedInstance)];
        if (ic && [ic respondsToSelector:@selector(viewIfLoaded)]) {
            UIView *v = [ic performSelector:@selector(viewIfLoaded)];
            if ([v isKindOfClass:[UIView class]] && v.window.windowScene) {
                return v.window.windowScene;
            }
        }
#pragma clang diagnostic pop
    }
    UIWindowScene *mainScreenFallback = nil;
    UIWindowScene *anyFallback = nil;
    UIScreen *mainScreen = UIScreen.mainScreen;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive && ws.screen == mainScreen) {
            return ws;
        }
        if (ws.screen == mainScreen && !mainScreenFallback) mainScreenFallback = ws;
        if (!anyFallback) anyFallback = ws;
    }
    return mainScreenFallback ?: anyFallback;
}

- (void)axs_dialmate_ensureWindow {
    if (self.overlayWindow) return;
    UIWindowScene *scene = [self axs_dialmate_activeWindowScene];
    UIWindow *win = scene
        ? [[UIWindow alloc] initWithWindowScene:scene]
        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    win.windowLevel = UIWindowLevelStatusBar + 20.0;
    win.backgroundColor = UIColor.clearColor;
    win.hidden = YES;

    AxsDialMateBatteryDetailOverlayVC *vc = [[AxsDialMateBatteryDetailOverlayVC alloc] init];
    vc.view.backgroundColor = UIColor.clearColor;
    win.rootViewController = vc;

    UIView *backdrop = [[UIView alloc] initWithFrame:vc.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.18];
    backdrop.alpha = 0.0;
    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleBackdropTap:)];
    dismissTap.delegate = self;
    [backdrop addGestureRecognizer:dismissTap];
    [vc.view addSubview:backdrop];

    AxsDialMateBatteryDetailView *card = [[AxsDialMateBatteryDetailView alloc] initWithFrame:CGRectZero];
    UISwipeGestureRecognizer *swipeUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_dismiss)];
    swipeUp.direction = UISwipeGestureRecognizerDirectionUp;
    [card addGestureRecognizer:swipeUp];

    UILongPressGestureRecognizer *copyBattery = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleCopyBattery:)];
    copyBattery.minimumPressDuration = 0.45;
    [card.batteryLabel addGestureRecognizer:copyBattery];

    UILongPressGestureRecognizer *copyDevice = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(axs_dialmate_handleCopyDevice:)];
    copyDevice.minimumPressDuration = 0.45;
    [card.deviceLabel addGestureRecognizer:copyDevice];

    [vc.view addSubview:card];

    self.overlayWindow = win;
    self.backdropView = backdrop;
    self.cardView = card;
}

- (void)axs_dialmate_layoutCard {
    CGRect bounds = self.overlayWindow ? self.overlayWindow.bounds : UIScreen.mainScreen.bounds;
    CGFloat screenW = CGRectGetWidth(bounds);
    CGFloat cardW = MIN(screenW - 20.0, 396.0);
    CGSize fit = [self.cardView sizeThatFits:CGSizeMake(cardW, 560.0)];
    CGFloat topInset = self.overlayWindow.safeAreaInsets.top;
    if (topInset < 20.0) {
        topInset = self.overlayWindow.windowScene.windows.firstObject.safeAreaInsets.top;
    }
    if (topInset < 20.0) topInset = 44.0;
    CGFloat targetY = topInset + 10.0;
    self.cardView.frame = CGRectMake((screenW - fit.width) * 0.5, targetY, fit.width, fit.height);
}

- (void)axs_dialmate_refreshContent {
    AxsDialMateBatterySnapshot *battery = axs_dialmate_readBatterySnapshot();
    NSString *batText = battery ? [battery axs_dialmate_popupSummary] : @"当前无法读取电池传感器数据。";
    NSString *devText = axs_dialmate_buildDeviceDetailText(self.lastCPUMHz, self.cpuSampleAttempted);
    [self.cardView axs_dialmate_updateBatteryText:batText
                                       deviceText:devText
                                       percentage:(battery ? battery.percentage : 0)
                                         charging:(battery ? battery.charging : NO)];
    [self axs_dialmate_layoutCard];
    [self axs_dialmate_scheduleCPUFrequencySample];
}

- (void)axs_dialmate_scheduleCPUFrequencySample {
    if (!self.isVisible || self.cpuSamplingInFlight) return;
    if (!self.cpuSampler) self.cpuSampler = [[AxsDialMateCPUFrequency alloc] init];
    AxsDialMateCPUFrequency *sampler = self.cpuSampler;
    NSUInteger gen = self.refreshGeneration;
    self.cpuSamplingInFlight = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSInteger mhz = [sampler axs_dialmate_sampleMHz];
        // 首次采样建立基线后立即补一次短间隔采样，确保打开弹窗 0.3s 内看到真实频率。
        if (mhz <= 0) {
            usleep(220000);
            mhz = [sampler axs_dialmate_sampleMHz];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cpuSamplingInFlight = NO;
            if (!self.isVisible || gen != self.refreshGeneration) return;
            BOOL changed = !self.cpuSampleAttempted || (mhz > 0 && mhz != self.lastCPUMHz);
            self.cpuSampleAttempted = YES;
            if (mhz > 0) self.lastCPUMHz = mhz;
            if (changed) {
                AxsDialMateBatterySnapshot *battery = axs_dialmate_readBatterySnapshot();
                NSString *batText = battery ? [battery axs_dialmate_popupSummary] : @"当前无法读取电池传感器数据。";
                NSString *devText = axs_dialmate_buildDeviceDetailText(self.lastCPUMHz, self.cpuSampleAttempted);
                [self.cardView axs_dialmate_updateBatteryText:batText
                                                   deviceText:devText
                                                   percentage:(battery ? battery.percentage : 0)
                                                     charging:(battery ? battery.charging : NO)];
                [self axs_dialmate_layoutCard];
            }
        });
    });
}

- (void)axs_dialmate_toggleWithStyle:(NSInteger)style {
    if (self.isVisible) {
        [self axs_dialmate_dismiss];
    } else {
        [self axs_dialmate_showWithStyle:style];
    }
}

- (void)axs_dialmate_showWithStyle:(NSInteger)style {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_showWithStyle:style]; });
        return;
    }
    self.currentStyle = [self axs_dialmate_normalizeStyle:style];
    [self axs_dialmate_ensureWindow];

    // 若之前绑定了其他 scene，重新对齐到当前活跃 scene。
    UIWindowScene *activeScene = [self axs_dialmate_activeWindowScene];
    if (activeScene && self.overlayWindow.windowScene != activeScene) {
        self.overlayWindow.windowScene = activeScene;
    }

    self.refreshGeneration += 1;
    self.isVisible = YES;
    self.cpuSampleAttempted = NO;
    [self.cardView axs_dialmate_applyStyle:self.currentStyle];
    [self axs_dialmate_refreshContent];

    self.overlayWindow.frame = UIScreen.mainScreen.bounds;
    self.overlayWindow.hidden = NO;
    [self axs_dialmate_layoutCard];
    self.cardView.alpha = 0.0;
    self.cardView.transform = CGAffineTransformMakeTranslation(0, -CGRectGetHeight(self.cardView.bounds) * 0.45);
    self.backdropView.alpha = 0.0;

    [UIView animateWithDuration:0.32
                          delay:0
         usingSpringWithDamping:0.84
          initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.cardView.alpha = 1.0;
        self.cardView.transform = CGAffineTransformIdentity;
        self.backdropView.alpha = 1.0;
    } completion:nil];

    [self.refreshTimer invalidate];
    __weak AxsDialMateBatteryDetailPresenter *weakSelf = self;
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        if (!weakSelf.isVisible) return;
        [weakSelf axs_dialmate_refreshContent];
    }];
    self.refreshTimer.tolerance = 0.2;
}

- (void)axs_dialmate_dismiss {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self axs_dialmate_dismiss]; });
        return;
    }
    if (!self.isVisible && (!self.overlayWindow || self.overlayWindow.hidden)) return;
    self.isVisible = NO;
    self.refreshGeneration += 1;
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;

    NSUInteger dismissGen = self.refreshGeneration;
    [UIView animateWithDuration:0.22
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.cardView.alpha = 0.0;
        self.cardView.transform = CGAffineTransformMakeTranslation(0, -CGRectGetHeight(self.cardView.bounds) * 0.45);
        self.backdropView.alpha = 0.0;
    } completion:^(BOOL finished) {
        (void)finished;
        if (dismissGen != self.refreshGeneration) return;
        // 关闭动画结束后回收整套弹窗 UIWindow 与毛玻璃图层，平时零显存/内存常驻。
        self.overlayWindow.hidden = YES;
        self.overlayWindow.rootViewController = nil;
        self.overlayWindow = nil;
        self.backdropView = nil;
        self.cardView = nil;
        self.cpuSampler = nil;
    }];
}

- (void)axs_dialmate_handleBackdropTap:(UITapGestureRecognizer *)gesture {
    (void)gesture;
    [self axs_dialmate_dismiss];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    CGPoint pt = [touch locationInView:self.overlayWindow.rootViewController.view];
    return !CGRectContainsPoint(self.cardView.frame, pt);
}

- (void)axs_dialmate_copyText:(NSString *)text toast:(NSString *)toast {
    if (!text.length) return;
    UIPasteboard.generalPasteboard.string = text;
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    [self.cardView axs_dialmate_showToast:toast];
}

- (void)axs_dialmate_handleCopyBattery:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    AxsDialMateBatterySnapshot *battery = axs_dialmate_readBatterySnapshot();
    NSString *text = battery ? [battery axs_dialmate_detailSummary] : self.cardView.batteryLabel.text;
    [self axs_dialmate_copyText:text toast:@"已复制电池信息"];
}

- (void)axs_dialmate_handleCopyDevice:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self axs_dialmate_copyText:self.cardView.deviceLabel.text toast:@"已复制设备信息"];
}

- (void)dealloc {
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

@end
