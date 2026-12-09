// RoundSettings — round the Settings app's grouped-table cells.
//
// Original implementation. The rounding mechanism (inset the row frame, then
// round the cell layer's own corners) is the standard card-cell approach;
// all code, structure and naming here are written for this tweak.
//
// Scope: the Preferences app only (see RoundSettings.plist, and the
// main-bundle check in %ctor). Only grouped tables are styled; plain tables
// pass through untouched.
//
// How the corners are decided: the corner set for a row is computed once per
// table layout pass, in -[UITableView layoutSubviews] (after %orig, while
// the row data is settled), from the row's position in its section. The
// cell-level -layoutSubviews only applies the stored corner set to the
// layer — it never queries the row count itself, so it cannot re-enter the
// table's row-data refresh.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>
#import "RSSettings.h"

// Private UITableViewCell accessor for its enclosing table (present since
// iOS 2); guarded with respondsToSelector at runtime.
@interface UITableViewCell (RSPrivate)
- (nullable UITableView *)_tableView;
@end

// ---------------------------------------------------------------------------
// Per-cell style state (associated object; restored on reuse / disable).
//
// Deliberately a plain C struct, NOT an ObjC class. The dylib must define
// no ObjC classes at all: on iOS 15.1.1 the runtime fails to authenticate
// the class_ro_t pointer of the former RSStyleState NSObject subclass while
// realizing the class during dlopen (readClass <- map_images), crashing
// Settings at launch before %ctor ever runs. A C struct has no class_ro_t,
// so there is nothing to authenticate. The struct is carried in an NSValue
// (a system class — it adds no class metadata to our binary); callers load
// it, mutate the local copy, and save it back. No malloc, nothing to leak.
//
// Two fields that used to hold objects are now scalars:
// - hostCornerCurve is a UTF-8 copy in a fixed buffer (nil -> empty string);
//   the layer's curve values are short constants ("circular"/"continuous").
// - hostBgView is a raw address, compared by pointer equality only and
//   never messaged, so a dangling address is harmless (the only effect of
//   a false match would be restoring a cornerRadius on the current
//   backgroundView). The state is cleared on prepareForReuse.
// ---------------------------------------------------------------------------
typedef struct {
    CGRect appliedBounds;
    CGFloat appliedRadius;
    CACornerMask appliedCorners;
    // Corner set assigned by the table-level layout pass (see RSTableDidLayout).
    CACornerMask assignedCorners;
    BOOL hasAssignedCorners;
    // Horizontal geometry the frame hook last applied (x/width only).
    CGFloat appliedOriginX;
    CGFloat appliedWidth;
    // Host layer values saved while our shape owns the cell layer.
    CGFloat hostCornerRadius;
    CACornerMask hostMaskedCorners;
    BOOL hostMasksToBounds;
    char hostCornerCurve[32];
    CGFloat hostBgCornerRadius;
    CGFloat hostContentCornerRadius;
    const void *hostBgView;
    BOOL ownsLayerShape;
} RSStyleState;

static char kRSStyleStateKey;
static NSHashTable<UITableViewCell *> *sRSCells; // weak, main-thread only

// Set by the crash-loop guard in %ctor; when set, every hook is a no-op.
static BOOL sRSHooksDisabled = NO;

// Load the per-cell state into *out. Returns NO when the cell has none.
static BOOL RSStateForCell(UITableViewCell *cell, RSStyleState *out) {
    NSValue *value = objc_getAssociatedObject(cell, &kRSStyleStateKey);
    if (!value) return NO;
    [value getValue:out];
    return YES;
}

// Save the per-cell state (read-modify-write: callers load, mutate the
// local copy, then save).
static void RSSaveState(UITableViewCell *cell, const RSStyleState *state) {
    NSValue *value = [NSValue valueWithBytes:state objCType:@encode(RSStyleState)];
    objc_setAssociatedObject(cell, &kRSStyleStateKey, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void RSClearState(UITableViewCell *cell) {
    objc_setAssociatedObject(cell, &kRSStyleStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void RSZeroState(RSStyleState *state) {
    memset(state, 0, sizeof(*state));
}

static UITableView *RSTableForCell(UITableViewCell *cell) {
    if ([cell respondsToSelector:@selector(_tableView)]) {
        UITableView *table = [cell _tableView];
        if (table) return table;
    }
    UIView *parent = cell.superview;
    for (NSUInteger depth = 0; parent && depth < 24; ++depth, parent = parent.superview) {
        if ([parent isKindOfClass:UITableView.class]) return (UITableView *)parent;
    }
    return nil;
}

// Only grouped tables get the card treatment; plain tables are untouched.
static BOOL RSShouldStyleCell(UITableViewCell *cell, UITableView **outTable) {
    UITableView *table = RSTableForCell(cell);
    if (outTable) *outTable = table;
    if (!table) return NO;
    return table.style == UITableViewStyleGrouped;
}

static void RSRestoreStyle(UITableViewCell *cell) {
    RSStyleState state;
    if (!RSStateForCell(cell, &state)) return;
    if (state.ownsLayerShape) {
        // Restore without implicit animation: a radius change mid-scroll or
        // during reuse would otherwise visibly animate.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        cell.layer.cornerRadius = state.hostCornerRadius;
        cell.layer.maskedCorners = state.hostMaskedCorners;
        cell.layer.masksToBounds = state.hostMasksToBounds;
        cell.layer.cornerCurve = state.hostCornerCurve[0]
            ? [NSString stringWithUTF8String:state.hostCornerCurve] : nil;
        [CATransaction commit];
        if (cell.backgroundView == (__bridge UIView *)state.hostBgView) {
            cell.backgroundView.layer.cornerRadius = state.hostBgCornerRadius;
        }
        cell.contentView.layer.cornerRadius = state.hostContentCornerRadius;
        state.ownsLayerShape = NO;
        state.hostBgView = NULL;
    }
    state.appliedBounds = CGRectZero;
    state.appliedRadius = 0;
    state.appliedCorners = 0;
    state.assignedCorners = 0;
    state.hasAssignedCorners = NO;
    state.appliedOriginX = 0;
    state.appliedWidth = 0;
    RSSaveState(cell, &state);
}

// The cell layer owns the rounded shape (cornerRadius + maskedCorners +
// continuous curve + masksToBounds). The selectedBackgroundView is a
// subview of the cell, so the cell layer's masksToBounds clips the tap
// highlight to the same shape — it needs no mask of its own.
static void RSApplyStyle(UITableViewCell *cell) {
    if (sRSHooksDisabled || !NSThread.isMainThread) return;
    RSConfig config = RSConfigCurrent();
    if (!config.enabled) { RSRestoreStyle(cell); return; }
    UITableView *table = nil;
    if (!RSShouldStyleCell(cell, &table)) { RSRestoreStyle(cell); return; }
    if (!isfinite(cell.bounds.size.width) || !isfinite(cell.bounds.size.height) ||
        cell.bounds.size.width <= 0 || cell.bounds.size.height <= 0) return;
    // Pin the background and content to the cell frame on BOTH sides.
    // iOS 15's grouped table lays the background out relative to the
    // table's own system margins (its right edge stays pinned to the
    // system's right margin), so merely moving the cell frame leaves
    // the card narrowed on the left only and the accessory hanging
    // past the card. Forcing the background/content to the cell bounds
    // makes the card follow the (symmetric, inset) cell frame exactly.
    // Runs before the fast path below, so it holds on every layout
    // pass even when the layer geometry is unchanged.
    // The contentView is only pinned when the cell is not editing:
    // swipe-to-delete and reorder slide the contentView, and pinning
    // it would fight that animation (the origin.x check covers the
    // swipe transient, before `editing` is set).
    if (cell.backgroundView) cell.backgroundView.frame = cell.bounds;
    if (cell.selectedBackgroundView) cell.selectedBackgroundView.frame = cell.bounds;
    if (!cell.editing && !cell.showingDeleteConfirmation &&
        cell.contentView.frame.origin.x >= 0) {
        cell.contentView.frame = cell.bounds;
    }
    RSStyleState state;
    if (!RSStateForCell(cell, &state)) RSZeroState(&state);
    if (!sRSCells) sRSCells = [NSHashTable weakObjectsHashTable];
    [sRSCells addObject:cell];
    // Corner set comes from the table-level layout pass. Until it has run
    // for this cell, keep the previous corners — never fall back to
    // "middle", and never query the row count from inside a cell layout
    // pass (that is the re-entrancy risk this design removes).
    CACornerMask corners = state.hasAssignedCorners ? state.assignedCorners : state.appliedCorners;
    CGFloat radius = MIN(config.cornerRadius, MIN(cell.bounds.size.width, cell.bounds.size.height) / 2.0);
    // Radius <= 0.5 pt means no rounding (radius 0), not a rectangular mask.
    if (radius <= 0.5) { radius = 0; corners = 0; }
    // Fast path: identical geometry already applied. Rows lay out many times
    // per scroll, and touching the layer each pass is visible jank.
    if (state.ownsLayerShape &&
        CGRectEqualToRect(state.appliedBounds, cell.bounds) &&
        state.appliedRadius == radius && state.appliedCorners == corners) {
        return;
    }
    if (!state.ownsLayerShape) {
        state.hostCornerRadius = cell.layer.cornerRadius;
        state.hostMaskedCorners = cell.layer.maskedCorners;
        state.hostMasksToBounds = cell.layer.masksToBounds;
        const char *curveUTF8 = cell.layer.cornerCurve.UTF8String;
        if (!curveUTF8) curveUTF8 = "";
        strncpy(state.hostCornerCurve, curveUTF8, sizeof(state.hostCornerCurve) - 1);
        state.hostCornerCurve[sizeof(state.hostCornerCurve) - 1] = '\0';
        state.hostBgCornerRadius = cell.backgroundView.layer.cornerRadius;
        state.hostContentCornerRadius = cell.contentView.layer.cornerRadius;
        state.hostBgView = (__bridge const void *)cell.backgroundView;
        state.ownsLayerShape = YES;
    }
    // The host may round grouped cells itself; two radii on one corner read
    // as a notch, so the host value is cleared while our shape owns it.
    cell.backgroundView.layer.cornerRadius = 0;
    cell.contentView.layer.cornerRadius = 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    cell.layer.cornerRadius = radius;
    cell.layer.maskedCorners = corners;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    // Rounded: clip content to the shape. Square (radius 0): keep the
    // host's clipping behaviour instead of forcing it off.
    cell.layer.masksToBounds = (radius > 0.5) ? YES : state.hostMasksToBounds;
    [CATransaction commit];
    state.appliedBounds = cell.bounds;
    state.appliedRadius = radius;
    state.appliedCorners = corners;
    RSSaveState(cell, &state);
}

// Corner sets for the visible rows, computed once per table layout pass,
// after the table's own layout has finished (row data settled). Runs on
// every layout pass so insert/delete immediately fixes the neighbours;
// visible cells only, never creates cells.
static void RSTableDidLayout(UITableView *table) {
    if (sRSHooksDisabled || !NSThread.isMainThread) return;
    RSConfig config = RSConfigCurrent();
    if (!config.enabled) return;
    if (table.style != UITableViewStyleGrouped) return;
    NSArray<NSIndexPath *> *visible = table.indexPathsForVisibleRows;
    if (!visible || visible.count == 0) return;
    NSMutableDictionary<NSNumber *, NSNumber *> *rowsBySection = [NSMutableDictionary dictionary];
    for (NSIndexPath *path in visible) {
        NSNumber *sectionKey = @(path.section);
        NSNumber *rowsNum = rowsBySection[sectionKey];
        if (!rowsNum) {
            rowsNum = @([table numberOfRowsInSection:path.section]);
            rowsBySection[sectionKey] = rowsNum;
        }
        NSInteger rows = rowsNum.integerValue;
        // Row data may be mid-update; only trust index paths inside the
        // count, and keep the previous corners for anything else.
        if (path.row < 0 || path.row >= rows) continue;
        UITableViewCell *cell = [table cellForRowAtIndexPath:path];
        if (!cell) continue;
        CACornerMask corners = 0;
        if (path.row == 0) corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (path.row == rows - 1) corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        RSStyleState state;
        if (!RSStateForCell(cell, &state)) RSZeroState(&state);
        if (!state.hasAssignedCorners || state.assignedCorners != corners) {
            state.assignedCorners = corners;
            state.hasAssignedCorners = YES;
            RSSaveState(cell, &state);
            RSApplyStyle(cell);
        }
    }
}

static CGRect RSInsetFrame(CGRect frame, CGFloat inset) {
    if (inset <= 0 || frame.size.width <= 2.0 * inset) return frame;
    CGRect out = frame;
    out.origin.x += inset;
    out.size.width -= 2.0 * inset;
    return out;
}

// ---------------------------------------------------------------------------
// Cell hooks. UITableViewCell is the base class; PSTableCell (the Settings
// cell class, Preferences framework) inherits from it and does not override
// setFrame:/layoutSubviews in the theos Preferences headers, so the base
// hooks cover Settings rows.
// ---------------------------------------------------------------------------
%hook UITableViewCell

- (void)setFrame:(CGRect)frame {
    if (sRSHooksDisabled) { %orig; return; }
    RSConfig config = RSConfigCurrent();
    if (!NSThread.isMainThread || !config.enabled) { %orig; return; }
    CGFloat inset = config.sideInset;
    if (inset <= 0) { %orig; return; }
    UITableView *table = RSTableForCell(self);
    CGRect target;
    if (table) {
        if (table.style != UITableViewStyleGrouped) {
            RSStyleState state;
            if (RSStateForCell(self, &state)) {
                state.appliedOriginX = 0;
                state.appliedWidth = 0;
                RSSaveState(self, &state);
            }
            %orig; return;
        }
        // iOS 15 grouped tables ALREADY inset the cell frame by the
        // system grouped margin (20pt/side on a 428pt screen), so the
        // incoming frame is the system-inset frame, not full-width.
        // Inset RELATIVE to it, so our sideInset composes with (adds
        // to) the system margin instead of replacing it. The old code
        // derived an absolute frame from the table width (x = inset,
        // width = tableW - 2*inset), which assumed the cell started
        // full-width; it doesn't, so the left edge moved by the inset
        // while the right edge stayed pinned to the system's margin
        // and the accessory was pushed past the card.
        // The stored values guard the relative inset: if the incoming
        // frame already is our target (the host handing it back with
        // a new y/height), pass it through instead of insetting twice.
        RSStyleState state;
        if (RSStateForCell(self, &state) && state.appliedOriginX == frame.origin.x &&
            state.appliedWidth == frame.size.width) {
            %orig; return;
        }
        target = RSInsetFrame(frame, inset);
    } else {
        // First setFrame: before the cell joins its table. Inset relative
        // to the incoming frame so it never flashes full-width; the table
        // pass corrects the geometry once the table is known. The stored
        // values guard the provisional inset: deriving it from the incoming
        // frame again would inset twice.
        RSStyleState state;
        if (RSStateForCell(self, &state) && state.appliedOriginX == frame.origin.x &&
            state.appliedWidth == frame.size.width) {
            %orig; return;
        }
        target = RSInsetFrame(frame, inset);
        if (CGRectEqualToRect(target, frame)) { %orig; return; }
    }
    // Idempotency on horizontal geometry only: if the cell is already at
    // the target x/width, pass the frame through so y/height move freely.
    if (target.origin.x == frame.origin.x && target.size.width == frame.size.width) {
        %orig; return;
    }
    RSStyleState state;
    if (!RSStateForCell(self, &state)) RSZeroState(&state);
    state.appliedOriginX = target.origin.x;
    state.appliedWidth = target.size.width;
    RSSaveState(self, &state);
    %orig(target);
}

- (void)layoutSubviews {
    %orig;
    RSApplyStyle(self);
}

- (void)prepareForReuse {
    RSRestoreStyle(self);
    RSClearState(self);
    [sRSCells removeObject:self];
    %orig;
}

%end

// ---------------------------------------------------------------------------
// Table hook: assigns the corner set for visible rows after the table's own
// layout pass (see RSTableDidLayout). The hook is a no-op for plain tables
// and when the tweak is off.
// ---------------------------------------------------------------------------
%hook UITableView

- (void)layoutSubviews {
    %orig;
    RSTableDidLayout(self);
}

%end

// ---------------------------------------------------------------------------
// Section spacing. PSListController is the Settings lists' table delegate
// (it conforms to UITableViewDelegate per the theos Preferences headers), so
// its header/footer heights are the gaps between sections. These two hooks
// are installed only if the class actually implements the methods — if a
// future iOS moves them, the feature stays off instead of collapsing every
// header to zero. Resolved via dlsym like other tweaks in this workspace;
// no substrate.h dependency at compile time.
// ---------------------------------------------------------------------------
typedef CGFloat (*RSHeightForSectionIMP)(id, SEL, UITableView *, NSInteger);
static RSHeightForSectionIMP sRSOrigHeaderHeight = NULL;
static RSHeightForSectionIMP sRSOrigFooterHeight = NULL;

// Sentinel heights must never have spacing added: UITableViewAutomaticDimension
// (-1), 0 and CGFLOAT_MIN mean "no header/footer" (or "automatic"), and any
// non-finite or sub-point height is not a real height. Adding spacing to
// one of those (e.g. -1 + 8 = 7) would squash an automatic header/footer.
static CGFloat RSGuardedSpacingHeight(CGFloat height, RSConfig config) {
    if (!config.enabled || config.sectionSpacing <= 0) return height;
    if (!isfinite(height) || height < 0 || height <= 1.0) return height;
    return height + config.sectionSpacing;
}

static CGFloat RSHeaderHeight(id self, SEL cmd, UITableView *tableView, NSInteger section) {
    CGFloat height = sRSOrigHeaderHeight ? sRSOrigHeaderHeight(self, cmd, tableView, section) : 0;
    return RSGuardedSpacingHeight(height, RSConfigCurrent());
}

static CGFloat RSFooterHeight(id self, SEL cmd, UITableView *tableView, NSInteger section) {
    CGFloat height = sRSOrigFooterHeight ? sRSOrigFooterHeight(self, cmd, tableView, section) : 0;
    return RSGuardedSpacingHeight(height, RSConfigCurrent());
}

typedef void (*RSHookMessageExFn)(Class, SEL, IMP, IMP *);

static void RSInstallSpacingHooks(void) {
    Class listController = NSClassFromString(@"PSListController");
    if (!listController) return;
    RSHookMessageExFn hook = (RSHookMessageExFn)dlsym(RTLD_DEFAULT, "MSHookMessageEx");
    if (!hook) return;
    if (class_getInstanceMethod(listController, @selector(tableView:heightForHeaderInSection:))) {
        hook(listController, @selector(tableView:heightForHeaderInSection:),
             (IMP)RSHeaderHeight, (IMP *)&sRSOrigHeaderHeight);
    }
    if (class_getInstanceMethod(listController, @selector(tableView:heightForFooterInSection:))) {
        hook(listController, @selector(tableView:heightForFooterInSection:),
             (IMP)RSFooterHeight, (IMP *)&sRSOrigFooterHeight);
    }
}

// ---------------------------------------------------------------------------
// Live refresh: the prefs panel posts RSReloadNotification on every change.
// Radius/inset re-layout is cheap and unanimated, so known cells re-lay out
// on every change (live preview while dragging). Height re-queries
// (beginUpdates/endUpdates, reloadData) are the expensive, animated part:
// they run once, 100 ms after the last change, so a slider drag does not
// stack one endUpdates animation per step. The generation counter is the
// debounce — there is no queued flag to leak on any exit path.
// ---------------------------------------------------------------------------
static NSUInteger sRSRefreshGeneration = 0;

static void RSRefreshCellsOnly(void) {
    if (!NSThread.isMainThread || !sRSCells) return;
    for (UITableViewCell *cell in sRSCells.allObjects) [cell setNeedsLayout];
}

static void RSRefreshTables(void) {
    if (!NSThread.isMainThread) return;
    if (!sRSCells) return;
    NSArray<UITableViewCell *> *cells = sRSCells.allObjects;
    NSMutableSet<UITableView *> *tables = [NSMutableSet set];
    for (UITableViewCell *cell in cells) {
        UITableView *table = RSTableForCell(cell);
        if (table) [tables addObject:table];
        [cell setNeedsLayout];
    }
    for (UITableView *table in tables) {
        // Our own prefs page must not be rebuilt mid-drag: re-query heights
        // and re-lay out without recreating cells. Other lists can reload.
        id delegate = table.delegate;
        BOOL ownPage = delegate && [NSStringFromClass([delegate class]) containsString:@"RoundSettings"];
        if (ownPage) {
            [table beginUpdates];
            [table endUpdates];
        } else {
            [table reloadData];
        }
    }
}

static void RSReloadNotificationCallback(CFNotificationCenterRef center, void *observer,
                                         CFStringRef name, const void *object,
                                         CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RSReloadNotificationCallback(NULL, NULL, NULL, NULL, NULL);
        });
        return;
    }
    if (sRSHooksDisabled) return;
    RSConfigReload();
    RSRefreshCellsOnly();
    NSUInteger generation = ++sRSRefreshGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (generation != sRSRefreshGeneration) return;
        RSRefreshTables();
    });
}

// ---------------------------------------------------------------------------
// Crash-loop escape: if Settings crashes within ~5 s of launch three times
// in a row, assume our hooks are the cause and stop installing them. A
// launch that survives 5 s resets the counter — including a disabled launch,
// so the hooks re-arm on the next launch (self-recovery). The kill switch
// lives inside Settings, so a launch crash is the worst case.
//
// NOTE: this guard only helps once the dylib is loaded — it runs in %ctor.
// A crash during dlopen itself (e.g. the ObjC runtime failing to realize a
// class while mapping the image, as RSStyleState did on iOS 15.1.1) happens
// before %ctor, so no counter can catch it; that failure mode has to be
// removed from the binary instead (see RSStyleState above).
// ---------------------------------------------------------------------------
static void RSResetLaunchCountAfterDelay(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        long zero = 0;
        CFNumberRef zeroNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberLongType, &zero);
        CFPreferencesSetAppValue(CFSTR("RSLaunchCount"),
                                 zeroNum, (__bridge CFStringRef)RSPreferencesDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)RSPreferencesDomain);
        if (zeroNum) CFRelease(zeroNum);
    });
}

static void RSCheckCrashLoop(void) {
    CFStringRef domain = (__bridge CFStringRef)RSPreferencesDomain;
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("RSLaunchCount"), domain);
    long count = 0;
    if (value) {
        if (CFGetTypeID(value) == CFNumberGetTypeID()) {
            CFNumberGetValue((CFNumberRef)value, kCFNumberLongType, &count);
        }
        CFRelease(value);
    }
    if (count >= 3) {
        sRSHooksDisabled = YES;
        RSResetLaunchCountAfterDelay();
        return;
    }
    long next = count + 1;
    CFNumberRef nextNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberLongType, &next);
    CFPreferencesSetAppValue(CFSTR("RSLaunchCount"), nextNum, domain);
    CFPreferencesAppSynchronize(domain);
    if (nextNum) CFRelease(nextNum);
    RSResetLaunchCountAfterDelay();
}

%ctor {
    // Only the real Preferences app. The filter already scopes the load,
    // but the Preferences framework shares the com.apple.Preferences bundle
    // identifier, so a Bundles filter alone cannot tell the app apart from
    // any other process that loads the framework — the main-bundle check
    // is the definitive gate.
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (![bundleID isEqualToString:@"com.apple.Preferences"]) return;
    RSCheckCrashLoop();
    if (sRSHooksDisabled) return;
    RSConfigReload();
    RSInstallSpacingHooks();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        RSReloadNotificationCallback, (__bridge CFStringRef)RSReloadNotification, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}
