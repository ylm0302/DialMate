#import "AxsDialMateSliderCell.h"
#import <UIKit/UIKit.h>

@interface AxsDialMateSliderCell ()
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *valueLabel;
@end

@implementation AxsDialMateSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier specifier:specifier];
    if (self) {
        _slider = [[UISlider alloc] initWithFrame:CGRectZero];
        [_slider addTarget:self action:@selector(axs_dialmate_sliderMoved:)
          forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(axs_dialmate_sliderCommitted:)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self.contentView addSubview:_slider];

        _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
        _valueLabel.textColor = [UIColor secondaryLabelColor];
        _valueLabel.textAlignment = NSTextAlignmentRight;
        _valueLabel.adjustsFontSizeToFitWidth = YES;
        _valueLabel.minimumScaleFactor = 0.6;
        [self.contentView addSubview:_valueLabel];

        self.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        [self axs_dialmate_reloadState];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    [self axs_dialmate_reloadState];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.handler = nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat height = CGRectGetHeight(self.contentView.bounds);
    CGFloat available = MAX(0.0, width - 32.0);
    CGFloat valueWidth = MIN(52.0, available * 0.22);
    CGFloat titleWidth = MIN(118.0, available * 0.36);
    CGFloat sliderX = 16.0 + titleWidth + 8.0;
    CGFloat valueX = MAX(sliderX, width - 16.0 - valueWidth);
    self.textLabel.frame = CGRectMake(16.0, 0, titleWidth, height);
    self.slider.frame = CGRectMake(sliderX, MAX(0.0, (height - 31.0) / 2.0),
                                  MAX(0.0, valueX - 8.0 - sliderX), 31.0);
    self.valueLabel.frame = CGRectMake(valueX, 0, valueWidth, height);
}

- (void)axs_dialmate_reloadState {
    self.textLabel.text = self.specifier.name ?: @"";
    self.slider.accessibilityLabel = self.textLabel.text;
    double minimum = [[self.specifier propertyForKey:@"min"] doubleValue];
    double maximum = [[self.specifier propertyForKey:@"max"] doubleValue];
    if (!isfinite(minimum)) minimum = 0.0;
    if (!isfinite(maximum) || maximum <= minimum) maximum = minimum + 1.0;
    self.slider.minimumValue = minimum;
    self.slider.maximumValue = maximum;
    id initial = [self.specifier propertyForKey:@"default"];
    double value = self.handler ? [self.handler axs_dialmate_sliderValueForSpecifier:self.specifier]
                                : [initial doubleValue];
    if (!isfinite(value)) value = minimum;
    self.slider.value = fmax(minimum, fmin(maximum, value));
    [self axs_dialmate_updateLabel];
}

- (double)axs_dialmate_stepValue {
    id raw = [self.specifier propertyForKey:@"step"];
    if ([raw isKindOfClass:[NSNumber class]]) {
        double step = [raw doubleValue];
        if (isfinite(step) && step > 0.0) return step;
    }
    return 1.0;
}

- (NSInteger)axs_dialmate_decimals {
    id raw = [self.specifier propertyForKey:@"decimals"];
    if ([raw isKindOfClass:[NSNumber class]]) {
        NSInteger d = [raw integerValue];
        if (d >= 0 && d <= 4) return d;
    }
    double step = [self axs_dialmate_stepValue];
    if (step < 1.0) {
        NSInteger derived = (NSInteger)ceil(-log10(step) - 1e-9);
        return MAX(1, MIN(4, derived));
    }
    return 0;
}

- (double)axs_dialmate_snappedValue:(double)value {
    double minimum = [[self.specifier propertyForKey:@"min"] doubleValue];
    double maximum = [[self.specifier propertyForKey:@"max"] doubleValue];
    if (!isfinite(minimum)) minimum = 0.0;
    if (!isfinite(maximum) || maximum <= minimum) maximum = minimum + 1.0;
    if (!isfinite(value)) value = minimum;
    double step = [self axs_dialmate_stepValue];
    double snapped = round(value / step) * step;
    snapped = fmax(minimum, fmin(maximum, snapped));
    if (fabs(snapped) < 1e-7) snapped = 0.0;
    return snapped;
}

- (void)axs_dialmate_updateLabel {
    double snapped = [self axs_dialmate_snappedValue:self.slider.value];
    NSInteger decimals = [self axs_dialmate_decimals];
    id suffixObj = [self.specifier propertyForKey:@"valueSuffix"];
    NSString *suffix = [suffixObj isKindOfClass:[NSString class]] ? suffixObj : @"";
    NSString *text = [NSString stringWithFormat:@"%.*f%@", (int)decimals, snapped, suffix];
    self.valueLabel.text = text;
    self.slider.accessibilityValue = text;
}

- (void)axs_dialmate_sliderMoved:(UISlider *)sender {
    [self axs_dialmate_updateLabel];
    if (UIAccessibilityIsVoiceOverRunning()) {
        [self axs_dialmate_sliderCommitted:sender];
    }
}

- (void)axs_dialmate_sliderCommitted:(UISlider *)sender {
    double snapped = [self axs_dialmate_snappedValue:sender.value];
    sender.value = snapped;
    [self axs_dialmate_updateLabel];
    [self.handler axs_dialmate_setSliderValue:snapped specifier:self.specifier];
}

@end
