#import "StdPatch/StdPatch.h"

extern DPPatch ArcMenuName;
static BOOL updating, pending;
static __weak NSMenuItem *forceQuit;

static void RenameForceQuit(BOOL on) {
    if ([forceQuit.title isEqualToString:on ? @"Force Quit Dia" : @"Force Quit Arc"])
        forceQuit.title = on ? @"Force Quit Arc" : @"Force Quit Dia";
}

// Limit renames to built-in commands. A page, bookmark, or profile can be named Dia.
static void ApplyArcMenuName(DPPatch *patch) {
    if (updating || !NSApp.mainMenu) return;
    updating = YES;
    NSMenu *bar = NSApp.mainMenu;
    NSMenuItem *appItem = bar.itemArray.firstObject;
    NSMenu *menu = appItem.submenu;
    NSString *from = patch->on ? @"Dia" : @"Arc";
    NSString *to = patch->on ? @"Arc" : @"Dia";
    if ([NSProcessInfo.processInfo.processName isEqualToString:from]) NSProcessInfo.processInfo.processName = to;
    if (appItem && ![appItem.title isEqualToString:to]) appItem.title = to;
    if (menu && ![menu.title isEqualToString:to]) menu.title = to;
    if (appItem && ![appItem.attributedTitle.string isEqualToString:to])
        appItem.attributedTitle = [[NSAttributedString alloc] initWithString:to attributes:@{NSFontAttributeName:[NSFont boldSystemFontOfSize:0]}];
    for (NSString *format in @[@"About %@", @"Hide %@", @"Quit %@", @"Invite to %@…", @"Personalize %@",
                               @"Launch the Welcome to %@ Video", @"%@ Help"]) {
        NSString *oldTitle = [NSString stringWithFormat:format, from];
        NSMenuItem *item = [menu itemWithTitle:oldTitle] ?: [[bar itemWithTitle:@"Help"].submenu itemWithTitle:oldTitle];
        if (item) item.title = [NSString stringWithFormat:format, to];
    }
    RenameForceQuit(patch->on);
    updating = NO;
}

static void InstallArcMenuName(void) {
    // The Apple menu is separate from the browser's main menu.
    void (^appleMenuChanged)(NSNotification *) = ^(NSNotification *note) {
        if (updating || !NSThread.isMainThread || ![note.object isKindOfClass:NSMenu.class]) return;
        NSMenu *menu = note.object;
        NSNumber *idx = note.userInfo[@"NSMenuItemIndex"];
        if (idx && idx.integerValue >= 0 && idx.integerValue < menu.numberOfItems) {
            if (![[menu itemAtIndex:idx.integerValue].title isEqualToString:@"Force Quit Dia"]) return;
        }
        NSMenuItem *item = [menu itemWithTitle:@"Force Quit Dia"];
        if (!item || (![menu itemWithTitle:@"Force Quit…"] && ![menu.title isEqualToString:@"Apple"])) return;
        forceQuit = item;
        if (ArcMenuName.on) RenameForceQuit(YES);
    };
    for (NSNotificationName name in @[NSMenuDidAddItemNotification, NSMenuDidChangeItemNotification,
                                      NSMenuDidBeginTrackingNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:appleMenuChanged];
    DPOnLaunch(^{
        void (^refresh)(NSNotification *) = ^(NSNotification *note) {
            if (!ArcMenuName.on || pending || updating || !NSThread.isMainThread) return;
            NSMenu *bar = NSApp.mainMenu;
            if ([note.object isKindOfClass:NSMenu.class] && note.object != bar &&
                note.object != bar.itemArray.firstObject.submenu && note.object != [bar itemWithTitle:@"Help"].submenu) return;
            pending = YES;
            dispatch_async(dispatch_get_main_queue(), ^{
                pending = NO;
                if (ArcMenuName.on) ApplyArcMenuName(&ArcMenuName);
            });
        };
        for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSMenuDidAddItemNotification,
                                          NSMenuDidChangeItemNotification, NSMenuDidBeginTrackingNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:refresh];
        refresh(nil);
    });
}

DP_PATCH(ArcMenuName) {
    .key = @"arcMenuName",
    .defaultOn = NO,
    .title = @"Arc Menu Name",
    .detail = @"Show Arc in the macOS menu bar and browser commands.",
    .symbol = @"menubar.rectangle",
    .tint = @"systemBlueColor",
    .section = @"Arc Look",
    .install = InstallArcMenuName,
    .apply = ApplyArcMenuName,
};
