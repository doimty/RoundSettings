// RSSettings — RoundSettings preference values.

#import "RSSettings.h"
#import <CoreFoundation/CoreFoundation.h>

NSString * const RSPreferencesDomain = @"com.doimty.roundsettings";
NSString * const RSReloadNotification = @"com.doimty.roundsettings/ReloadPrefs";

static RSConfig sRSConfig = { YES, 12.0, 10.0, 8.0 };
static BOOL sRSConfigLoaded = NO;

static double RSClampedDouble(CFPropertyListRef value, double fallback, double lo, double hi) {
    double result = fallback;
    if (value) {
        if (CFGetTypeID(value) == CFNumberGetTypeID()) {
            double raw = 0;
            if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &raw) && isfinite(raw)) result = raw;
        } else if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
            result = CFBooleanGetValue((CFBooleanRef)value) ? 1.0 : 0.0;
        }
    }
    if (!isfinite(result)) result = fallback;
    if (result < lo) result = lo;
    if (result > hi) result = hi;
    return result;
}

static BOOL RSBool(CFPropertyListRef value, BOOL fallback) {
    if (!value) return fallback;
    if (CFGetTypeID(value) == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)value);
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        double raw = 0;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &raw)) return raw != 0;
    }
    return fallback;
}

void RSConfigReload(void) {
    CFStringRef domain = (__bridge CFStringRef)RSPreferencesDomain;
    CFPropertyListRef enabled = CFPreferencesCopyAppValue(CFSTR("enabled"), domain, kCFPreferencesCurrentUser);
    CFPropertyListRef radius = CFPreferencesCopyAppValue(CFSTR("cornerRadius"), domain, kCFPreferencesCurrentUser);
    CFPropertyListRef inset = CFPreferencesCopyAppValue(CFSTR("sideInset"), domain, kCFPreferencesCurrentUser);
    CFPropertyListRef spacing = CFPreferencesCopyAppValue(CFSTR("sectionSpacing"), domain, kCFPreferencesCurrentUser);
    sRSConfig.enabled = RSBool(enabled, YES);
    sRSConfig.cornerRadius = (CGFloat)RSClampedDouble(radius, 12.0, 0.0, 24.0);
    sRSConfig.sideInset = (CGFloat)RSClampedDouble(inset, 10.0, 0.0, 32.0);
    sRSConfig.sectionSpacing = (CGFloat)RSClampedDouble(spacing, 8.0, 0.0, 30.0);
    sRSConfigLoaded = YES;
    if (enabled) CFRelease(enabled);
    if (radius) CFRelease(radius);
    if (inset) CFRelease(inset);
    if (spacing) CFRelease(spacing);
}

RSConfig RSConfigCurrent(void) {
    if (!sRSConfigLoaded) RSConfigReload();
    return sRSConfig;
}
