#
# RoundSettings — round the Settings app's grouped-table cells.
#

TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e

RS_VERSION := $(shell awk -F': *' '$$1 == "Version" { print $$2; exit }' control)
RS_PACKAGE_SCHEME ?= $(if $(THEOS_PACKAGE_SCHEME),$(THEOS_PACKAGE_SCHEME),rootful)

ifeq ($(strip $(RS_VERSION)),)
$(error Missing Version in control)
endif

ifeq ($(RS_PACKAGE_SCHEME),rootful)
unexport THEOS_PACKAGE_SCHEME
RS_PACKAGE_SUFFIX = arm-rootful
else ifeq ($(RS_PACKAGE_SCHEME),rootless)
export THEOS_PACKAGE_SCHEME = rootless
RS_PACKAGE_SUFFIX = arm64-rootless
else ifeq ($(RS_PACKAGE_SCHEME),roothide)
export THEOS_PACKAGE_SCHEME = roothide
RS_PACKAGE_SUFFIX = arm64e-roothide
else
$(error Unsupported RS_PACKAGE_SCHEME: $(RS_PACKAGE_SCHEME))
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RoundSettings
RoundSettings_FILES = Tweak.xm RSSettings.m
RoundSettings_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
RoundSettings_CFLAGS = -fobjc-arc -w
RoundSettings_LOGOS_DEFAULT_GENERATOR = internal

export THEOS_STRICT_LOGOS = 0
export ERROR_ON_WARNINGS = 0
export LOGOS_DEFAULT_GENERATOR = internal

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += roundsettingsprefs

include $(THEOS_MAKE_PATH)/aggregate.mk

clean::
	@rm -rf .theos packages

package-rootful::
	@rm -rf .theos
	@$(MAKE) all package RS_PACKAGE_SCHEME=rootful FINALPACKAGE=1

package-rootless::
	@rm -rf .theos
	@$(MAKE) all package RS_PACKAGE_SCHEME=rootless FINALPACKAGE=1

package-roothide::
	@if [ -d "$(THEOS_VENDOR_MODULE_PATH)/roothide" ] || [ -d "$(THEOS_MODULE_PATH)/roothide" ]; then \
		rm -rf .theos; \
		$(MAKE) all package RS_PACKAGE_SCHEME=roothide FINALPACKAGE=1; \
	elif [ "$$GITHUB_ACTIONS" = "true" ]; then \
		echo "error: roothide Theos package scheme is required in CI."; \
		exit 1; \
	else \
		echo "warning: roothide Theos package scheme not found; skipped roothide package."; \
	fi

all-packages::
	@rm -rf packages
	@mkdir -p packages
	@$(MAKE) package-rootful FINALPACKAGE=1
	@$(MAKE) package-rootless FINALPACKAGE=1
	@$(MAKE) package-roothide FINALPACKAGE=1

after-package::
	@mkdir -p packages
	@DEB=$$(cat "$(_THEOS_LOCAL_DATA_DIR)/last_package" 2>/dev/null || true); \
	 OUT="packages/RoundSettings_$(RS_VERSION)_$(RS_PACKAGE_SUFFIX).deb"; \
	 if [ -n "$$DEB" ] && [ -f "$$DEB" ]; then mv -f "$$DEB" "$$OUT"; fi
	@if [ "$(RS_PACKAGE_SCHEME)" = "rootful" ]; then \
		DYLIB="$(THEOS_OBJ_DIR)/RoundSettings.dylib"; \
		if [ -n "$$DYLIB" ]; then cp -f "$$DYLIB" packages/RoundSettings.dylib; fi; \
	fi
	@echo "==> built: packages/RoundSettings_$(RS_VERSION)_$(RS_PACKAGE_SUFFIX).deb"
