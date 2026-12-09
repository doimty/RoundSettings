// RSSettings — RoundSettings preference values.
//
// Domain: com.doimty.roundsettings
// Read with CFPreferences so the tweak (Preferences process) always sees the
// values the PreferenceLoader panel wrote, without depending on the panel.

#import <Foundation/Foundation.h>

typedef struct {
    BOOL enabled;
    CGFloat cornerRadius;   // 0..24 pt, default 12
    CGFloat sideInset;      // 0..32 pt, default 10
    CGFloat sectionSpacing; // 0..30 pt, default 8
} RSConfig;

extern NSString * const RSPreferencesDomain;
extern NSString * const RSReloadNotification;

// C functions: Tweak.xm is compiled as Objective-C++, so the declarations
// need C linkage to match the Objective-C implementation in RSSettings.m.
#ifdef __cplusplus
extern "C" {
#endif

RSConfig RSConfigCurrent(void);
void RSConfigReload(void);

#ifdef __cplusplus
}
#endif
