#import "ArcLook.h"
#import "Sources.h"
#import <Carbon/Carbon.h>

static NSColor *ArcRGB(NSArray *c) {
    if (![c isKindOfClass:NSArray.class] || c.count != 3) return nil;
    for (id channel in c)
        if (![channel isKindOfClass:NSNumber.class] || !isfinite([channel doubleValue]) ||
            [channel doubleValue] < 0 || [channel doubleValue] > 1) return nil;
    return [NSColor colorWithSRGBRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:1];
}
static NSColor *ArcBytes(int r, int g, int b) { return [NSColor colorWithSRGBRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1]; }

@implementation ArcTheme
+ (ArcTheme *)named:(NSString *)space dark:(BOOL)systemDark {
    static NSDictionary *saved;
    static NSMutableDictionary *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *data = [NSData dataWithContentsOfFile:DPAppSupport(@"DiaPatches/arc-themes.json")];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        saved = [json isKindOfClass:NSDictionary.class] ? json : @{};
        made = [NSMutableDictionary new];
    });
    NSString *key = [NSString stringWithFormat:@"%d%@", systemDark, space ?: @""];
    ArcTheme *theme = made[key];
    if (theme) return theme;
    theme = [ArcTheme new];
    NSDictionary *info = space ? saved[space] : nil;
    if (![info isKindOfClass:NSDictionary.class]) info = nil;
    if ([info[@"icon"] isKindOfClass:NSString.class] && [info[@"icon"] length] <= 24) theme.icon = info[@"icon"];
    NSArray *stops = info[@"colors"];
    NSMutableArray *colors = [NSMutableArray new];
    if ([stops isKindOfClass:NSArray.class] && stops.count <= 3) {
        for (id raw in stops) {
            NSColor *color = ArcRGB(raw);
            if (!color) { [colors removeAllObjects]; break; }
            [colors addObject:color];
        }
    }
    // A hand-edited file can be incomplete. Fall back as one palette.
    if (colors.count && ArcRGB(info[@"title"]) && ArcRGB(info[@"subtitle"]) && ArcRGB(info[@"accent"]) && ArcRGB(info[@"fill"])) {
        theme.custom = YES;
        theme.dark = [info[@"dark"] isKindOfClass:NSNumber.class] && [info[@"dark"] boolValue];
        theme.colors = colors;
        theme.title = ArcRGB(info[@"title"]);
        theme.subtitle = ArcRGB(info[@"subtitle"]);
        theme.accent = ArcRGB(info[@"accent"]);
        theme.fill = ArcRGB(info[@"fill"]);
        theme.selection = ArcRGB(info[@"selection"]) ?: theme.accent;
    } else if (systemDark) {
        theme.dark = YES;
        theme.colors = @[ ArcBytes(35, 33, 60), ArcBytes(41, 34, 56), ArcBytes(52, 36, 50) ];
        theme.title = ArcBytes(232, 231, 250);
        theme.subtitle = ArcBytes(150, 147, 172);
        theme.accent = ArcBytes(150, 155, 255);
        theme.fill = ArcBytes(48, 46, 84);
        theme.selection = ArcBytes(113, 116, 226);
    } else {
        // Arc's default theme, measured from the app.
        theme.colors = @[ ArcBytes(230, 230, 254), ArcBytes(241, 236, 250), ArcBytes(253, 241, 241) ];
        theme.title = ArcBytes(6, 7, 70);
        theme.subtitle = ArcBytes(119, 118, 134);
        theme.accent = ArcBytes(39, 45, 235);
        theme.fill = ArcBytes(236, 237, 255);
        theme.selection = ArcBytes(132, 138, 251);
    }
    theme.wash = theme.dark ? [NSColor colorWithDisplayP3Red:0.98 green:0.984 blue:1 alpha:0.1] : [NSColor colorWithDisplayP3Red:0.055 green:0.059 blue:0.063 alpha:0.05];
    made[key] = theme;
    return theme;
}
- (NSColor *)ink:(CGFloat)light dark:(CGFloat)dark {
    return self.dark ? [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:dark] : [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:light];
}
@end

static NSMapTable<NSWindow *, NSView *> *ArcSwitchers;

// Dia normally omits the space switcher in Incognito. An empty switcher
// or a browser reporting a private context must never opt the window in.
extern id DPBrowserOfWindow(NSWindow *) __attribute__((weak_import));
static BOOL ArcPrivateContext(NSWindow *window) {
    id browser = window && DPBrowserOfWindow ? DPBrowserOfWindow(window) : nil;
    id context = [browser respondsToSelector:@selector(context)] ? DPValueForKey(browser, @"context") : nil;
    id identity = [context respondsToSelector:@selector(id)] ? DPValueForKey(context, @"id") : nil;
    return [identity respondsToSelector:@selector(isIncognito)] && [DPValueForKey(identity, @"isIncognito") boolValue];
}

NSView *ArcSwitcher(NSWindow *window) {
    if (!window) return nil;
    NSView *known = [ArcSwitchers objectForKey:window];
    if (known.window == window) return known;
    return nil;
}

NSString *ArcSpaceName(NSWindow *window) {
    for (NSView *item in ArcSwitcher(window).subviews)
        if (DPIsKind(item, DPDiaSpaceSwitcherItem) && [DPSwiftValue(item, @"isSelected") boolValue]) return item.accessibilityLabel;
    return nil;
}

ArcTheme *ArcThemeFor(NSWindow *window) {
    BOOL dark = [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqual:NSAppearanceNameDarkAqua];
    return [ArcTheme named:ArcSpaceName(window) dark:dark];
}

static NSMenuItem *ArcFindItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
        NSMenuItem *found = item.hasSubmenu ? ArcFindItem(item.submenu, title) : nil;
        if (found) return found;
    }
    return nil;
}

BOOL ArcPerformMenuItem(NSString *title) {
    NSMenuItem *item = ArcFindItem(NSApp.mainMenu, title);
    if (!item) return NO;
    // Revalidating the entire History menu rebuilds the other recent
    // entries too. Ask the recipient about this one command instead.
    if ([title isEqualToString:@"Reopen Closed Tab"] && item.action) {
        id target = [NSApp targetForAction:item.action to:item.target from:item];
        if ([target respondsToSelector:@selector(validateMenuItem:)]) {
            if (![target validateMenuItem:item]) return NO;
            return [NSApp sendAction:item.action to:target from:item];
        }
    }
    [item.menu update];
    if (!item.enabled) return NO;
    [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
    return YES;
}

// Sends a menu item's own shortcut to the window. DiaTweaks' command bar listens for the keys, not the menu item.
BOOL ArcPressShortcut(NSWindow *window, NSString *title) {
    if (ArcShowBar(window, [title isEqualToString:@"New Tab"])) return YES;
    NSMenuItem *item = ArcFindItem(NSApp.mainMenu, title);
    NSString *key = item.keyEquivalent;
    if (!window || !key.length || !(item.keyEquivalentModifierMask & NSEventModifierFlagCommand)) return ArcPerformMenuItem(title);
    [window makeKeyWindow];
    unsigned short code = [key isEqualToString:@"t"] ? kVK_ANSI_T : [key isEqualToString:@"l"] ? kVK_ANSI_L : 0;
    for (NSNumber *type in @[ @(NSEventTypeKeyDown), @(NSEventTypeKeyUp) ])
        [NSApp postEvent:[NSEvent keyEventWithType:type.unsignedIntegerValue location:NSZeroPoint modifierFlags:item.keyEquivalentModifierMask
                                         timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil
                                        characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:code] atStart:NO];
    return YES;
}

// Moves a view from where Dia laid it out, remembering Dia's frame so turning the tweak off puts it back.
void ArcShift(NSView *view, const void *key, BOOL on, NSRect (^ours)(NSRect dia)) {
    if (!view || (!on && !DPGet(view, key))) return;
    NSRect dia = [DPDiaValue(view, key, [NSValue valueWithRect:view.frame]) rectValue];
    NSRect target = on ? ours(dia) : dia;
    if (on) DPOverride(view, key, [NSValue valueWithRect:dia], [NSValue valueWithRect:target]);
    else DPSet(view, key, nil);
    if (!NSEqualRects(view.frame, target) && DPMayAdjust(view)) view.frame = target;
}

static char ArcHideKey;
void ArcHide(NSView *view, BOOL hide) {
    if (!view) return;
    CALayer *mask = DPGet(view, &ArcHideKey);
    if (!hide) {
        if (mask && view.layer.mask == mask) view.layer.mask = nil;
        if (mask) DPSet(view, &ArcHideKey, nil);
        return;
    }
    view.wantsLayer = YES;
    if (!mask) DPSet(view, &ArcHideKey, mask = [CALayer layer]);
    if (view.layer.mask != mask) DPWithoutAnimation(^{ view.layer.mask = mask; });
}
BOOL ArcIsHidden(NSView *view) {
    for (; view; view = view.superview) if (DPGet(view, &ArcHideKey)) return YES;
    return NO;
}

static void ArcRegisterSwitcher(NSView *view) {
    NSWindow *window = view.window;
    if (!window) return;
    NSView *previous = [ArcSwitchers objectForKey:window];
    BOOL regular = DPSubview(view, DPDiaSpaceSwitcherItem) && !ArcPrivateContext(window);
    if (regular && previous != view) [ArcSwitchers setObject:view forKey:window];
    else if (!regular && previous == view) [ArcSwitchers removeObjectForKey:window];
    else return;
    // The sidebar, page toolbar and list can all lay out before the switcher.
    // Revisit them once, after the current layout pass has finished.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!window.contentView) return;
        ArcTabsChanged();
        ArcRestyleWindow(window);
        DPFindView(window.contentView, ^BOOL(NSView *v) {
            if (DPIsKind(v, DPDiaSidebarContainerRoot) || DPIsKind(v, DPDiaContentPane) ||
                DPIsKind(v, DPDiaNewTabPage) || DPIsKind(v, DPDiaTabList)) v.needsLayout = YES;
            if (DPIsKind(v, DPDiaTabListCollection) && [v isKindOfClass:NSCollectionView.class])
                [((NSCollectionView *)v).collectionViewLayout invalidateLayout];
            return NO;
        });
    });
}

static void ArcSwitcher_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcSwitcher_layout, self);
    ArcRegisterSwitcher(self);
}

BOOL ArcDim(NSWindow *window) { return !NSApp.active || (!window.mainWindow && !window.keyWindow); }

void ArcRestyleAll(void) {
    for (NSWindow *window in NSApp.windows)
        if (ArcSwitcher(window)) ArcRestyleWindow(window);
}

void ArcInstallShared(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ArcSwitchers = [NSMapTable weakToWeakObjectsMapTable];
        ArcInstallTabTracking();
        DPHook(DPDiaSpaceSwitcher, @selector(layout), (IMP)ArcSwitcher_layout);
        DPOnLaunch(^{
            [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"AppleInterfaceThemeChangedNotification" object:nil queue:NSOperationQueue.mainQueue
                                                                   usingBlock:^(NSNotification *note) { ArcRestyleAll(); }];
            for (NSNotificationName name in @[ NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification ])
                [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                    dispatch_async(dispatch_get_main_queue(), ^{ ArcRestyleActive(); });
                }];
            for (NSNotificationName name in @[ NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification ])
                [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                    if (ArcSwitcher(note.object)) dispatch_async(dispatch_get_main_queue(), ^{ ArcRestyleActive(); });
                }];
        });
    });
}
