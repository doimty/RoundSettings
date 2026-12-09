TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = RoundSettingsPrefs

RoundSettingsPrefs_FILES = RoundSettingsRootListController.m
RoundSettingsPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics
RoundSettingsPrefs_PRIVATE_FRAMEWORKS = Preferences
RoundSettingsPrefs_INSTALL_PATH = /Library/PreferenceBundles
RoundSettingsPrefs_CFLAGS = -fobjc-arc -w
# Root.plist and the PreferenceLoader entry plist are copied into the bundle
# explicitly (theos only copies Resources/ by default).
RoundSettingsPrefs_RESOURCE_FILES = Root.plist RoundSettingsPrefs.plist
RoundSettingsPrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk
