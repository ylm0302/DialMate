DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include AxsDialMateBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AxsDialMate AxsDialMateThermal AxsDialMateDaemons
AxsDialMate_FILES = Hooks/AxsDialMateMain.xm Hooks/AxsDialMateCallLocation.xm Hooks/AxsDialMatePhoneRecordTab.xm Hooks/AxsDialMateStatusBar.xm Hooks/AxsDialMateSpringBoard.xm Hooks/AxsDialMateSystemOps.xm $(wildcard Sources/*.m)
AxsDialMate_CFLAGS = -fobjc-arc -I./Headers -I./Sources
AxsDialMate_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore Contacts CallKit AudioToolbox AVFoundation
AxsDialMate_LIBRARIES = substrate sqlite3

AxsDialMateThermal_FILES = Hooks/AxsDialMateThermal.m Hooks/AxsDialMateUnknownPart.m Hooks/AxsDialMateLowPowerAutoLockPrefs.m Sources/AxsDialMateConfig.m
AxsDialMateThermal_CFLAGS = -fobjc-arc -I./Sources
AxsDialMateThermal_FRAMEWORKS = Foundation CoreFoundation
AxsDialMateThermal_LIBRARIES = substrate

AxsDialMateDaemons_FILES = Hooks/AxsDialMateDaemons.m Sources/AxsDialMateConfig.m
AxsDialMateDaemons_CFLAGS = -fobjc-arc -I./Sources
AxsDialMateDaemons_FRAMEWORKS = Foundation CoreFoundation
AxsDialMateDaemons_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += AxsDialMatePrefs AxsDialMateAudioService
include $(THEOS_MAKE_PATH)/aggregate.mk
