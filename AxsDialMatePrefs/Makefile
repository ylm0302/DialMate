include ../AxsDialMateBuild.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AxsDialMatePrefs
AxsDialMatePrefs_FILES = $(wildcard *.m) ../Sources/AxsDialMateCallBlockRule.m ../Sources/AxsDialMateGuardDatabase.m ../Sources/AxsDialMateNumberSearch.m ../Sources/AxsDialMateBatteryInfo.m ../Sources/AxsDialMateBatteryDetailView.m ../Sources/AxsDialMateCPUFrequency.m ../Sources/AxsDialMateNetSpeed.m ../Sources/AxsDialMateRecentsStyle.m ../Sources/AxsDialMateTimeFormat.m ../Sources/AxsDialMateRecordStore.m ../Sources/AxsDialMateRecordingsViewController.m ../Sources/AxsDialMateBlockedStore.m ../Sources/AxsDialMateBlockedCallsViewController.m
AxsDialMatePrefs_CFLAGS = -fobjc-arc -I../Sources
AxsDialMatePrefs_FRAMEWORKS = UIKit Foundation CoreFoundation AudioToolbox AVFoundation UniformTypeIdentifiers
AxsDialMatePrefs_PRIVATE_FRAMEWORKS = Preferences
AxsDialMatePrefs_LIBRARIES = sqlite3
AxsDialMatePrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
