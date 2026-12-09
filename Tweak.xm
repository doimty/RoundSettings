// RoundSettings — round the Settings app's grouped-table cells.
//
// Original implementation. The rounding mechanism (inset the row frame, then
// clip it with a per-position rounded-rect mask) is the standard card-cell
// approach; all code, structure and naming here are written for this tweak.
//
// Scope: the Preferences app only (see RoundSettings.plist). Only grouped
// tables are styled; plain tables pass through untouched.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "RSSettings.h"

// ---------------------------------------------------------------------------
// Per-cell style state (associated object; restored on reuse / disable).
// ---------------------------------------------------------------------------
@interface RSStyleState : NSObject
@property (nonatomic, strong) CAShapeLayer *maskLayer;
@property (nonatomic, strong) CAShapeLayer *selectedMaskLayer;
@property (nonatomic) CGRect appliedBounds;
@property (nonatomic) CGFloat appliedRadius;
@property (nonatomic) NSUInteger appliedCorners;
@property (nonatomic) CGRect appliedFrame;
@property (nonatomic) CGFloat hostCornerRadius;
@property (nonatomic) CGFloat hostBgCornerRadius;
@property (nonatomic) CGFloat hostContentCornerRadius;
@property (nonatomic, weak) UIView *hostBgView;
@property (nonatomic) BOOL ownsHostRadius;
@end
@implementation RSStyleState @end

static char kRSStyleStateKey;
static NSHashTable<UITableViewCell *> *sRSCells; // weak, main-thread only

static RSStyleState *RSStateForCell(UITableViewCell *cell, BOOL create) {
    RSStyleState *state = objc_getAssociatedObject(cell, &kRSStyleStateKey);
    if (!state && create) {
        state = [RSStyleState new];
        objc_setAssociatedObject(cell, &kRSStyleStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static UITableView *RSTableForCell(UITableViewCell *cell) {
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
    RSStyleState *state = RSStateForCell(cell, NO);
    if (!state) return;
    if (state.maskLayer && cell.layer.mask == state.maskLayer) cell.layer.mask = nil;
    UIView *selected = cell.selectedBackgroundView;
    if (state.selectedMaskLayer && selected && selected.layer.mask == state.selectedMaskLayer) {
        selected.layer.mask = nil;
    }
    if (state.ownsHostRadius) {
        cell.layer.cornerRadius = state.hostCornerRadius;
        if (cell.backgroundView == state.hostBgView) {
            cell.backgroundView.layer.cornerRadius = state.hostBgCornerRadius;
        }
        cell.contentView.layer.cornerRadius = state.hostContentCornerRadius;
        state.ownsHostRadius = NO;
        state.hostBgView = nil;
    }
    state.maskLayer = nil;
    state.selectedMaskLayer = nil;
    state.appliedBounds = CGRectZero;
    state.appliedRadius = 0;
    state.appliedCorners = 0;
    state.appliedFrame = CGRectZero;
}

static void RSApplyStyle(UITableViewCell *cell) {
    if (!NSThread.isMainThread) return;
    RSConfig config = RSConfigCurrent();
    if (!config.enabled) { RSRestoreStyle(cell); return; }
    UITableView *table = nil;
    if (!RSShouldStyleCell(cell, &table)) { RSRestoreStyle(cell); return; }
    if (!isfinite(cell.bounds.size.width) || !isfinite(cell.bounds.size.height) ||
        cell.bounds.size.width <= 0 || cell.bounds.size.height <= 0) return;
    // Position in the section: first row rounds the top corners, last row the
    // bottom corners, a lone row all four, middle rows stay square so the
    // section reads as one continuous card. A nil index path (cell not
    // registered yet) falls back to a middle row and is refined on the next
    // pass. Reading the row count here is safe: unlike heightForRow, this
    // does not re-enter the table's row-data refresh.
    NSIndexPath *path = [table indexPathForCell:cell];
    NSInteger rows = path ? [table numberOfRowsInSection:path.section] : 0;
    BOOL first = path ? path.row == 0 : NO;
    BOOL last = path && rows > 0 && path.row == rows - 1;
    CGFloat radius = MIN(config.cornerRadius, MIN(cell.bounds.size.width, cell.bounds.size.height) / 2.0);
    UIRectCorner corners = 0;
    if (first) corners |= UIRectCornerTopLeft | UIRectCornerTopRight;
    if (last) corners |= UIRectCornerBottomLeft | UIRectCornerBottomRight;
    if (radius <= 0.5) corners = 0;
    RSStyleState *state = RSStateForCell(cell, YES);
    if (!sRSCells) sRSCells = [NSHashTable weakObjectsHashTable];
    [sRSCells addObject:cell];
    // Fast path: identical geometry already applied. Rows lay out many times
    // per scroll, and rebuilding the path each pass is visible jank.
    if (state.maskLayer && cell.layer.mask == state.maskLayer &&
        CGRectEqualToRect(state.appliedBounds, cell.bounds) &&
        state.appliedRadius == radius && state.appliedCorners == corners) {
        return;
    }
    if (!state.maskLayer) state.maskLayer = [CAShapeLayer layer];
    CAShapeLayer *mask = state.maskLayer;
    mask.frame = cell.bounds;
    if (corners == 0) {
        mask.path = [UIBezierPath bezierPathWithRect:cell.bounds].CGPath;
    } else {
        mask.path = [UIBezierPath bezierPathWithRoundedRect:cell.bounds
                                        byRoundingCorners:corners
                                              cornerRadii:CGSizeMake(radius, radius)].CGPath;
    }
    if (cell.layer.mask != mask) cell.layer.mask = mask;
    // The host may round grouped cells itself; two radii on one corner read
    // as a notch, so the host value is cleared while our mask owns the shape.
    if (!state.ownsHostRadius) {
        state.hostCornerRadius = cell.layer.cornerRadius;
        state.hostBgCornerRadius = cell.backgroundView.layer.cornerRadius;
        state.hostContentCornerRadius = cell.contentView.layer.cornerRadius;
        state.hostBgView = cell.backgroundView;
        state.ownsHostRadius = YES;
    }
    cell.layer.cornerRadius = 0;
    cell.backgroundView.layer.cornerRadius = 0;
    cell.contentView.layer.cornerRadius = 0;
    state.appliedBounds = cell.bounds;
    state.appliedRadius = radius;
    state.appliedCorners = corners;
    // The tap highlight follows the same shape.
    UIView *selected = cell.selectedBackgroundView;
    if (selected) {
        if (!state.selectedMaskLayer) state.selectedMaskLayer = [CAShapeLayer layer];
        CAShapeLayer *selectedMask = state.selectedMaskLayer;
        selectedMask.frame = selected.bounds;
        if (corners == 0) {
            selectedMask.path = [UIBezierPath bezierPathWithRect:selected.bounds].CGPath;
        } else {
            selectedMask.path = [UIBezierPath bezierPathWithRoundedRect:selected.bounds
                                                   byRoundingCorners:corners
                                                         cornerRadii:CGSizeMake(radius, radius)].CGPath;
        }
        if (selected.layer.mask != selectedMask) selected.layer.mask = selectedMask;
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
    RSConfig config = RSConfigCurrent();
    if (!NSThread.isMainThread || !config.enabled) { %orig; return; }
    if (!RSShouldStyleCell(self, NULL)) { %orig; return; }
    RSStyleState *state = RSStateForCell(self, NO);
    // The host can hand back the frame it just received; insetting again
    // would walk the row left and clip its leading icon.
    if (state && CGRectEqualToRect(state.appliedFrame, frame)) { %orig; return; }
    CGRect target = RSInsetFrame(frame, config.sideInset);
    if (!CGRectEqualToRect(target, frame)) {
        state = RSStateForCell(self, YES);
        state.appliedFrame = target;
    } else if (state) {
        state.appliedFrame = CGRectZero;
    }
    %orig(target);
}

- (void)layoutSubviews {
    %orig;
    RSApplyStyle(self);
}

- (void)prepareForReuse {
    RSRestoreStyle(self);
    objc_setAssociatedObject(self, &kRSStyleStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sRSCells removeObject:self];
    %orig;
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

static CGFloat RSHeaderHeight(id self, SEL cmd, UITableView *tableView, NSInteger section) {
    CGFloat height = sRSOrigHeaderHeight ? sRSOrigHeaderHeight(self, cmd, tableView, section) : 0;
    RSConfig config = RSConfigCurrent();
    if (config.enabled && config.sectionSpacing > 0) height += config.sectionSpacing;
    return height;
}

static CGFloat RSFooterHeight(id self, SEL cmd, UITableView *tableView, NSInteger section) {
    CGFloat height = sRSOrigFooterHeight ? sRSOrigFooterHeight(self, cmd, tableView, section) : 0;
    RSConfig config = RSConfigCurrent();
    if (config.enabled && config.sectionSpacing > 0) height += config.sectionSpacing;
    return height;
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
// ---------------------------------------------------------------------------
static BOOL sRSRefreshQueued = NO;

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
    RSConfigReload();
    if (sRSRefreshQueued) return;
    sRSRefreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sRSRefreshQueued = NO;
        RSRefreshTables();
    });
}

%ctor {
    RSConfigReload();
    RSInstallSpacingHooks();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        RSReloadNotificationCallback, (__bridge CFStringRef)RSReloadNotification, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}
