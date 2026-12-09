TARGET := iphone:clang:latest:15.0
# arm64 ONLY — do not add arm64e back. The arm64e slice's ObjC class data is
# ptrauth-signed by this toolchain, and iOS 15.1.1 rejects it at load time:
# tapping the panel crashes Preferences in libobjc readClass (dlopen from
# PSListController lazyLoadBundle), KERN_INVALID_ADDRESS with a poisoned
# pointer-authentication failure. The same failure killed the main dylib's
# RSStyleState class (fixed by removing that class), but this bundle's class,
# RoundSettingsRootListController, is the panel's principal class and cannot
# be removed. The arm64 slice has no ptrauth-signed class data (the crashing
# pointer, the class's data pointer to its class_ro_t, is a plain pointer
# there), and arm64 code runs fine on arm64e devices, so the panel loads.
# The main tweak dylib stays universal — it has no ObjC class left.
export ARCHS = arm64

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = RoundSettingsPrefs

RoundSettingsPrefs_FILES = RoundSettingsRootListController.m
RoundSettingsPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics
RoundSettingsPrefs_PRIVATE_FRAMEWORKS = Preferences
RoundSettingsPrefs_INSTALL_PATH = /Library/PreferenceBundles
RoundSettingsPrefs_CFLAGS = -fobjc-arc -w
# The Preferences private framework is not on the linker's default search
# path for the theos SDKs; point it at the newest theos SDK's
# PrivateFrameworks dir (same approach as Vedette's prefs bundle). The
# header itself comes from theos/headers, so only the link needs this path.
# NOTE: the path is pinned to iPhoneOS16.5.sdk (the top SDK in theos/sdks);
# do not use a wildcard — plain sort puts iPhoneOS9.3.sdk last and its
# Preferences.tbd is simulator-only, which fails the device link.
RS_SDK_PRIVFW := $(THEOS)/sdks/iPhoneOS16.5.sdk/System/Library/PrivateFrameworks
ifneq ($(wildcard $(RS_SDK_PRIVFW)/Preferences.framework),)
RoundSettingsPrefs_LDFLAGS += -F$(RS_SDK_PRIVFW)
endif
# Fail loudly if the pinned SDK path is missing. Without this, a missing SDK
# would surface later as a confusing Preferences-framework link error (and
# the wildcard above would silently drop the search path).
before-all::
	@if [ ! -d "$(RS_SDK_PRIVFW)/Preferences.framework" ]; then \
		echo "error: pinned PrivateFrameworks SDK path missing: $(RS_SDK_PRIVFW)" >&2; \
		echo "error: update RS_SDK_PRIVFW in roundsettingsprefs/Makefile to a theos SDK that exists." >&2; \
		exit 1; \
	fi
# Root.plist and the PreferenceLoader entry plist are copied into the bundle
# explicitly (theos only copies Resources/ by default).
RoundSettingsPrefs_RESOURCE_FILES = Root.plist RoundSettingsPrefs.plist
RoundSettingsPrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk
