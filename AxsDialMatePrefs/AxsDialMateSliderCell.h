#pragma once

#import <Preferences/PSTableCell.h>
#import <Preferences/PSSpecifier.h>
#include <math.h>

@protocol AxsDialMateSliderCellHandler <NSObject>
- (double)axs_dialmate_sliderValueForSpecifier:(PSSpecifier *)specifier;
- (void)axs_dialmate_setSliderValue:(double)value specifier:(PSSpecifier *)specifier;
@end

@interface AxsDialMateSliderCell : PSTableCell
@property (nonatomic, weak) id<AxsDialMateSliderCellHandler> handler;
- (void)axs_dialmate_reloadState;
@end
