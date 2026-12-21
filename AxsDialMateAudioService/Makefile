include ../AxsDialMateBuild.mk
include $(THEOS)/makefiles/common.mk

TOOL_NAME = AxsDialMateAudioService
AxsDialMateAudioService_FILES = main.m AxsDialMateMP3Encoder.m ../Sources/AxsDialMateRecordStore.m
AxsDialMateAudioService_CFLAGS = -fobjc-arc -I../Sources -I../Vendor
AxsDialMateAudioService_LDFLAGS = ../Vendor/libmp3lame.a
AxsDialMateAudioService_FRAMEWORKS = Foundation CoreFoundation AVFoundation AudioToolbox
AxsDialMateAudioService_CODESIGN_FLAGS = -Sentitlements.plist
AxsDialMateAudioService_INSTALL_PATH = /usr/local/bin

include $(THEOS_MAKE_PATH)/tool.mk
