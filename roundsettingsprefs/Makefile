TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = RoundSettingsPrefs

RoundSettingsPrefs_FILES = RoundSettingsRootListController.m
RoundSettingsPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics
RoundSettingsPrefs_PRIVATE_FRAMEWORKS = Preferences
RoundSettingsPrefs_INSTALL_PATH = /Library/PreferenceBundles
RoundSettingsPrefs_CFLAGS = -fobjc-arc -w
# The Preferences private framework is not on the linker's default search
# path for the theos SDKs; point it at the newest SDK's PrivateFrameworks
# dir (same approach as Vedette's prefs bundle). The header itself comes
# from theos/headers, so only the link needs this path.
RS_SDK_PRIVFW := $(shell ls -d $(THEOS)/sdks/*.sdk/System/Library/PrivateFrameworks 2>/dev/null | sort | tail -1)
ifneq ($(RS_SDK_PRIVFW),)
RoundSettingsPrefs_LDFLAGS += -F$(RS_SDK_PRIVFW)
endif
# Root.plist and the PreferenceLoader entry plist are copied into the bundle
# explicitly (theos only copies Resources/ by default).
RoundSettingsPrefs_RESOURCE_FILES = Root.plist RoundSettingsPrefs.plist
RoundSettingsPrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk
