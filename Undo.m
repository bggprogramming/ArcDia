// ⌘Z and ⌘⇧Z for tabs, like Arc: undo brings back what was closed last, all of it when several tabs closed together.
// Pages and text fields get the shortcut first. Tab addresses are kept in memory only.
#import "ArcLook.h"
#import "Sources.h"

@interface ArcTabNote : NSObject
@property (copy) NSString *tab, *window, *space, *url;
@end
@implementation ArcTabNote
@end

@interface ArcClosed : NSObject
@property (strong) NSMutableArray<ArcTabNote *> *tabs;
@property (copy) NSString *window, *space, *returnTab;
@property (strong) NSSet<NSString *> *openThen;  // tabs that were open right after
@property (strong) NSDate *date;
@property NSUInteger burst;
@end
@implementation ArcClosed
@end

static NSDictionary<NSString *, ArcTabNote *> *ArcOpen;     // every tab, by ID
static NSDictionary<NSString *, NSString *> *ArcInFront;    // each window's space
static NSMutableArray<ArcClosed *> *ArcUndos, *ArcRedos;
static NSDate *ArcWindowClosed;
static NSUInteger ArcBurst;
static BOOL ArcBurstOpen, ArcRedoing, ArcRestoring, ArcTouched, ArcClosePending;

static NSString *ArcText(id object, NSString *key) {
    id value = DPValueForKey(object, key);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL ArcIsSpaceWindow(NSString *identifier) {
    for (NSWindow *window in NSApp.windows) if ([window.identifier isEqual:identifier] && ArcSwitcher(window)) return YES;
    return NO;
}

static NSDictionary<NSString *, ArcTabNote *> *ArcReadTabs(NSArray *windows, NSDictionary<NSString *, NSString *> **front) {
    if (!windows) return nil;
    NSMutableDictionary *tabs = [NSMutableDictionary new], *spaces = [NSMutableDictionary new];
    @try {
        for (id w in windows) {
            NSString *window = ArcText(w, @"windowId");
            if (!window || !ArcIsSpaceWindow(window)) continue;  // Private windows have no spaces, and their tabs can't come back.
            id current = DPValueForKey(w, @"activeProfile");
            NSString *active = ArcText(current, @"name") ?: @"";
            spaces[window] = active;
            void (^add)(id, NSString *) = ^(id tab, NSString *space) {
                NSString *identifier = ArcText(tab, @"tabId");
                if (!identifier || tabs[identifier]) return;
                ArcTabNote *note = [ArcTabNote new];
                note.tab = identifier;
                note.window = window;
                note.space = space;
                note.url = ArcText(tab, @"URL");
                tabs[identifier] = note;
            };
            NSArray *visible = DPValueForKey(w, @"appleScriptTabs");
            for (id tab in visible) add(tab, active);
            NSNumber *index = DPValueForKey(current, @"orderedIndex");
            for (id profile in (NSArray *)DPValueForKey(w, @"appleScriptProfiles")) {
                if (visible.count && [index isEqual:DPValueForKey(profile, @"orderedIndex")]) continue;
                NSString *name = ArcText(profile, @"name") ?: @"";
                for (id tab in (NSArray *)DPValueForKey(profile, @"appleScriptTabs")) add(tab, name);
            }
        }
    } @catch (__unused NSException *e) { return nil; }
    if (front) *front = spaces;
    return tabs;
}

// The same URL in a different space or window is a different navigation.
static NSArray *ArcLocation(ArcTabNote *note) {
    return @[note.window ?: @"", note.space ?: @"", note.url ?: @""];
}

static NSCountedSet *ArcNewLocations(NSDictionary<NSString *, ArcTabNote *> *tabs, NSSet *previous) {
    NSCountedSet *locations = [NSCountedSet new];
    for (NSString *key in tabs)
        if (![previous containsObject:key] && tabs[key].url) [locations addObject:ArcLocation(tabs[key])];
    return locations;
}

// Compares the open tabs with the last look, and remembers the ones that are gone.
static void ArcRecordTabs(NSArray *windows) {
    NSDictionary<NSString *, NSString *> *front = nil;
    NSDictionary<NSString *, ArcTabNote *> *now = ArcReadTabs(windows, &front), *before = ArcOpen;
    if (!now) return;
    NSDictionary<NSString *, NSString *> *frontBefore = ArcInFront;
    ArcClosePending = NO;
    ArcOpen = now;
    ArcInFront = front;
    if (!before) return;
    for (NSString *window in frontBefore) if (!front[window]) ArcWindowClosed = [NSDate date];

    NSCountedSet *arrived = ArcNewLocations(now, [NSSet setWithArray:before.allKeys]);
    NSMutableDictionary<NSArray *, NSMutableArray<ArcTabNote *> *> *gone = [NSMutableDictionary new];
    for (NSString *tab in before) {
        ArcTabNote *note = before[tab];
        if (now[tab] || !front[note.window] || ArcIsBlankURL(note.url)) continue;
        if (![front[note.window] isEqual:frontBefore[note.window]]) continue;  // The space changed, so the list did too.
        NSArray *location = ArcLocation(note);
        if ([arrived countForObject:location]) { [arrived removeObject:location]; continue; }  // The same tab under a new ID.
        NSArray *key = @[note.window, note.space];
        if (!gone[key]) gone[key] = [NSMutableArray new];
        [gone[key] addObject:note];
    }
    for (NSArray *key in gone) {
        ArcTabNote *first = gone[key].firstObject;
        ArcClosed *last = ArcUndos.lastObject;
        // Clearing several tabs can take Dia more than one step.
        if (last && last.burst == ArcBurst && [last.window isEqual:first.window] && [last.space isEqual:first.space] && -last.date.timeIntervalSinceNow < 1) {
            [last.tabs addObjectsFromArray:gone[key]];
            last.openThen = [NSSet setWithArray:now.allKeys];
            continue;
        }
        ArcClosed *closed = [ArcClosed new];
        closed.tabs = gone[key];
        closed.window = first.window;
        closed.space = first.space;
        closed.openThen = [NSSet setWithArray:now.allKeys];
        closed.date = [NSDate date];
        closed.burst = ArcBurst;
        [ArcUndos addObject:closed];
        if (ArcUndos.count > 50) [ArcUndos removeObjectAtIndex:0];
        if (!ArcRedoing)
            for (ArcClosed *redo in ArcRedos.copy) if ([redo.window isEqual:closed.window] && [redo.space isEqual:closed.space]) [ArcRedos removeObject:redo];
        ArcTouched = NO;
    }
}

static void ArcLookAtTabs(void) { ArcRecordTabs(ArcCurrentWindows()); }

static void ArcPage_close(id self, SEL _cmd, NSInteger timing) {
    if (!ArcUndo.on || !NSThread.isMainThread) return DPCallOriginal(ArcPage_close, self, timing);
    NSWindow *window = [DPValueForKey(self, @"nativeView") window];
    if (window && !ArcSwitcher(window)) return DPCallOriginal(ArcPage_close, self, timing);
    if (!ArcBurstOpen) {
        // A just-created tab may close before the first snapshot. Capture it
        // only if its URL hasn't reached the undo history yet.
        // A detached background tab has no reliable window. Only consult
        // the filtered snapshot in that case, never the page itself.
        NSString *url = window ? [DPValueForKey(self, @"url") description] : nil;
        BOOL known = NO;
        for (ArcTabNote *note in ArcOpen.objectEnumerator)
            if ([note.url isEqual:url]) { known = YES; break; }
        if (!window || !ArcOpen || (!known && !ArcIsBlankURL(url))) ArcRecordTabs(ArcRefreshWindows());
        ArcBurst++;
        ArcBurstOpen = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            ArcBurstOpen = NO;
        });
    }
    DPCallOriginal(ArcPage_close, self, timing);
    if (ArcUndo.on && NSThread.isMainThread) {
        ArcClosePending = YES;
        ArcTabsChanged();
    }
}

// The window's newest closed tabs in the space it shows. Leaves out any that were already reopened another way.
static ArcClosed *ArcNextUndo(NSWindow *window) {
    NSString *space = window.identifier ? ArcInFront[window.identifier] : nil;
    if (!space) return nil;
    for (ArcClosed *closed in ArcUndos.reverseObjectEnumerator.allObjects) {
        if (![closed.window isEqual:window.identifier] || ![closed.space isEqual:space]) continue;
        NSCountedSet *back = ArcNewLocations(ArcOpen, closed.openThen);
        for (ArcTabNote *note in closed.tabs.copy) {
            NSArray *location = ArcLocation(note);
            if ([back countForObject:location]) { [back removeObject:location]; [closed.tabs removeObject:note]; }
        }
        if (closed.tabs.count) return closed;
        [ArcUndos removeObject:closed];
    }
    return nil;
}

static ArcClosed *ArcNextRedo(NSWindow *window) {
    for (ArcClosed *redo in ArcRedos.reverseObjectEnumerator)
        if ([redo.window isEqual:window.identifier] && [redo.space isEqual:ArcInFront[window.identifier]]) return redo;
    return nil;
}

static NSArray<ArcTabNote *> *ArcArrivals(NSSet<NSString *> *before, ArcClosed *closed) {
    NSMutableArray *new = [NSMutableArray new];
    NSCountedSet *expected = [NSCountedSet new];
    for (ArcTabNote *note in closed.tabs) if (note.url) [expected addObject:note.url];
    for (NSString *tab in ArcOpen) {
        ArcTabNote *note = ArcOpen[tab];
        if ([before containsObject:tab] || ![note.window isEqual:closed.window] || ![note.space isEqual:closed.space]) continue;
        if (!note.url || ![expected countForObject:note.url]) continue;
        [expected removeObject:note.url];
        [new addObject:note];
    }
    return new;
}

static void ArcFinishUndo(NSSet<NSString *> *before, ArcClosed *closed) {
    ArcRestoring = NO;
    ArcClosed *redo = [ArcClosed new];
    redo.window = closed.window;
    redo.space = closed.space;
    redo.returnTab = closed.returnTab;
    redo.tabs = ArcArrivals(before, closed).mutableCopy;
    if (redo.tabs.count) [ArcRedos addObject:redo];
    if (ArcRedos.count > 50) [ArcRedos removeObjectAtIndex:0];
}

// Dia reopens one tab at a time. Going through its menu item brings back the tab's history and place.
static void ArcReopen(NSWindow *window, ArcClosed *closed, NSSet<NSString *> *before, NSUInteger tries) {
    if (tries != closed.tabs.count) {
        ArcLookAtTabs();
        // Reopen Closed Tab acts on the foreground window. Stop a multi-tab
        // operation when the user switches contexts between menu actions.
        if (NSApp.mainWindow != window || ![ArcInFront[closed.window] isEqual:closed.space])
            return ArcFinishUndo(before, closed);
        if (!tries || ArcArrivals(before, closed).count >= closed.tabs.count) return ArcFinishUndo(before, closed);
    }
    if (!ArcPerformMenuItem(@"Reopen Closed Tab")) {
        if (!ArcArrivals(before, closed).count) for (ArcTabNote *note in closed.tabs) TweakOpenInNewTab(window, note.url);
        tries = 1;
    }
    ArcTabsChanged();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 15 / 100), dispatch_get_main_queue(), ^{ ArcReopen(window, closed, before, tries - 1); });
}

static BOOL ArcRunUndo(NSWindow *window) {
    if (ArcRestoring) return YES;
    ArcLookAtTabs();
    ArcClosed *closed = ArcNextUndo(window);
    if (!closed) return NO;
    // Dia reopens the last tab closed in the space, in any window. When that isn't this one, open its address.
    BOOL newest = !ArcWindowClosed || [ArcWindowClosed compare:closed.date] == NSOrderedAscending;
    for (ArcClosed *other in ArcUndos)
        if (other != closed && [other.space isEqual:closed.space] && [other.date compare:closed.date] == NSOrderedDescending) newest = NO;
    [ArcUndos removeObject:closed];
    ArcRestoring = YES;
    closed.returnTab = ArcText(TweakActiveTabForWindow(window), @"tabId");
    NSSet *before = [NSSet setWithArray:ArcOpen.allKeys];
    if (newest) ArcReopen(window, closed, before, closed.tabs.count);
    else {
        for (ArcTabNote *note in closed.tabs) TweakOpenInNewTab(window, note.url);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 10), dispatch_get_main_queue(), ^{ ArcLookAtTabs(); ArcFinishUndo(before, closed); });
    }
    return YES;
}

static NSArray<NSString *> *ArcRedoTargets(ArcClosed *redo, NSString *active) {
    NSMutableArray *targets = [NSMutableArray new];
    BOOL closeActive = NO;
    for (ArcTabNote *note in redo.tabs) {
        ArcTabNote *current = ArcOpen[note.tab];
        if (![current.window isEqual:redo.window] || ![current.space isEqual:redo.space]) continue;
        // Redo should never discard a page the user navigated to after restoring.
        if (![current.url isEqual:note.url]) continue;
        if ([note.tab isEqual:active]) closeActive = YES;
        else [targets addObject:note.tab];
    }
    if (closeActive) [targets addObject:active];
    return targets;
}

static BOOL ArcRunRedo(NSWindow *window) {
    if (ArcRestoring) return YES;
    ArcLookAtTabs();
    ArcClosed *redo = ArcNextRedo(window);
    if (!redo) return NO;
    [ArcRedos removeObject:redo];
    ArcRedoing = YES;
    // Close the foreground tab last. Otherwise Dia tries to bring another
    // tab forward while the same operation is removing it.
    NSString *active = ArcText(TweakActiveTabForWindow(window), @"tabId");
    NSArray *targets = ArcRedoTargets(redo, active);
    ArcTabNote *returnTo = redo.returnTab ? ArcOpen[redo.returnTab] : nil;
    if (targets.count > 1 && [targets.lastObject isEqual:active] &&
        [returnTo.window isEqual:redo.window] && [returnTo.space isEqual:redo.space] &&
        ![targets containsObject:redo.returnTab]) {
        // After several scripted closes, Dia otherwise selects an empty
        // page. Only return to a surviving tab from this window and space.
        id previous = ArcScriptTab(window.identifier, redo.returnTab);
        if ([previous respondsToSelector:@selector(focus:)]) [previous performSelector:@selector(focus:) withObject:nil];
    }
    for (NSString *tab in targets) ArcCloseTab(window, tab);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ ArcLookAtTabs(); ArcRedoing = NO; });
    return YES;
}

// A page with a text field in use keeps the shortcut, unless nothing was typed or clicked since the tab closed.
static BOOL ArcPageYields(NSView *page) { return page.inputContext == nil || !ArcTouched; }

static BOOL ArcWindowYields(NSWindow *window) {
    NSResponder *first = window.firstResponder;
    return ArcSwitcher(window) && !([first isKindOfClass:NSText.class] && ((NSText *)first).editable);
}

static void ArcPage_undo(NSView *self, SEL _cmd, id sender) {
    if (ArcUndo.on && ArcWindowYields(self.window) && ArcPageYields(self) && ArcRunUndo(self.window)) return;
    DPCallOriginal(ArcPage_undo, self, sender);
}
static void ArcPage_redo(NSView *self, SEL _cmd, id sender) {
    if (ArcUndo.on && ArcWindowYields(self.window) && ArcPageYields(self) && ArcRunRedo(self.window)) return;
    DPCallOriginal(ArcPage_redo, self, sender);
}
static void ArcWindow_undo(NSWindow *self, SEL _cmd, id sender) {
    if (ArcUndo.on && ArcWindowYields(self) && ArcRunUndo(self)) return;
    DPCallOriginal(ArcWindow_undo, self, sender);
}
static void ArcWindow_redo(NSWindow *self, SEL _cmd, id sender) {
    if (ArcUndo.on && ArcWindowYields(self) && ArcRunRedo(self)) return;
    DPCallOriginal(ArcWindow_redo, self, sender);
}

// Undo and Redo stay enabled while there are tabs to bring back or close again.
static BOOL ArcOffers(NSWindow *window, id item) {
    if (!ArcUndo.on || !ArcWindowYields(window) || ![item respondsToSelector:@selector(action)]) return NO;
    SEL action = [(id<NSValidatedUserInterfaceItem>)item action];
    return sel_isEqual(action, @selector(undo:)) ? (ArcClosePending || ArcNextUndo(window) != nil) : sel_isEqual(action, @selector(redo:)) ? ArcNextRedo(window) != nil : NO;
}
static BOOL ArcPage_validate(NSView *self, SEL _cmd, id item) {
    BOOL dia = DPCallOriginal(ArcPage_validate, self, item);
    return dia || (ArcOffers(self.window, item) && ArcPageYields(self));
}
static BOOL ArcWindow_validate(NSWindow *self, SEL _cmd, id item) {
    BOOL dia = DPCallOriginal(ArcWindow_validate, self, item);
    return dia || ArcOffers(self, item);
}

static void ArcInstallUndo(void) {
    ArcInstallShared();
    ArcUndos = [NSMutableArray new];
    ArcRedos = [NSMutableArray new];
    DPHook(DPDiaWebContents, @selector(closeWithForegroundCommitTiming:), (IMP)ArcPage_close);
    DPHook(DPDiaRenderWidget, @selector(undo:), (IMP)ArcPage_undo);
    DPHook(DPDiaRenderWidget, @selector(redo:), (IMP)ArcPage_redo);
    DPHook(DPDiaRenderWidget, @selector(validateUserInterfaceItem:), (IMP)ArcPage_validate);
    DPHook(DPDiaWindow, @selector(undo:), (IMP)ArcWindow_undo);
    DPHook(DPDiaWindow, @selector(redo:), (IMP)ArcWindow_redo);
    DPHook(DPDiaWindow, @selector(validateMenuItem:), (IMP)ArcWindow_validate);
    DPOnLaunch(^{
        [NSNotificationCenter.defaultCenter addObserverForName:ArcSnapshotUpdated object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (ArcUndo.on) ArcRecordTabs(note.object);
        }];
        ArcTabsChanged();
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown handler:^NSEvent *(NSEvent *event) {
            if (ArcSwitcher(event.window) && (event.type != NSEventTypeKeyDown || !(event.modifierFlags & NSEventModifierFlagCommand))) ArcTouched = YES;
            return event;
        }];
    });
}

static void ArcApplyUndo(DPPatch *patch) {
    ArcClosePending = NO;
    ArcOpen = nil;
    ArcInFront = nil;
    [ArcUndos removeAllObjects];
    [ArcRedos removeAllObjects];
    ArcTabsChanged();
}

DP_PATCH(ArcUndo) {
    .key = @"arcUndo",
    .defaultOn = NO,
    .order = 6,
    .title = @"Arc Undo",
    .detail = @"⌘Z brings back the tabs you closed last, and ⌘⇧Z closes them again.",
    .symbol = @"arrow.uturn.backward",
    .tint = @"systemGreenColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaWebContents, DPDiaRenderWidget, DPDiaWindow),
    .install = ArcInstallUndo,
    .apply = ArcApplyUndo,
};
