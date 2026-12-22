// From DayPatch (github.com/ejthbit/daypatch, MIT License, see LICENSE-DayPatch.txt), adapted for ArcLook.
#import "Sources.h"
#import "Library.h"
#import <ImageIO/ImageIO.h>
#import <arpa/inet.h>
#include <dlfcn.h>
#include <sqlite3.h>

// Local tweaks can't add linker flags, so look SQLite up at run time.
static void *ArcSQL(const char *name) {
    static void *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ library = dlopen("/usr/lib/libsqlite3.dylib", RTLD_LAZY); });
    return dlsym(library, name);
}
#define sqlite3_bind_int64 ((__typeof__(&sqlite3_bind_int64))ArcSQL("sqlite3_bind_int64"))
#define sqlite3_bind_text ((__typeof__(&sqlite3_bind_text))ArcSQL("sqlite3_bind_text"))
#define sqlite3_close ((__typeof__(&sqlite3_close))ArcSQL("sqlite3_close"))
#define sqlite3_column_blob ((__typeof__(&sqlite3_column_blob))ArcSQL("sqlite3_column_blob"))
#define sqlite3_column_bytes ((__typeof__(&sqlite3_column_bytes))ArcSQL("sqlite3_column_bytes"))
#define sqlite3_column_int ((__typeof__(&sqlite3_column_int))ArcSQL("sqlite3_column_int"))
#define sqlite3_column_int64 ((__typeof__(&sqlite3_column_int64))ArcSQL("sqlite3_column_int64"))
#define sqlite3_column_text ((__typeof__(&sqlite3_column_text))ArcSQL("sqlite3_column_text"))
#define sqlite3_finalize ((__typeof__(&sqlite3_finalize))ArcSQL("sqlite3_finalize"))
#define sqlite3_open_v2 ((__typeof__(&sqlite3_open_v2))ArcSQL("sqlite3_open_v2"))
#define sqlite3_prepare_v2 ((__typeof__(&sqlite3_prepare_v2))ArcSQL("sqlite3_prepare_v2"))
#define sqlite3_step ((__typeof__(&sqlite3_step))ArcSQL("sqlite3_step"))

// Dia builds every scripting window and its tabs on the main thread for
// each appleScriptWindows read. Share a single snapshot across consumers.
// The page itself remains the source of truth for the displayed address.
NSString *const ArcSnapshotUpdated = @"ArcLookSnapshotUpdated";
static NSArray *ArcWindows;
static BOOL ArcSnapshotPending, ArcSnapshotDirty, ArcReadingWindows;
static NSHashTable *ArcVisiblePages;

// The render view is attached to the incoming tab before Dia finishes
// laying out the toolbar. Hand off focus only within the same key window
// and only when the tab being detached actually owned it.
static NSView *ArcPagePane(NSView *view) {
    NSView *pane = nil;
    for (NSView *v = view; v; v = v.superview) {
        if (DPIsKind(v, DPDiaContentPane)) pane = v;
        if (DPIsKind(v, DPPeekHostViewName()) || DPIsKind(v, DPDiaAssistantPanel) ||
            DPIsKind(v, DPDiaPopover) || strstr(object_getClassName(v), "ExtensionSidePanel")) return nil;
    }
    return pane;
}

static char ArcHandoffKey;

static BOOL ArcRender_resign(NSView *self, SEL _cmd) {
    NSWindow *window = self.window;
    BOOL leaving = ArcSidebar.on && window.keyWindow && window.firstResponder == self &&
                   ArcSwitcher(window) && ArcPagePane(self);
    BOOL resigned = DPCallOriginal(ArcRender_resign, self);
    if (leaving && resigned) {
        // Expire at the next turn so an unrelated view can never claim
        // a handoff from an earlier switch, click or command-bar edit.
        DPSet(window, &ArcHandoffKey, self);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (DPGet(window, &ArcHandoffKey) == self) DPSet(window, &ArcHandoffKey, nil);
        });
    }
    return resigned;
}

static BOOL ArcCanReceivePageFocus(NSView *view, NSWindow *window) {
    if (!window || view.window != window || view.hiddenOrHasHiddenAncestor ||
        window.attachedSheet || window.firstResponder != window || !view.acceptsFirstResponder) return NO;
    NSView *pane = ArcPagePane(view);
    if (!pane || NSIsEmptyRect(view.visibleRect)) return NO;
    for (NSView *v = pane; v; v = v.superview) if (DPIsKind(v, DPDiaSplitPane)) return NO;
    return YES;
}

static void ArcRender_didMove(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcRender_didMove, self);
    NSWindow *window = self.window;
    if (!ArcSidebar.on || !window.keyWindow) return;
    NSView *previous = DPGet(window, &ArcHandoffKey);
    if (!previous || previous == self || previous.window == window) return;
    DPSet(window, &ArcHandoffKey, nil);
    if (ArcCanReceivePageFocus(self, window)) [window makeFirstResponder:self];
}

// The scripting window captures activeTab at the last full refresh.
// Bind the live page to its stable tab ID while both agree. URLs alone
// cannot tell two copies of the same page apart.
static char ArcPageIdentity;
static NSMapTable<NSWindow *, id> *ArcSelections;

static id ArcShownPage(NSWindow *window) {
    id found = nil;
    BOOL multiple = NO;
    for (id page in ArcVisiblePages) {
        NSView *view = DPValueForKey(page, @"nativeView");
        if (view.window != window || view.hiddenOrHasHiddenAncestor || !ArcPagePane(view)) continue;
        if ([DPValueForKey(page, @"hasFocus") boolValue]) return page;
        if (found) multiple = YES;
        found = page;
    }
    return multiple ? nil : found;
}

static NSString *ArcURLString(id url) {
    return [url isKindOfClass:NSURL.class] ? [url absoluteString] : [url isKindOfClass:NSString.class] ? url : nil;
}

static void ArcRememberPages(void) {
    [ArcSelections removeAllObjects];
    for (id page in ArcVisiblePages) {
        NSView *view = DPValueForKey(page, @"nativeView");
        NSWindow *window = view.window;
        if (!ArcSwitcher(window) || !window.identifier || ArcShownPage(window) != page) continue;
        id tab = DPValueForKey(ArcScriptWindow(window), @"activeTab");
        NSString *key = DPValueForKey(tab, @"tabId");
        NSString *url = ArcURLString(DPValueForKey(page, @"url"));
        if (key && !ArcIsBlankURL(url) && [url isEqual:ArcURLString(DPValueForKey(tab, @"URL"))])
            DPSet(page, &ArcPageIdentity, @[window.identifier, key]);
    }
}

static BOOL ArcSelectKnownPage(NSWindow *window, id page, NSString *currentSpace) {
    NSArray *identity = DPGet(page, &ArcPageIdentity);
    if (!identity || ![identity.firstObject isEqual:window.identifier]) return NO;
    id tab = ArcScriptTab(window.identifier, identity.lastObject);
    if (!tab || ![ArcURLString(DPValueForKey(page, @"url")) isEqual:ArcURLString(DPValueForKey(tab, @"URL"))]) return NO;
    NSString *space = DPValueForKey(DPValueForKey(ArcScriptWindow(window), @"activeProfile"), @"name");
    if (![space isEqual:currentSpace]) return NO;
    [ArcSelections setObject:tab forKey:window];
    if (window.mainWindow) ArcNoteActiveTab(window);
    ArcRefreshSelection(window);
    return YES;
}

NSArray *ArcRefreshWindows(void) {
    if (ArcReadingWindows) return ArcWindows;
    ArcReadingWindows = YES;
    ArcSnapshotDirty = NO;
    // The app-level scripting property can include private windows. Filter
    // by window identity before retaining a snapshot or touching tab data.
    NSMutableSet *allowed = [NSMutableSet set];
    for (NSWindow *window in NSApp.windows)
        if (ArcSwitcher(window) && window.identifier.length) [allowed addObject:window.identifier];
    id windows = allowed.count ? DPValueForKey(NSApp, @"appleScriptWindows") : @[];
    NSMutableArray *regular = [NSMutableArray new];
    for (id script in [windows isKindOfClass:NSArray.class] ? windows : nil) {
        NSString *identifier = DPValueForKey(script, @"windowId");
        if (identifier && [allowed containsObject:identifier]) [regular addObject:script];
    }
    ArcWindows = [windows isKindOfClass:NSArray.class] ? regular.copy : nil;
    ArcRememberPages();
    ArcReadingWindows = NO;
    return ArcWindows;
}

static NSArray *ArcKnownWindows(void) {
    return ArcWindows ?: ArcRefreshWindows();
}

// Undo may need a just-closed tab before the deferred refresh runs.
NSArray *ArcCurrentWindows(void) {
    return ArcSnapshotDirty ? ArcRefreshWindows() : ArcKnownWindows();
}

void ArcTabsChanged(void) {
    if (!(ArcUndo.on || ArcAddressBar.on || ArcSidebar.on || ArcBar.on)) return;
    ArcSnapshotDirty = YES;
    if (ArcSnapshotPending) return;
    ArcSnapshotPending = YES;
    // Let the newly selected page draw and take focus first. A close,
    // list update and title notification usually describe the same action.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        ArcSnapshotPending = NO;
        NSArray *windows = ArcCurrentWindows();
        if (windows) [NSNotificationCenter.defaultCenter postNotificationName:ArcSnapshotUpdated object:windows];
    });
}

static void ArcObservePage(id self, SEL _cmd, NSInteger visibility) {
    DPCallOriginal(ArcObservePage, self, visibility);
    if (!NSThread.isMainThread) return;
    if (visibility != 2) { [ArcVisiblePages removeObject:self]; return; }
    NSWindow *window = [DPValueForKey(self, @"nativeView") window];
    if (!ArcSwitcher(window)) { [ArcVisiblePages removeObject:self]; return; }
    if ([ArcVisiblePages containsObject:self]) return;
    [ArcVisiblePages addObject:self];
    if (window && ArcShownPage(window) == self && ArcSelectKnownPage(window, self, ArcSpaceName(window))) return;
    if (window) [ArcSelections removeObjectForKey:window];
    ArcTabsChanged();
}

void ArcInstallTabTracking(void) {
    ArcVisiblePages = [NSHashTable weakObjectsHashTable];
    ArcSelections = [NSMapTable weakToStrongObjectsMapTable];
    DPHook(DPDiaRenderWidget, @selector(resignFirstResponder), (IMP)ArcRender_resign);
    DPHook(DPDiaRenderWidget, @selector(viewDidMoveToWindow), (IMP)ArcRender_didMove);
    DPHook(DPDiaWebContents, @selector(setVisibility:), (IMP)ArcObservePage);
    DPOnLaunch(^{
        ArcTabsChanged();
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (!ArcSwitcher(note.object)) return;
            ArcTabsChanged();
        }];
    });
}

static id ArcWindowNamed(NSString *wid) {
    if (!wid.length) return nil;
    for (id sw in ArcKnownWindows()) if ([DPValueForKey(sw, @"windowId") isEqual:wid]) return sw;
    return nil;
}

id ArcScriptWindow(NSWindow *window) {
    return ArcSwitcher(window) ? ArcWindowNamed(window.identifier) : nil;
}

id TweakActiveTabForWindow(NSWindow *window) {
    if (!ArcSwitcher(window)) return nil;
    return [ArcSelections objectForKey:window] ?: DPValueForKey(ArcScriptWindow(window), @"activeTab");
}

NSString *ArcDisplayedURL(NSWindow *window) {
    if (!ArcSwitcher(window)) return nil;
    return ArcURLString(DPValueForKey(ArcShownPage(window), @"url")) ?: ArcURLString(DPValueForKey(TweakActiveTabForWindow(window), @"URL"));
}

void ArcAddressChanged(NSWindow *window, NSString *url) {
    if (!window) return;
    NSString *known = ArcURLString(DPValueForKey(TweakActiveTabForWindow(window), @"URL"));
    if (url != known && ![url isEqual:known]) ArcTabsChanged();
}

// Recheck the target for actions that affect the current page.
NSString *TweakURLForWindow(NSWindow *window) {
    if (!ArcSwitcher(window) || !window.identifier) return nil;
    ArcRefreshWindows();
    return ArcURLString(DPValueForKey(TweakActiveTabForWindow(window), @"URL"));
}

// 10/8, 127/8, 169.254/16, 172.16/12, 192.168/16.
static BOOL isPrivateIPv4(NSString *host) {
    struct in_addr a;
    if (inet_pton(AF_INET, host.UTF8String, &a) != 1) return NO;
    uint32_t ip = ntohl(a.s_addr);
    return ip >> 24 == 10 || ip >> 24 == 127 || ip >> 16 == 0xA9FE || ip >> 20 == 0xAC1 || ip >> 16 == 0xC0A8;
}

NSString *TweakResolveURL(NSString *input) {
    NSString *s = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length) return nil;
    NSRegularExpression *scheme = [NSRegularExpression regularExpressionWithPattern:@"^([a-zA-Z][a-zA-Z0-9+.-]*):(//)?[^\\s]*$" options:0 error:nil];
    BOOL hasSpace = [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location != NSNotFound;
    NSTextCheckingResult *m = hasSpace ? nil : [scheme firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    if (m && ([m rangeAtIndex:2].location != NSNotFound ||
              [@[@"about", @"chrome", @"file", @"mailto", @"javascript", @"data", @"blob", @"view-source", @"tel"]
                  containsObject:[s substringWithRange:[m rangeAtIndex:1]].lowercaseString]))
        return s;
    NSString *host = [s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]].firstObject;
    NSString *name = ([host hasPrefix:@"["] ? host : [host componentsSeparatedByString:@":"].firstObject).lowercaseString;
    BOOL local = [host hasPrefix:@"["] || [name isEqualToString:@"localhost"] || [name hasSuffix:@".localhost"] ||
                 [name hasSuffix:@".test"] || [name hasSuffix:@".local"] || isPrivateIPv4(name);
    if (!hasSpace && (local || ([host containsString:@"."] && ![host hasSuffix:@"."])))
        return [(local ? @"http://" : @"https://") stringByAppendingString:s];
    return nil;
}

NSString *TweakResolveInput(NSString *input) {
    NSString *url = TweakResolveURL(input);
    if (url) return url;
    NSString *s = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length) return nil;
    NSMutableCharacterSet *allowed = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
    [allowed removeCharactersInString:@"&=+?#"];
    NSString *q = [s stringByAddingPercentEncodingWithAllowedCharacters:allowed];  // nil for a lone UTF-16 surrogate
    return q ? [@"https://www.google.com/search?q=" stringByAppendingString:q] : nil;
}

void TweakNavigateWindow(NSWindow *window, NSString *url) {
    if (!ArcSwitcher(window)) return;
    ArcRefreshWindows();
    id tab = TweakActiveTabForWindow(window);
    if (!url.length || !tab) return;
    @try { [tab setValue:url forKey:@"URL"]; }
    @catch (NSException *e) { NSLog(@"[daypatch] navigate failed: %@", e); }
}

static void runScript(NSString *src) {
    NSDictionary *err = nil;
    [[[NSAppleScript alloc] initWithSource:src] executeAndReturnError:&err];
    if (err) NSLog(@"[daypatch] script failed: %@", err[NSAppleScriptErrorMessage]);
}

static NSString *scriptString(NSString *s) {
    return [[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}

static NSString *selfApp(void) {
    return [NSString stringWithFormat:@"application \"%@\"", scriptString(NSBundle.mainBundle.bundlePath)];
}

// Dia's scripting interface, called in-process (AppleEvents to self need no permission).
void TweakOpenInNewTab(NSWindow *window, NSString *url) {
    if (!ArcSwitcher(window) || !window.identifier || !url.length) return;
    // Call the same scripting factory as DiaTweaks directly, without
    // compiling and dispatching an AppleScript for each Return.
    id scripted = ArcScriptWindow(window);
    if (!scripted || ![DPValueForKey(DPValueForKey(scripted, @"activeProfile"), @"name") isEqual:ArcSpaceName(window)]) {
        ArcRefreshWindows();
        scripted = ArcScriptWindow(window);
    }
    Class tabClass = NSClassFromString(@"DiaAppleScriptTab");
    if (tabClass && [scripted respondsToSelector:@selector(newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:)]) {
        @try {
            id tab = [scripted newScriptingObjectOfClass:tabClass forValueForKey:@"appleScriptTabs"
                                       withContentsValue:nil properties:@{@"URL": url}];
            if (tab) { ArcTabsChanged(); return; }
        } @catch (__unused NSException *e) {}
    }
    runScript([NSString stringWithFormat:@"tell %@\n"
               "  tell (first window whose id is \"%@\") to make new tab with properties {URL:\"%@\"}\n"
               "end tell", selfApp(), scriptString(window.identifier), scriptString(url)]);
}

void ArcCloseTab(NSWindow *window, NSString *tabID) {
    if (!ArcSwitcher(window) || !window.identifier || !tabID.length) return;
    id tab = ArcScriptTab(window.identifier, tabID);
    if ([tab respondsToSelector:@selector(close:)]) {
        [tab performSelector:@selector(close:) withObject:nil];
        return;
    }
    runScript([NSString stringWithFormat:@"tell %@\n"
               "  close (first tab of (first window whose id is \"%@\") whose id is \"%@\")\n"
               "end tell", selfApp(), scriptString(window.identifier), scriptString(tabID)]);
}

BOOL ArcIsBlankURL(NSString *url) {
    return !url.length || [url hasPrefix:@"about:blank"] || [url hasPrefix:@"chrome://newtab"] || [url hasPrefix:@"chrome://new-tab"] || [url hasPrefix:@"dia://new"];
}

id ArcScriptTab(NSString *windowID, NSString *tabID) {
    @try {
        for (id w in ArcKnownWindows())
            if ([[w valueForKey:@"windowId"] isEqual:windowID])
                for (id tab in [w valueForKey:@"appleScriptTabs"]) if ([[tab valueForKey:@"tabId"] isEqual:tabID]) return tab;
    } @catch (__unused NSException *e) {}
    return nil;
}

// Tabs in the order they were last looked at, newest first, for the list Arc shows before you type.
static NSMutableArray<NSString *> *ArcRecent;
static NSMutableDictionary<NSString *, NSDate *> *ArcSeen;  // when each tab was last in front
void ArcNoteActiveTab(NSWindow *window) {
    NSString *tab = nil;
    @try { tab = [TweakActiveTabForWindow(window) valueForKey:@"tabId"]; } @catch (__unused NSException *e) {}
    if (![tab isKindOfClass:NSString.class]) return;
    if (!ArcRecent) { ArcRecent = [NSMutableArray new]; ArcSeen = [NSMutableDictionary new]; }
    ArcSeen[tab] = NSDate.date;
    if ([ArcRecent.firstObject isEqual:tab]) return;
    [ArcRecent removeObject:tab];
    [ArcRecent insertObject:tab atIndex:0];
    if (ArcRecent.count > 200) { [ArcSeen removeObjectForKey:ArcRecent.lastObject]; [ArcRecent removeLastObject]; }
}


// Only consider pages that survived in this window's current space.
// Called after the blank cover has refreshed the window list.
id ArcRecentSurvivor(NSWindow *window, NSString *closing) {
    NSArray *tabs = DPValueForKey(ArcScriptWindow(window), @"appleScriptTabs");
    NSMutableDictionary *byID = [NSMutableDictionary new];
    for (id tab in tabs) {
        NSString *key = DPValueForKey(tab, @"tabId");
        if (key) byID[key] = tab;
    }
    for (NSString *key in ArcRecent) {
        if ([key isEqual:closing]) continue;
        id tab = byID[key];
        if (tab && !ArcIsBlankURL(ArcURLString(DPValueForKey(tab, @"URL")))) return tab;
    }
    return nil;
}

// The 21 things Arc scores a suggestion by, in its order.
enum { ArcArchetype, ArcURLScore, ArcURLPosition, ArcURLShare, ArcTitleScore, ArcTitlePosition, ArcTitleShare, ArcHotScore, ArcHotPosition, ArcHotShare, ArcFuzzy,
       ArcLastSeen, ArcVisits, ArcTyped, ArcVisitRank, ArcEngagement, ArcSiteRank, ArcTravel, ArcChromiumRank, ArcRelevance, ArcSaved, ArcFeatureCount };

@interface TweakItem () {
@public
    double f[ArcFeatureCount], boostWeight, boostScore, relevance;
}
@end
@implementation TweakItem
- (BOOL)usesSiteIcon {
    return self.kind == TweakItemURL || self.kind == TweakItemTab ||
        self.kind == TweakItemHistory || self.kind == TweakItemBookmark;
}
@end

// The last-used profile's folder (Local State → profile.last_used), else Default.
static NSString *profileDir(void) {
    NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Dia/User Data"];
    NSData *data = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"Local State"]];
    id state = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id profile = [state isKindOfClass:NSDictionary.class] ? state[@"profile"] : nil;
    id last = [profile isKindOfClass:NSDictionary.class] ? profile[@"last_used"] : nil;
    BOOL isDir = NO;
    if ([last isKindOfClass:NSString.class] && [last length] && ![last hasPrefix:@"."] && ![last containsString:@"/"] &&
        [NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingPathComponent:last] isDirectory:&isDir] && isDir)
        return [root stringByAppendingPathComponent:last];
    return [root stringByAppendingPathComponent:@"Default"];
}

// Every profile's folder, the last-used one first. Spaces can have their own profile, each with its own icons.
static NSArray<NSString *> *profileDirs(void) {
    NSString *first = profileDir(), *root = first.stringByDeletingLastPathComponent;
    NSMutableArray *dirs = [NSMutableArray arrayWithObject:first];
    for (NSString *name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *dir = [root stringByAppendingPathComponent:name];
        if (([name isEqualToString:@"Default"] || [name hasPrefix:@"Profile "]) && ![dir isEqualToString:first]) [dirs addObject:dir];
    }
    return dirs;
}

static void ArcReadDatabase(NSString *path, NSString *sql, NSArray *args, BOOL live, void (^row)(sqlite3_stmt *)) {
    NSString *uri = [NSString stringWithFormat:@"file:%@%@", [path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet], live ? @"" : @"?immutable=1"];
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(uri.UTF8String, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, NULL) != SQLITE_OK) { sqlite3_close(db); return; }
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &st, NULL) == SQLITE_OK) {
        for (int i = 0; i < (int)args.count; i++) {
            if ([args[i] isKindOfClass:NSNumber.class]) sqlite3_bind_int64(st, i + 1, [args[i] longLongValue]);
            else sqlite3_bind_text(st, i + 1, [args[i] UTF8String], -1, SQLITE_TRANSIENT);
        }
        while (sqlite3_step(st) == SQLITE_ROW) row(st);
    }
    sqlite3_finalize(st);
    sqlite3_close(db);
}

NSArray<NSString *> *ArcDownloadDatabases(void) {
    NSMutableArray *paths = [NSMutableArray new];
    for (NSString *dir in profileDirs()) [paths addObject:[dir stringByAppendingPathComponent:@"History"]];
    return paths;
}

// Use the saved destination, including files saved outside ~/Downloads.
// Chromium records time in microseconds from 1601. Skip canceled and removed files.
NSArray<ArcLibraryEntry *> *ArcDownloadEntries(NSArray<NSString *> *databases) {
    NSMutableArray *items = [NSMutableArray new];
    NSString *sql = @"SELECT target_path, current_path, state, received_bytes, total_bytes, "
                     "max(start_time, end_time) FROM downloads WHERE state IN (0,1) ORDER BY 6 DESC LIMIT 128";
    for (NSString *path in databases) {
        ArcReadDatabase(path, sql, @[], YES, ^(sqlite3_stmt *s) {
            NSString *target = @((const char *)sqlite3_column_text(s, 0) ?: "");
            BOOL active = sqlite3_column_int(s, 2) == 0;
            NSString *file = active ? @((const char *)sqlite3_column_text(s, 1) ?: "") : target;
            if (!target.isAbsolutePath || !file.isAbsolutePath || ![NSFileManager.defaultManager fileExistsAtPath:file]) return;
            ArcLibraryEntry *item = [ArcLibraryEntry new];
            item.url = [NSURL fileURLWithPath:target isDirectory:NO];
            item.download = YES;
            item.date = [NSDate dateWithTimeIntervalSince1970:sqlite3_column_int64(s, 5) / 1e6 - 11644473600.0];
            if (active) {
                double total = sqlite3_column_int64(s, 4);
                item.progress = @(total > 0 ? MIN(1, sqlite3_column_int64(s, 3) / total) : -1);
            }
            [items addObject:item];
        });
    }
    return items;
}

// Where site icons are saved. Pages that came over from Arc only have theirs in Arc's own folder.
static NSArray<NSString *> *iconFiles(void) {
    NSMutableArray *files = [NSMutableArray array];
    for (NSString *dir in profileDirs()) [files addObject:[dir stringByAppendingPathComponent:@"Favicons"]];
    NSString *arc = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Arc/User Data"];
    for (NSString *name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:arc error:nil] sortedArrayUsingSelector:@selector(compare:)])
        if ([name isEqualToString:@"Default"] || [name hasPrefix:@"Profile "]) [files addObject:[[arc stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"Favicons"]];
    return files;
}

#pragma mark - Matching

static NSString *ArcSite(NSString *url) {
    NSString *host = [NSURL URLWithString:url].host.lowercaseString ?: @"";
    return [host hasPrefix:@"www."] ? [host substringFromIndex:4] : host;
}

// An address without its scheme, "www." and closing slash, which is what Arc compares and de-duplicates by.
static NSString *ArcBareURL(NSString *url) {
    NSString *bare = url.lowercaseString ?: @"";
    for (NSString *prefix in @[ @"https://", @"http://", @"www." ]) if ([bare hasPrefix:prefix]) bare = [bare substringFromIndex:prefix.length];
    return [bare hasSuffix:@"/"] ? [bare substringToIndex:bare.length - 1] : bare;
}

// How well one word matches: 1 at the start, less at the start of a later word, least inside one.
static double ArcWordMatch(NSString *text, NSString *word, NSUInteger *position) {
    NSRange first = [text rangeOfString:word];
    if (first.location == NSNotFound) return 0;
    *position = first.location;
    if (!first.location) return 1;
    for (NSRange at = first; at.location != NSNotFound; at = [text rangeOfString:word options:0 range:NSMakeRange(NSMaxRange(at), text.length - NSMaxRange(at))])
        if (![NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:at.location - 1]]) { *position = at.location; return 0.8; }
    return 0.4;
}

// Fills Arc's title and address match features. NO when some word is in neither.
static BOOL ArcMatch(TweakItem *item, NSArray<NSString *> *words, NSString *query, NSString *title, NSString *url) {
    title = title.lowercaseString ?: @"";
    url = url ? ArcBareURL(url) : @"";
    double *f = item->f, titleSum = 0, urlSum = 0;
    NSUInteger titleAt = 30, urlAt = 30, titleHits = 0, urlHits = 0, titleLength = 0, urlLength = 0;
    for (NSString *word in words) {
        NSUInteger position = 0;
        double inTitle = ArcWordMatch(title, word, &position);
        if (inTitle > 0) { titleAt = MIN(titleAt, position); titleSum += inTitle; titleHits++; titleLength += word.length; }
        double inURL = ArcWordMatch(url, word, &position);
        if (inURL > 0) { urlAt = MIN(urlAt, position); urlSum += inURL; urlHits++; urlLength += word.length; }
        if (inTitle <= 0 && inURL <= 0) return NO;
    }
    if (titleHits) { f[ArcTitleScore] = titleSum / words.count; f[ArcTitlePosition] = titleAt; f[ArcTitleShare] = MIN(1, (double)titleLength / title.length); }
    if (urlHits) { f[ArcURLScore] = urlSum / words.count; f[ArcURLPosition] = urlAt; f[ArcURLShare] = MIN(1, (double)urlLength / url.length); }
    return YES;
}

static void ArcReset(TweakItem *item, double archetype) {
    double *f = item->f;
    for (int i = 0; i < ArcFeatureCount; i++) f[i] = 0;
    f[ArcArchetype] = archetype;
    f[ArcURLPosition] = f[ArcTitlePosition] = f[ArcHotPosition] = 30;
    f[ArcLastSeen] = 5184000;
    f[ArcVisitRank] = 20;
    f[ArcSiteRank] = 505;
    f[ArcChromiumRank] = 11;
    f[ArcSaved] = 8;
    item->boostWeight = item->boostScore = item->relevance = 0;
}

static void ArcBoost(TweakItem *item, double weight, double score) { item->boostWeight += weight; item->boostScore += weight * score; }

// Arc's ranking: every feature is measured against the other candidates for this query, then averaged by weight.
static void ArcRank(NSMutableArray<TweakItem *> *items) {
    static const struct { double weight; int count; struct { int feature; double weight; } parts[10]; } groups[] = {
        {2, 10, {{ArcURLScore, 1}, {ArcURLPosition, 1}, {ArcURLShare, 1}, {ArcTitleScore, 0.5}, {ArcTitlePosition, 0.5}, {ArcTitleShare, 0.5}, {ArcHotScore, 1.5}, {ArcHotPosition, 1.5}, {ArcHotShare, 1.5}, {ArcFuzzy, 20}}},
        {10, 6, {{ArcVisits, 3}, {ArcTyped, 4}, {ArcVisitRank, 2}, {ArcEngagement, 2}, {ArcSiteRank, 1}, {ArcTravel, 1}}},
        {15, 1, {{ArcLastSeen, 3}}},
        {25, 2, {{ArcChromiumRank, 5}, {ArcRelevance, 3}}},
        {15, 1, {{ArcSaved, 3}}},
    };
    double mean[ArcFeatureCount] = {0}, spread[ArcFeatureCount] = {0}, count = MAX((NSUInteger)1, items.count);
    for (TweakItem *item in items) for (int i = 0; i < ArcFeatureCount; i++) mean[i] += item->f[i] / count;
    for (TweakItem *item in items) for (int i = 0; i < ArcFeatureCount; i++) spread[i] += pow(item->f[i] - mean[i], 2) / count;
    for (TweakItem *item in items) {
        double z[ArcFeatureCount];
        for (int i = 0; i < ArcFeatureCount; i++) {
            z[i] = spread[i] > 1e-12 ? (item->f[i] - mean[i]) / sqrt(spread[i]) : 0;
            if (i == ArcURLPosition || i == ArcTitlePosition || i == ArcHotPosition || i == ArcLastSeen || i == ArcVisitRank || i == ArcSiteRank || i == ArcChromiumRank || i == ArcSaved) z[i] = -z[i];
        }
        double total = 35 * z[ArcArchetype] + item->boostScore, weight = 35 + item->boostWeight;
        for (int g = 0; g < 5; g++) {
            double sum = 0, parts = 0;
            for (int p = 0; p < groups[g].count; p++) { sum += groups[g].parts[p].weight * z[groups[g].parts[p].feature]; parts += groups[g].parts[p].weight; }
            total += groups[g].weight * sum / parts;
            weight += groups[g].weight;
        }
        item.score = total / weight;
    }
    [items sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(TweakItem *a, TweakItem *b) { return a.score > b.score ? NSOrderedAscending : a.score < b.score ? NSOrderedDescending : NSOrderedSame; }];
}

static BOOL looksLikeURL(NSString *s) {
    if ([s rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location != NSNotFound) return NO;
    if ([s containsString:@"://"] || [s hasPrefix:@"about:"] || [s hasPrefix:@"localhost"]) return YES;
    NSString *host = [s componentsSeparatedByString:@"/"].firstObject;
    NSRange dot = [host rangeOfString:@"." options:NSBackwardsSearch];
    return dot.location != NSNotFound && dot.location > 0 && host.length - dot.location - 1 >= 2;
}

NSString *TweakShortcutString(NSMenuItem *item) {
    if (!item.keyEquivalent.length) return @"";
    NSMutableString *s = [NSMutableString string];
    NSEventModifierFlags m = item.keyEquivalentModifierMask;
    if (m & NSEventModifierFlagControl) [s appendString:@"⌃"];
    if (m & NSEventModifierFlagOption) [s appendString:@"⌥"];
    if (m & NSEventModifierFlagShift) [s appendString:@"⇧"];
    if (m & NSEventModifierFlagCommand) [s appendString:@"⌘"];
    NSString *k = item.keyEquivalent;
    NSDictionary *names = @{@"\r": @"↩", @"\t": @"⇥", @" ": @"Space", @"\x1b": @"⎋", @"\x7f": @"⌫",
                            [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey]: @"←",
                            [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey]: @"→",
                            [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey]: @"↑",
                            [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey]: @"↓"};
    [s appendString:names[k] ?: k.uppercaseString];
    return s;
}

#pragma mark - Sources

// Pages a person would go back to: not searches, and not one-off addresses with parameters.
static NSString *const ArcPlainPages = @"hidden = 0 AND url LIKE 'http%' AND url NOT LIKE '%?%' AND title <> ''";

static NSString *ArcIconOrigin(NSString *url);

@interface ArcSiteIcons : NSObject
+ (instancetype)shared;
- (instancetype)initWithLookup:(NSImage *(^)(NSString *origin))lookup;
- (NSImage *)imageForOrigin:(NSString *)origin;
- (void)loadOrigin:(NSString *)origin forOwner:(id)owner ready:(dispatch_block_t)ready;
@end

@implementation TweakCommandSources {
    NSArray<TweakItem *> *_commands;
    NSArray<TweakItem *> *_pages;
    NSArray<TweakItem *> *_tabs;
    NSArray<TweakItem *> *_bookmarks;
    NSString *_searchTemplate;
    NSString *_activeURL, *_hostWindowID;
    dispatch_queue_t _queue;
    _Atomic NSUInteger _generation;  // read on the history queue to skip superseded queries
    ArcSiteIcons *_siteIcons;
    NSArray<TweakItem *> *_topSites;
    NSDictionary<NSString *, NSNumber *> *_engagement;  // Chromium's site engagement, by host
    NSArray<TweakItem *> *_frequent;
    NSArray<NSString *> *_mostVisited;                  // used on _queue only
    NSString *_preferencesPath;
    NSDictionary *_preferencesStamp;

}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("arclook.history", DISPATCH_QUEUE_SERIAL);
        _siteIcons = ArcSiteIcons.shared;
        NSData *data = [NSData dataWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches/arc-top-domains.json"]];
        NSMutableArray *sites = [NSMutableArray array];
        id domains = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        for (NSDictionary *site in [domains isKindOfClass:NSArray.class] ? domains : nil) {
            if (![site isKindOfClass:NSDictionary.class] || ![site[@"siteName"] isKindOfClass:NSString.class]
                || ![site[@"domain"] isKindOfClass:NSString.class]) continue;
            TweakItem *it = [TweakItem new];
            it.kind = TweakItemHistory;
            it.title = site[@"siteName"];
            it.url = [@"https://" stringByAppendingString:site[@"domain"]];
            it.detail = it.url;
            it.symbol = @"link";
            it.frecency = sites.count;  // its place in Arc's list
            [sites addObject:it];
        }
        _topSites = sites;
    }
    return self;
}

- (void)prepareForWindow:(NSWindow *)window {
    // Only open tabs and frequent sites appear before typing. Menu validation
    // has to run on the main thread, so skip it for an empty bar.
    [self cancelQuery];
    self.activeTabID = nil;
    _commands = nil;
    _hostWindowID = [window.identifier copy];
    _tabs = [self loadTabs];
    [self loadPreferences];
    dispatch_async(_queue, ^{
        self->_frequent = [self historyWhere:ArcPlainPages args:@[]];
        self->_mostVisited = [self->_frequent valueForKey:@"url"];
        self->_bookmarks = [self loadBookmarks];
    });
    _activeURL = ArcDisplayedURL(window);
    ArcNoteActiveTab(window);
    @try { self.activeTabID = [TweakActiveTabForWindow(window) valueForKey:@"tabId"]; } @catch (__unused NSException *e) {}
}

// Every enabled, visible command in Dia's menus, including submenus.
- (NSArray<TweakItem *> *)loadCommands {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSSet *skipMenus = [NSSet setWithArray:@[@"Services", @"Open Recent", @"Help"]];
    __block void (^walk)(NSMenu *, NSString *) = nil;
    void (^__block __weak weakWalk)(NSMenu *, NSString *);
    NSSet *topTitles = [NSSet setWithArray:[NSApp.mainMenu.itemArray valueForKey:@"title"]];
    weakWalk = walk = ^(NSMenu *menu, NSString *path) {
        // Validate the selected command at execution, never the entire menu tree while typing.
        for (NSMenuItem *i in menu.itemArray) {
            if (i.isSeparatorItem || i.isHidden || !i.title.length) continue;
            if (i.submenu) {
                if (![skipMenus containsObject:i.title]) weakWalk(i.submenu, i.title);
                continue;
            }
            if (!i.action || !i.isEnabled) continue;
            if (i.action == @selector(makeKeyAndOrderFront:)) continue;  // window list
            NSString *title = [i.title stringByReplacingOccurrencesOfString:@"…" withString:@""];
            if (![topTitles containsObject:path]) title = [NSString stringWithFormat:@"%@ › %@", path, title];
            if ([seen containsObject:title]) continue;
            [seen addObject:title];
            TweakItem *it = [TweakItem new];
            it.kind = TweakItemCommand;
            it.title = title;
            it.detail = TweakShortcutString(i);
            it.menuItem = i;
            it.symbol = [self symbolForCommand:title];
            [out addObject:it];
        }
    };
    for (NSMenuItem *top in NSApp.mainMenu.itemArray)
        if (top.submenu) walk(top.submenu, top.title);
    walk = nil;
    return out;
}

- (NSString *)symbolForCommand:(NSString *)t {
    NSDictionary *map = @{@"Settings": @"gearshape", @"New Window": @"macwindow.badge.plus", @"New Tab": @"plus.square",
                          @"Close Tab": @"xmark.square", @"Reopen Closed Tab": @"arrow.uturn.backward.square",
                          @"Print": @"printer", @"Copy URL": @"link", @"Find": @"magnifyingglass", @"Reload": @"arrow.clockwise",
                          @"Downloads": @"arrow.down.circle", @"History": @"clock", @"Bookmarks": @"bookmark",
                          @"Extensions": @"puzzlepiece.extension", @"Quit Dia": @"power", @"Zoom In": @"plus.magnifyingglass",
                          @"Zoom Out": @"minus.magnifyingglass", @"Developer Tools": @"hammer", @"Task Manager": @"chart.bar"};
    for (NSString *k in map) if ([t hasPrefix:k]) return map[k];
    return @"command";
}

- (NSArray<TweakItem *> *)loadPages {
    NSArray *pages = @[
        @[@"Chrome Flags", @"chrome://flags", @"flag"],
        @[@"Extensions", @"chrome://extensions", @"puzzlepiece.extension"],
        @[@"Downloads", @"chrome://downloads", @"arrow.down.circle"],
        @[@"History", @"chrome://history", @"clock"],
        @[@"Bookmarks", @"chrome://bookmarks", @"bookmark"],
        @[@"Passwords", @"chrome://password-manager", @"key"],
        @[@"Clear Browsing Data", @"chrome://settings/clearBrowserData", @"trash"],
        @[@"Privacy and Security", @"chrome://settings/privacy", @"hand.raised"],
        @[@"Site Settings", @"chrome://settings/content", @"slider.horizontal.3"],
        @[@"Cookies and Site Data", @"chrome://settings/cookies", @"circle.hexagongrid"],
        @[@"Search Engines", @"chrome://settings/searchEngines", @"magnifyingglass"],
        @[@"Autofill and Addresses", @"chrome://settings/addresses", @"person.text.rectangle"],
        @[@"Payment Methods", @"chrome://settings/payments", @"creditcard"],
        @[@"Version", @"chrome://version", @"info.circle"],
        @[@"GPU", @"chrome://gpu", @"cpu"],
        @[@"Inspect Devices", @"chrome://inspect", @"hammer"],
        @[@"Net Internals", @"chrome://net-internals", @"network"],
    ];
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *p in pages) {
        TweakItem *it = [TweakItem new];
        it.kind = TweakItemPage;
        it.title = p[0];
        it.url = p[1];
        it.detail = p[1];
        it.symbol = p[2];
        [out addObject:it];
    }
    return out;
}

- (NSArray<TweakItem *> *)loadTabs {
    NSMutableArray *out = [NSMutableArray array];
    @try {
        // Like tab undo, never surface a private window in an ordinary space.
        NSMutableDictionary *eligible = [NSMutableDictionary new];
        for (NSWindow *window in NSApp.windows)
            if (window.identifier.length && ArcSwitcher(window)) eligible[window.identifier] = ArcSpaceName(window) ?: @"";
        for (id sw in ArcKnownWindows()) {
            NSString *wid = [sw valueForKey:@"windowId"];
            if (!wid || !eligible[wid]) continue;
            for (id tab in [sw valueForKey:@"appleScriptTabs"]) {
                NSString *url = [tab valueForKey:@"URL"];
                if (![url isKindOfClass:NSString.class] || !url.length || [url hasPrefix:@"dia://"]) continue;
                TweakItem *it = [TweakItem new];
                it.kind = TweakItemTab;
                it.title = [tab valueForKey:@"title"] ?: url;
                it.url = url;
                it.spaceName = eligible[wid];
                it.detail = it.spaceName.length ? [@"Switch to " stringByAppendingString:it.spaceName] : @"Switch to Tab";
                it.tabId = [tab valueForKey:@"tabId"];
                it.windowId = wid;
                it.symbol = @"link";
                it.frecency = 3.0;  // open tabs are usually what you're looking for
                [out addObject:it];
            }
        }
    } @catch (__unused NSException *e) {}
    return out;
}

- (NSArray<TweakItem *> *)loadBookmarks {
    NSData *data = [NSData dataWithContentsOfFile:[profileDir() stringByAppendingPathComponent:@"Bookmarks"]];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSMutableArray *out = [NSMutableArray array];
    __block void (^walk)(NSDictionary *) = nil;
    void (^__block __weak weakWalk)(NSDictionary *);
    weakWalk = walk = ^(NSDictionary *node) {
        if ([node[@"type"] isEqual:@"url"] && [node[@"url"] isKindOfClass:NSString.class]) {
            TweakItem *it = [TweakItem new];
            it.kind = TweakItemBookmark;
            it.title = [node[@"name"] isKindOfClass:NSString.class] ? node[@"name"] : node[@"url"];
            it.url = node[@"url"];
            it.detail = node[@"url"];
            it.symbol = @"bookmark";
            it.frecency = 1.0;
            [out addObject:it];
        }
        for (NSDictionary *c in [node[@"children"] isKindOfClass:NSArray.class] ? node[@"children"] : nil) if ([c isKindOfClass:NSDictionary.class]) weakWalk(c);
    };
    if (![json isKindOfClass:NSDictionary.class] || ![json[@"roots"] isKindOfClass:NSDictionary.class]) return @[];
    for (NSDictionary *root in [json[@"roots"] allValues]) if ([root isKindOfClass:NSDictionary.class]) walk(root);
    walk = nil;
    return out;
}

// Dia's default search engine, from the profile's Preferences + Web Data, and how much each site is used.
- (void)loadPreferences {
    NSString *path = [profileDir() stringByAppendingPathComponent:@"Preferences"];
    NSDictionary *stamp = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if ([path isEqual:_preferencesPath] && [stamp.fileModificationDate isEqual:_preferencesStamp.fileModificationDate]
        && stamp.fileSize == _preferencesStamp.fileSize) return;
    NSData *prefs = [NSData dataWithContentsOfFile:path];
    NSDictionary *p = prefs ? [NSJSONSerialization JSONObjectWithData:prefs options:0 error:nil] : nil;
    id (^at)(NSString *) = ^id(NSString *path) {
        id value = p;
        for (NSString *key in [path componentsSeparatedByString:@"/"]) value = [value isKindOfClass:NSDictionary.class] ? value[key] : nil;
        return value;
    };
    NSMutableDictionary *engagement = [NSMutableDictionary dictionary];
    NSDictionary *sites = at(@"profile/content_settings/exceptions/site_engagement");
    for (NSString *key in [sites isKindOfClass:NSDictionary.class] ? sites : nil) {
        id setting = [sites[key] isKindOfClass:NSDictionary.class] ? sites[key][@"setting"] : nil, score = [setting isKindOfClass:NSDictionary.class] ? setting[@"rawScore"] : nil;
        if ([score isKindOfClass:NSNumber.class]) engagement[ArcSite([key componentsSeparatedByString:@","].firstObject)] = score;
    }
    _preferencesStamp = p ? stamp : nil;
    _preferencesPath = path;
    _engagement = engagement;
    _searchTemplate = @"https://www.google.com/search?q={searchTerms}";
    NSString *guid = at(@"default_search_provider/guid");
    __block NSString *url = nil;
    if ([guid isKindOfClass:NSString.class])
        [self sqlite:@"Web Data" query:@"SELECT url FROM keywords WHERE sync_guid = ?1 LIMIT 1" bind:@[guid] row:^(sqlite3_stmt *s) {
            url = @((const char *)sqlite3_column_text(s, 0) ?: "");
        }];
    if (url.length) _searchTemplate = url;

}

- (NSString *)searchURLFor:(NSString *)text {
    NSMutableCharacterSet *allowed = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
    [allowed removeCharactersInString:@"&=+?#"];
    // nil for a lone surrogate (lossy UTF-8 conversion returns nil too); replacing with nil would throw.
    NSString *q = [text stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    NSString *u = [_searchTemplate ?: @"https://www.google.com/search?q={searchTerms}" stringByReplacingOccurrencesOfString:@"{searchTerms}" withString:q];
    u = [u stringByReplacingOccurrencesOfString:@"{google:baseURL}" withString:@"https://www.google.com/"];
    // Drop the remaining Chromium-only placeholders ({google:RLZ} etc.).
    NSRegularExpression *ph = [NSRegularExpression regularExpressionWithPattern:@"\\{[^}]*\\}" options:0 error:nil];
    u = [ph stringByReplacingMatchesInString:u options:0 range:NSMakeRange(0, u.length) withTemplate:@""];
    while ([u hasSuffix:@"&"]) u = [u substringToIndex:u.length - 1];
    return u;
}

- (NSString *)searchEngineName {
    NSString *host = [NSURL URLWithString:[self searchURLFor:@"x"]].host;
    for (NSString *n in @[@"Google", @"DuckDuckGo", @"Bing", @"Brave", @"Ecosia", @"Kagi", @"Perplexity", @"Startpage"])
        if ([host.lowercaseString containsString:n.lowercaseString]) return n;
    return host ?: @"the web";
}

#pragma mark - SQLite (read-only, never locks Dia's databases)

- (void)sqlite:(NSString *)file query:(NSString *)sql bind:(NSArray *)args row:(void (^)(sqlite3_stmt *))row {
    [self sqliteAt:[profileDir() stringByAppendingPathComponent:file] query:sql bind:args row:row];
}

- (void)sqliteAt:(NSString *)path query:(NSString *)sql bind:(NSArray *)args row:(void (^)(sqlite3_stmt *))row {
    ArcReadDatabase(path, sql, args, NO, row);
}

static NSString *likeEscape(NSString *s) {
    return [[[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"%" withString:@"\\%"]
            stringByReplacingOccurrencesOfString:@"_" withString:@"\\_"];
}

- (NSArray<TweakItem *> *)historyFor:(NSArray<NSString *> *)words {
    if (!words.count) return @[];
    // Every word must appear in the URL or title; rank by typed count, visits, recency.
    NSMutableString *where = [NSMutableString stringWithString:@"hidden = 0"];
    NSMutableArray *args = [NSMutableArray array];
    for (NSString *w in words) {
        // SQLite's LIKE folds ASCII case only, so non-ASCII words also try their upper and capitalized forms.
        NSArray *forms = [w canBeConvertedToEncoding:NSASCIIStringEncoding] ? @[w] : @[w, w.uppercaseString, w.capitalizedString];
        NSMutableString *any = [NSMutableString string];
        for (NSString *f in forms) {
            [args addObject:[NSString stringWithFormat:@"%%%@%%", likeEscape(f)]];
            [any appendFormat:@"%@url LIKE ?%lu ESCAPE '\\' OR title LIKE ?%lu ESCAPE '\\'", any.length ? @" OR " : @"", (unsigned long)args.count, (unsigned long)args.count];
        }
        [where appendFormat:@" AND (%@)", any];
    }
    return [self historyWhere:where args:args];
}

- (NSArray<TweakItem *> *)historyWhere:(NSString *)where args:(NSArray *)args {
    NSString *sql = [NSString stringWithFormat:@"SELECT url, title, visit_count, typed_count, last_visit_time FROM urls WHERE %@ "
                     "ORDER BY typed_count * 2 + visit_count DESC, last_visit_time DESC LIMIT 80", where];
    NSMutableArray *out = [NSMutableArray array];
    // Chromium time: microseconds since 1601-01-01.
    double nowChrome = (NSDate.date.timeIntervalSince1970 + 11644473600.0) * 1e6;
    [self sqlite:@"History" query:sql bind:args row:^(sqlite3_stmt *s) {
        TweakItem *it = [TweakItem new];
        it.kind = TweakItemHistory;
        it.url = @((const char *)sqlite3_column_text(s, 0) ?: "");
        NSString *title = @((const char *)sqlite3_column_text(s, 1) ?: "");
        it.title = title.length ? title : it.url;
        it.detail = it.url;
        it.symbol = @"link";
        double visits = sqlite3_column_int(s, 2), typed = sqlite3_column_int(s, 3);
        double age = MAX(0, (nowChrome - sqlite3_column_int64(s, 4)) / 1e6);
        // Log-scaled and uncapped, so a site visited thousands of times clearly outranks one visited dozens of times.
        it.frecency = log2(visits + 1) * 0.6 + log2(typed + 1) * 0.8 + 1.5 / (1 + age / 604800);
        ArcReset(it, 100);
        it->f[ArcVisits] = visits;
        it->f[ArcTyped] = typed;
        it->f[ArcLastSeen] = age;
        [out addObject:it];
    }];
    return out;
}

#pragma mark - Query

// The sites visited most, one page for each, leaving out the ones in `seen`. Runs on _queue.
- (void)addMostVisitedTo:(NSMutableArray<TweakItem *> *)out seen:(NSMutableSet *)seen upTo:(NSUInteger)count {
    NSArray *often = _frequent;
    for (TweakItem *item in [often sortedArrayUsingComparator:^NSComparisonResult(TweakItem *a, TweakItem *b) { return [@(b.frecency) compare:@(a.frecency)]; }]) {
        if (out.count >= count) return;
        NSString *site = ArcSite(item.url);
        if (!site.length || [seen containsObject:site]) continue;
        [seen addObject:site];
        [out addObject:item];
    }
}

- (void)suggestionsForPage:(NSString *)url done:(void (^)(NSArray<TweakItem *> *))done {
    NSUInteger gen = ++_generation;
    TweakItem *page = [TweakItem new];
    page.kind = TweakItemHistory;
    page.url = page.title = url;
    page.symbol = @"link";
    for (TweakItem *tab in _tabs) if ([tab.tabId isEqual:self.activeTabID] && tab.title.length) page.title = tab.title;
    dispatch_async(_queue, ^{
        if (gen != self->_generation) return;
        NSMutableArray<TweakItem *> *out = [NSMutableArray arrayWithObject:page];
        [self addMostVisitedTo:out seen:[NSMutableSet setWithObject:ArcSite(url)] upTo:5];
        dispatch_async(dispatch_get_main_queue(), ^{ if (gen == self->_generation) done(out); });
    });
}

// Nothing typed: the last tabs looked at, at most four, then the sites visited most, five rows in all.
- (void)suggestionsForNothing:(void (^)(NSArray<TweakItem *> *))done {
    NSUInteger gen = _generation;
    NSMutableArray<TweakItem *> *out = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new], *sites = [NSMutableSet setWithObject:ArcSite(_activeURL)];
    // Keep the first occurrence of a tab shared by several windows.
    NSMutableDictionary *byID = [NSMutableDictionary dictionaryWithCapacity:_tabs.count];
    for (TweakItem *tab in _tabs) if (tab.tabId && !byID[tab.tabId]) byID[tab.tabId] = tab;
    NSMutableArray *recent = [NSMutableArray array];
    for (NSString *key in ArcRecent) if (byID[key]) [recent addObject:byID[key]];
    for (TweakItem *it in [recent arrayByAddingObjectsFromArray:_tabs]) {
        if ([it.tabId isEqual:self.activeTabID] || [seen containsObject:it.url] || ArcIsBlankURL(it.url)) continue;
        [seen addObject:it.url];
        [sites addObject:ArcSite(it.url)];
        [out addObject:it];
        if (out.count == 4) break;
    }
    // Reserve all five slots on the first draw, then trim if history is sparse.
    if (out.count) done([out copy]);
    dispatch_async(_queue, ^{
        if (gen != self->_generation) return;
        [self addMostVisitedTo:out seen:sites upTo:5];
        dispatch_async(dispatch_get_main_queue(), ^{ if (gen == self->_generation) done(out); });
    });
}

// A bounded parser, never an expression evaluator or a scripting bridge.
// An equals sign keeps incomplete input out of history and web searches.
typedef struct { const char *p; int depth; } ArcArithmetic;
static void ArcSpaces(ArcArithmetic *s) {
    while (*s->p == ' ' || *s->p == '\t') ++s->p;
}
static double ArcSum(ArcArithmetic *s);
static double ArcNumber(ArcArithmetic *s) {
    ArcSpaces(s);
    double sign = 1;
    if (*s->p == '+' || *s->p == '-') {
        if (*s->p++ == '-') sign = -1;
        ArcSpaces(s);
    }
    double value = 0;
    if (*s->p == '(') {
        if (++s->depth > 24) return NAN;
        ++s->p;
        value = ArcSum(s);
        ArcSpaces(s);
        if (*s->p != ')') return NAN;
        ++s->p; --s->depth;
    } else {
        BOOL digit = NO;
        while (*s->p >= '0' && *s->p <= '9') {
            value = value * 10 + (*s->p++ - '0');
            digit = YES;
        }
        if (*s->p == '.') {
            ++s->p;
            double scale = 0.1;
            while (*s->p >= '0' && *s->p <= '9') {
                value += scale * (*s->p++ - '0');
                scale *= 0.1;
                digit = YES;
            }
        }
        if (!digit) return NAN;
    }
    ArcSpaces(s);
    if (*s->p == '%') { value /= 100; ++s->p; }
    return sign * value;
}
static double ArcProduct(ArcArithmetic *s) {
    double value = ArcNumber(s);
    for (;;) {
        ArcSpaces(s);
        char op = *s->p;
        if (!isfinite(value) || (op != '*' && op != '/')) return value;
        ++s->p;
        double next = ArcNumber(s);
        if (!isfinite(next) || (op == '/' && next == 0)) return NAN;
        value = op == '*' ? value * next : value / next;
    }
}
static double ArcSum(ArcArithmetic *s) {
    double value = ArcProduct(s);
    for (;;) {
        ArcSpaces(s);
        char op = *s->p;
        if (!isfinite(value) || (op != '+' && op != '-')) return value;
        ++s->p;
        double next = ArcProduct(s);
        value = op == '+' ? value + next : value - next;
    }
}
static NSString *ArcCalculate(NSString *input) {
    if (!input.length || input.length > 256) return nil;
    NSString *normalized = [[[input stringByReplacingOccurrencesOfString:@"×" withString:@"*"]
        stringByReplacingOccurrencesOfString:@"÷" withString:@"/"] stringByReplacingOccurrencesOfString:@"−" withString:@"-"];
    const char *text = normalized.UTF8String;
    if (!text || strlen(text) != [normalized lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return nil;
    ArcArithmetic cursor = {text, 0};
    double value = ArcSum(&cursor);
    if (*cursor.p || cursor.depth || !isfinite(value)) return nil;
    return [NSString stringWithFormat:@"%.14g", value == 0 ? 0.0 : value];
}

// @ by itself opens a local picker. A literal handle or email still works.
static NSArray *ArcModes(void) {
    static NSArray *modes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        modes = @[
            @[@"@tabs ", @"All open tabs", @"rectangle.on.rectangle"],
            @[@"@here ", @"Tabs in this window", @"macwindow"],
            @[@"@bookmarks ", @"Bookmarks", @"bookmark"],
            @[@"@history ", @"Browsing history", @"clock"],
            @[@"> ", @"Browser commands", @"command"]
        ];
    });
    return modes;
}

static NSString *ArcScope(NSString *input) {
    NSString *lower = input.lowercaseString;
    if ([lower isEqual:@"@"]) return @"@";
    if ([lower hasPrefix:@"="]) return @"=";
    for (NSArray *mode in ArcModes()) if ([lower hasPrefix:mode[0]]) return mode[0];
    return nil;
}

BOOL ArcLocalQuery(NSString *input) { return ArcScope(input) != nil; }

// Keep duplicate URLs in separate tabs selectable, with stable order for ties.
static NSArray *ArcScopedRows(NSArray<TweakItem *> *pool, NSArray *words, NSString *active) {
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSString *needle = [words componentsJoinedByString:@" "];
    for (TweakItem *item in pool) {
        if (item.kind == TweakItemTab && ([item.tabId isEqual:active] || ArcIsBlankURL(item.url))) continue;
        id key = item.kind == TweakItemTab && item.tabId ? @[item.windowId ?: @"", item.tabId] : item.url;
        if (key && [seen containsObject:key]) continue;
        NSString *title = item.title.lowercaseString ?: @"";
        NSString *url = item.url.lowercaseString ?: @"";
        NSString *space = item.spaceName.lowercaseString;
        BOOL match = YES;
        for (NSString *word in words)
            if (![title containsString:word] && ![url containsString:word] && ![space containsString:word]) { match = NO; break; }
        if (!match) continue;
        if (key) [seen addObject:key];
        NSInteger priority = !needle.length ? 0 : [title isEqual:needle] ? 3 :
            [title hasPrefix:needle] ? 2 : [title containsString:needle] ? 1 : 0;
        NSUInteger index = 0;
        while (index < rows.count && [rows[index][0] integerValue] >= priority) ++index;
        if (index < 5) {
            [rows insertObject:@[@(priority), item] atIndex:index];
            if (rows.count > 5) [rows removeLastObject];
        }
    }
    NSMutableArray *result = [NSMutableArray array];
    for (NSArray *row in rows) [result addObject:row.lastObject];
    return [result copy];
}

- (void)cancelQuery { ++_generation; }

- (void)query:(NSString *)text done:(void (^)(NSArray<TweakItem *> *))done {
    NSUInteger gen = ++_generation;
    NSString *scope = ArcScope(text);
    NSString *q = [[text substringFromIndex:scope.length] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if ([scope isEqual:@"@"]) {
        NSMutableArray *rows = [NSMutableArray new];
        for (NSArray *mode in ArcModes()) {
            TweakItem *it = [TweakItem new];
            it.kind = TweakItemScope;
            it.title = mode[1];
            it.scopePrefix = mode[0];
            it.detail = mode[0];
            it.symbol = mode[2];
            [rows addObject:it];
        }
        done([rows copy]);
        return;
    }
    if ([scope isEqual:@"="]) {
        NSString *value = ArcCalculate(q);
        if (!value) { done(@[]); return; }
        TweakItem *result = [TweakItem new];
        result.kind = TweakItemCalculation;
        result.title = value;
        result.detail = @"Return to copy";
        result.symbol = @"function";
        done(@[result]);
        return;
    }
    if (scope) {
        NSArray *words = [[q componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if (words.count > 32 || q.length > 1024) { done(@[]); return; }
        if ([scope isEqual:@"@tabs "]) { done(ArcScopedRows(_tabs, words, self.activeTabID)); return; }
        if ([scope isEqual:@"@here "]) {
            NSMutableArray *here = [NSMutableArray new];
            for (TweakItem *it in _tabs) if ([it.windowId isEqual:_hostWindowID]) [here addObject:it];
            done(ArcScopedRows(here, words, self.activeTabID));
            return;
        }
        if ([scope isEqual:@"> "]) {
            if (!_commands) _commands = [self loadCommands];
            done(ArcScopedRows(_commands, words, nil));
            return;
        }
        dispatch_async(_queue, ^{
            if (gen != self->_generation) return;
            NSArray *pool = [scope isEqual:@"@bookmarks "] ? self->_bookmarks :
                (words.count ? [self historyFor:words] : self->_frequent);
            NSArray *rows = ArcScopedRows(pool, words, nil);
            dispatch_async(dispatch_get_main_queue(), ^{ if (gen == self->_generation) done(rows); });
        });
        return;
    }
    if (!q.length) { [self suggestionsForNothing:done]; return; }
    if (q.length >= 3 && !_commands && !looksLikeURL(q)) _commands = [self loadCommands];
    if (!_pages) _pages = [self loadPages];
    [self rank:text done:done];
}

// Earlier searches that start with what's typed, aged the way Chromium does it.
- (NSArray<TweakItem *> *)searchesFor:(NSString *)q {
    NSMutableArray *out = [NSMutableArray array];
    double nowChrome = (NSDate.date.timeIntervalSince1970 + 11644473600.0) * 1e6;
    [self sqlite:@"History" query:@"SELECT k.term, MAX(u.last_visit_time), SUM(u.visit_count) FROM keyword_search_terms k JOIN urls u ON u.id = k.url_id "
                                   "WHERE k.normalized_term LIKE ?1 ESCAPE '\\' GROUP BY k.normalized_term ORDER BY 2 DESC LIMIT 3"
            bind:@[ [likeEscape(q) stringByAppendingString:@"%"] ] row:^(sqlite3_stmt *s) {
        TweakItem *it = [TweakItem new];
        it.kind = TweakItemSearch;
        it.title = @((const char *)sqlite3_column_text(s, 0) ?: "");
        it.url = [self searchURLFor:it.title];
        it.symbol = @"magnifyingglass";
        double age = MAX(0, (nowChrome - sqlite3_column_int64(s, 1)) / 1e6);
        ArcReset(it, 99);
        it->f[ArcLastSeen] = age;
        it->f[ArcVisits] = sqlite3_column_int(s, 2);
        it->relevance = MAX(0, 1050 - 6.5 * pow(age, 0.3));
        [out addObject:it];
    }];
    return out;
}

- (void)rank:(NSString *)text done:(void (^)(NSArray<TweakItem *> *))done {
    NSString *q = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    NSUInteger gen = _generation;
    NSArray<NSString *> *words = [[q componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    // These are replaced on each open, so read them here on main, not on the queue.
    NSArray *commands = _commands, *pages = _pages, *tabs = _tabs;
    NSString *activeURL = ArcBareURL(_activeURL), *activeTab = self.activeTabID, *searchURL = [self searchURLFor:text], *engine = [self searchEngineName];
    NSDictionary *engagement = _engagement, *seenAt = [ArcSeen copy];
    dispatch_async(_queue, ^{
        if (gen != self->_generation) return;  // typed past; don't scan History for this one
        NSArray *bookmarks = self->_bookmarks;
        BOOL address = looksLikeURL(q), oneWord = words.count == 1;

        // 1. What Chromium's own address bar would offer, best first.
        NSMutableArray<TweakItem *> *chromium = [NSMutableArray array];
        TweakItem *typed = [TweakItem new];
        typed.kind = TweakItemSearch;
        typed.title = text;
        typed.url = searchURL;
        typed.detail = [@"Search " stringByAppendingString:engine];
        typed.symbol = @"magnifyingglass";
        ArcReset(typed, 100);
        typed->relevance = address ? 850 : 1300;
        [chromium addObject:typed];
        if (address) {
            TweakItem *go = [TweakItem new];
            go.kind = TweakItemURL;
            go.url = TweakResolveInput(text);
            go.title = text;
            go.detail = @"Open";
            go.symbol = @"link";
            ArcReset(go, 100);
            go->relevance = 1200;
            [chromium addObject:go];
        }
        NSMutableDictionary<NSString *, TweakItem *> *visited = [NSMutableDictionary dictionary];
        NSMutableArray<TweakItem *> *history = [NSMutableArray array];
        for (TweakItem *it in [self historyFor:words]) {
            NSString *bare = ArcBareURL(it.url);
            if (!visited[bare]) visited[bare] = it;
            // Result pages of the search engine aren't offered as pages; the searches themselves are.
            if ([ArcSite(it.url) hasPrefix:@"google."] && [bare containsString:@"/search?"]) continue;
            if (!ArcMatch(it, words, q, it.title, it.url)) continue;
            double match = MAX(it->f[ArcURLScore] * ([ArcSite(it.url) hasPrefix:q] ? 1 : 0.7), it->f[ArcTitleScore]);
            it->relevance = 300 + 1000 * match * MIN(1, it.frecency / 7);
            [history addObject:it];
        }
        NSComparator byRelevance = ^NSComparisonResult(TweakItem *a, TweakItem *b) { return a->relevance > b->relevance ? NSOrderedAscending : a->relevance < b->relevance ? NSOrderedDescending : NSOrderedSame; };
        [history sortWithOptions:NSSortStable usingComparator:byRelevance];
        // As in Chromium, one address that starts with what's typed can complete in place; the rest of them score in the 900s.
        if (oneWord) {
            NSMutableArray<TweakItem *> *starts = [NSMutableArray array];
            double (^weight)(TweakItem *) = ^double(TweakItem *it) { return it.frecency * 4 - MIN(60, ArcBareURL(it.url).length / 2.0); };
            for (TweakItem *it in history) if ([ArcBareURL(it.url) hasPrefix:q]) [starts addObject:it];
            [starts sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(TweakItem *a, TweakItem *b) { return [@(weight(b)) compare:@(weight(a))]; }];
            for (NSUInteger i = 0; i < starts.count; i++) {
                TweakItem *it = starts[i];
                BOOL known = it->f[ArcTyped] > 0 || it->f[ArcVisits] >= 4;
                it->relevance = !i && known ? 1400 : MIN(900 + (double)(starts.count - i), 999);
            }
            [history sortWithOptions:NSSortStable usingComparator:byRelevance];
        }
        [chromium addObjectsFromArray:[history subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)6, history.count))]];
        for (TweakItem *it in bookmarks) {
            ArcReset(it, 100);
            if (!ArcMatch(it, words, q, it.title, it.url)) continue;
            it->relevance = 900 + 150 * MAX(it->f[ArcTitleScore], it->f[ArcURLScore]);
            [chromium addObject:it];
        }
        [chromium addObjectsFromArray:[self searchesFor:q]];
        [chromium sortWithOptions:NSSortStable usingComparator:byRelevance];
        NSMutableArray<TweakItem *> *all = [NSMutableArray array];
        NSMutableSet *have = [NSMutableSet set];
        NSMutableDictionary<NSString *, TweakItem *> *pageByURL = [NSMutableDictionary new];
        for (TweakItem *it in chromium) {
            NSString *key = it.kind == TweakItemSearch ? [@"? " stringByAppendingString:it.title.lowercaseString] : ArcBareURL(it.url);
            if ([have containsObject:key]) continue;
            [have addObject:key];
            if (it.kind != TweakItemSearch) pageByURL[key] = it;
            it->f[ArcChromiumRank] = all.count;
            it->f[ArcRelevance] = it->relevance;
            ArcMatch(it, words, q, it.title, it.kind == TweakItemSearch ? nil : it.url);
            [all addObject:it];
            if (all.count == 10) break;
        }
        if (all.count) ArcBoost(all[0], 15, 3);  // Chromium's own first choice
        if (!address) ArcBoost(typed, 15, 2);

        // 2. Open tabs. One that's also in history keeps what's known about the page.
        if (gen != self->_generation) return;
        for (TweakItem *it in tabs) {
            NSString *bare = ArcBareURL(it.url);
            if ([it.tabId isEqual:activeTab] || [bare isEqualToString:activeURL]) continue;
            ArcReset(it, 101);
            if (!ArcMatch(it, words, q, it.title, it.url)) continue;
            TweakItem *known = visited[bare];
            if (known) for (int i = ArcLastSeen; i <= ArcTyped; i++) it->f[i] = known->f[i];
            TweakItem *page = pageByURL[bare];
            if (page) {
                it->f[ArcChromiumRank] = page->f[ArcChromiumRank];
                it->f[ArcRelevance] = page->f[ArcRelevance];
            }
            NSDate *seen = it.tabId ? seenAt[it.tabId] : nil;
            if (seen) it->f[ArcLastSeen] = MIN(it->f[ArcLastSeen], -seen.timeIntervalSinceNow);
            if (seen && it->f[ArcLastSeen] < 3600) ArcBoost(it, 15, 3);
            [all addObject:it];
        }

        // 3. Arc's list of well-known sites, by the start of their name or address.
        NSUInteger known = 0;
        for (TweakItem *it in self->_topSites) {
            if (!oneWord || (![ArcSite(it.url) hasPrefix:q] && ![it.title.lowercaseString hasPrefix:q])) continue;
            ArcReset(it, 96.1);
            ArcMatch(it, words, q, it.title, it.url);
            it->f[ArcSiteRank] = it.frecency;
            [all addObject:it];
            if (++known == 3) break;
        }

        // 4. Dia's commands and settings pages, once their name is clearly being typed.
        for (NSArray<TweakItem *> *list in @[ commands ?: @[], pages ?: @[] ])
            for (TweakItem *it in list) {
                ArcReset(it, 100);
                if (q.length < 3 || !ArcMatch(it, words, q, it.title, nil) || it->f[ArcTitleScore] < 0.8) continue;
                NSString *title = it.title.lowercaseString;
                it->f[ArcFuzzy] = [title isEqualToString:q] ? 1 : [title hasPrefix:q] ? 0.6 + 0.4 * it->f[ArcTitleShare] : 0.3 + 0.4 * it->f[ArcTitleShare];
                if (it->f[ArcFuzzy] > 0.8) ArcBoost(it, 100, 15);
                [all addObject:it];
            }

        for (TweakItem *it in all) {
            if (it.kind == TweakItemSearch || it.kind == TweakItemCommand || it.kind == TweakItemPage) continue;
            NSString *site = ArcSite(it.url), *bare = ArcBareURL(it.url);
            it->f[ArcEngagement] = [engagement[site] doubleValue];
            NSUInteger place = [self->_mostVisited indexOfObject:it.url];
            if (place < 20) it->f[ArcVisitRank] = place;
            // Only a site's front page counts as its domain.
            BOOL front = [bare isEqualToString:site];
            if (front && [site isEqualToString:q]) ArcBoost(it, 100, 15);
            else if (front && [site hasPrefix:q]) ArcBoost(it, 40, 3);
            if ([bare isEqualToString:q]) ArcBoost(it, 40, 3);
        }
        ArcRank(all);

        // An open tab stands in for the same page from history. Only the
        // first five distinct rows can ever be drawn in the command bar.
        NSMutableSet *openURLs = [NSMutableSet set], *shown = [NSMutableSet set];
        for (TweakItem *it in all) if (it.kind == TweakItemTab) [openURLs addObject:ArcBareURL(it.url)];
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:5];
        for (TweakItem *it in all) {
            if (it.kind != TweakItemCommand && it.kind != TweakItemPage) {
                NSString *key = it.kind == TweakItemSearch ? [@"? " stringByAppendingString:it.title.lowercaseString] : ArcBareURL(it.url);
                if ([shown containsObject:key] || (it.kind != TweakItemTab && [openURLs containsObject:key])) continue;
                [shown addObject:key];
            }
            [items addObject:it];
            if (items.count == 5) break;
        }
        NSArray *first = [items copy];
        dispatch_async(dispatch_get_main_queue(), ^{ if (gen == self->_generation) done(first); });
    });
}

// Only the first row completes in place, since that's the one Return opens.
- (NSString *)completionFor:(NSString *)text inItems:(NSArray<TweakItem *> *)items {
    NSString *q = text.lowercaseString, *url = items.firstObject.url;
    TweakItemKind kind = items.firstObject.kind;
    if (!q.length || (kind != TweakItemHistory && kind != TweakItemTab && kind != TweakItemBookmark) || [q rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location != NSNotFound) return nil;
    for (NSString *prefix in @[ @"https://", @"http://", @"www." ]) if ([url.lowercaseString hasPrefix:prefix]) url = [url substringFromIndex:prefix.length];
    if ([url hasSuffix:@"/"]) url = [url substringToIndex:url.length - 1];
    return url.length > q.length && [url.lowercaseString hasPrefix:q] ? url : nil;
}

#pragma mark - Favicons

- (NSImage *)faviconFor:(NSString *)url {
    return [_siteIcons imageForOrigin:ArcIconOrigin(url)];
}

- (void)loadIconsFor:(NSArray<TweakItem *> *)items ready:(void (^)(void))ready {
    for (TweakItem *item in items) {
        if (!item.usesSiteIcon) continue;
        [_siteIcons loadOrigin:ArcIconOrigin(item.url) forOwner:self ready:ready];
    }
}

@end

// Decode once at icon size. Transparent single-color marks (for example a
// white logo on a light card) get a small contrasting backing in both themes.
static NSImage *ArcDecodeSiteIcon(NSData *data) {
    if (!data.length) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    NSDictionary *options = @{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (id)kCGImageSourceThumbnailMaxPixelSize:@48,
                              (id)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumb) return nil;
    CGFloat w = CGImageGetWidth(thumb), h = CGImageGetHeight(thumb);
    unsigned char pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, 16, 16, 8, 16 * 4, rgb, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(rgb);
    if (!ctx) { CGImageRelease(thumb); return nil; }
    CGContextDrawImage(ctx, CGRectMake(0,0,16,16), thumb);
    CGContextRelease(ctx);
    int solid = 0, white = 0, black = 0;
    for (int i = 0; i < sizeof(pixels); i += 4) {
        int a = pixels[i+3];
        if (a < 64) continue;
        solid++;
        if (MIN(MIN(pixels[i],pixels[i+1]),pixels[i+2]) > a * 0.80) white++;
        if (MAX(MAX(pixels[i],pixels[i+1]),pixels[i+2]) < a * 0.24) black++;
    }
    NSImage *mark = [[NSImage alloc] initWithCGImage:thumb size:NSZeroSize];
    CGImageRelease(thumb);
    if (!solid) return nil;
    BOOL plate = solid < 245 && MAX(white, black) > solid * 0.93;
    CGFloat scale = (plate ? 13 : 16) / MAX(w,h);
    NSRect box = NSMakeRect(8 - w*scale/2, 8 - h*scale/2, w*scale, h*scale);
    return [NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        if (plate) {
            [[NSColor colorWithWhite:white > black ? 0.16 : 0.98 alpha:1] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4 yRadius:4] fill];
        }
        [mark drawInRect:box fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        return YES;
    }];
}

static NSImage *ArcSavedIcon(NSString *url, NSArray *files) {
    __block NSImage *art = nil;
    void (^take)(sqlite3_stmt *) = ^(sqlite3_stmt *s) {
        int length = sqlite3_column_bytes(s, 0);
        if (!art && length > 0 && length <= 1024 * 1024)
            art = ArcDecodeSiteIcon([NSData dataWithBytes:sqlite3_column_blob(s, 0) length:length]);
    };
    // This page first, then any page on the same site. Ranges rather than LIKE, so SQLite can use its index.
    NSString *start = @"SELECT b.image_data FROM icon_mapping m JOIN favicon_bitmaps b ON b.icon_id = m.icon_id WHERE ";
    NSString *exact = [start stringByAppendingString:@"m.page_url = ?1 AND length(b.image_data) > 0 ORDER BY b.width DESC LIMIT 4"];
    NSString *near = [start stringByAppendingString:@"m.page_url >= ?1 AND m.page_url < ?2 AND length(b.image_data) > 0 ORDER BY m.page_url, b.width DESC LIMIT 4"];
    for (NSString *file in files) if (!art) ArcReadDatabase(file, exact, @[url], NO, take);
    NSURL *page = [NSURL URLWithString:url];
    if (art || !page.host.length || ![@[@"https", @"http"] containsObject:page.scheme.lowercaseString]) return art;
    NSString *site = ArcSite(url);
    NSArray *hosts = [site containsString:@":"] || ![site containsString:@"."] ? @[page.host] :
        @[page.host, [site isEqual:page.host.lowercaseString] ? [@"www." stringByAppendingString:site] : site];
    for (NSString *host in hosts) {
        NSURLComponents *origin = [NSURLComponents new];
        origin.scheme = page.scheme;
        origin.host = host;
        origin.port = page.port;
        NSString *base = origin.string;
        if (!base.length) continue;
        NSString *from = [base stringByAppendingString:@"/"], *to = [base stringByAppendingString:@"0"];
        for (NSString *file in files) {
            ArcReadDatabase(file, near, @[from, to], NO, take);
            if (art) return art;
        }
    }
    return art;
}

#pragma mark - Sidebar site icons

// A row can be reused or navigated while the cache is loading. Invalidate
// layout when ready, then resolve the current row again before drawing.
extern id DPViewModelDelegate(NSView *) __attribute__((weak_import));
static char ArcSiteKey;

static NSString *ArcIconOrigin(NSString *url) {
    if (!url.length) return nil;
    NSURLComponents *c = [NSURLComponents componentsWithString:url];
    if (!c.host.length || ![@[@"https", @"http"] containsObject:c.scheme.lowercaseString]) return nil;
    c.scheme = c.scheme.lowercaseString;
    c.host = c.host.lowercaseString;
    c.user = nil; c.password = nil; c.query = nil; c.fragment = nil;
    c.path = @"/";
    return c.string;
}

static NSString *ArcRowOrigin(NSView *content) {
    NSWindow *window = content.window;
    if (!ArcSidebar.on || !ArcSwitcher(window) || !window.identifier.length) return nil;
    id owner = DPViewModelDelegate ? DPViewModelDelegate(content) : nil;
    if (!owner) owner = DPSwiftValue(DPSwiftValue(content, @"viewModel"), @"delegate");
    NSString *url = ArcURLString(DPSwiftValue(owner, @"webContentURL"));
    if (!url.length) {
        NSString *tabID = DPUUIDsIn([DPSwiftValue(owner, @"tabID") description].uppercaseString).firstObject;
        if (tabID) url = ArcURLString(DPValueForKey(ArcScriptTab(window.identifier, tabID), @"URL"));
    }
    return ArcIconOrigin(url);
}

static NSImage *ArcSiteLetter(NSString *origin) {
    NSString *host = ArcSite(origin);
    if (!host.length) return nil;
    NSString *letter = [[host substringWithRange:[host rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString];
    NSUInteger seed = 0;
    for (NSUInteger i = 0; i < host.length; ++i) seed = seed * 31 + [host characterAtIndex:i];
    NSColor *tint = [NSColor colorWithHue:(seed % 360) / 360.0 saturation:0.58 brightness:0.64 alpha:1];
    return [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [tint setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4 yRadius:4] fill];
        NSFont *font = [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold];
        NSDictionary *style = @{NSFontAttributeName:font, NSForegroundColorAttributeName:NSColor.whiteColor};
        CGFloat w = [letter sizeWithAttributes:style].width;
        [letter drawAtPoint:NSMakePoint((16 - w) / 2, 8 - font.ascender + font.capHeight / 2) withAttributes:style];
        return YES;
    }];
}

static NSImage *ArcLookupSiteIcon(NSString *origin, NSBundle *browser) {
    NSImage *art = ArcSavedIcon(origin, iconFiles());
    // Dia's sign-in page often has no favicon of its own.
    if (!art && [origin isEqual:@"https://auth.diabrowser.com/"] &&
        [browser.bundleIdentifier isEqual:@"company.thebrowser.dia"]) {
        NSString *path = [browser pathForResource:@"AppIcon" ofType:@"icns"];
        if (path) art = ArcDecodeSiteIcon([NSData dataWithContentsOfFile:path]);
    }
    return art;
}

// Main-thread cache. The first paint always has artwork. Only background
// workers open the on-disk caches and they receive an origin, never a tab URL.
@interface ArcSiteIcon : NSObject
@property (strong) NSImage *image;
@property NSTimeInterval retryAfter;
@end
@implementation ArcSiteIcon
@end

@implementation ArcSiteIcons {
    NSCache<NSString *, ArcSiteIcon *> *_icons;
    NSMutableDictionary<NSString *, NSMapTable<id, dispatch_block_t> *> *_pending;
    dispatch_queue_t _queue;
    NSImage *(^_lookup)(NSString *);
}

+ (instancetype)shared {
    static ArcSiteIcons *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[ArcSiteIcons alloc] initWithLookup:^NSImage *(NSString *origin) {
            return ArcLookupSiteIcon(origin, NSBundle.mainBundle);
        }];
    });
    return shared;
}

- (instancetype)initWithLookup:(NSImage *(^)(NSString *))lookup {
    if ((self = [super init])) {
        _icons = [NSCache new];
        _icons.countLimit = 512;
        _pending = [NSMutableDictionary new];
        _lookup = [lookup copy];
        _queue = dispatch_queue_create("arclook.site-icons", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (ArcSiteIcon *)entry:(NSString *)origin {
    if (!origin.length) return nil;
    ArcSiteIcon *entry = [_icons objectForKey:origin];
    if (!entry) {
        entry = [ArcSiteIcon new];
        entry.image = ArcSiteLetter(origin);
        [_icons setObject:entry forKey:origin];
    }
    return entry;
}

- (NSImage *)imageForOrigin:(NSString *)origin {
    return [self entry:origin].image;
}

- (void)loadOrigin:(NSString *)origin forOwner:(id)owner ready:(dispatch_block_t)ready {
    ArcSiteIcon *entry = [self entry:origin];
    if (!entry || !owner || entry.retryAfter > NSProcessInfo.processInfo.systemUptime) return;
    // One outstanding request per site. A new query or layout from the same
    // view replaces its callback without dropping other waiting views.
    NSMapTable *waiting = _pending[origin];
    if (waiting) {
        [waiting setObject:[ready copy] forKey:owner];
        return;
    }
    waiting = _pending[origin] = [NSMapTable weakToStrongObjectsMapTable];
    [waiting setObject:[ready copy] forKey:owner];
    dispatch_async(_queue, ^{
        NSImage *art = self->_lookup(origin);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (art) entry.image = art;
            // Let a newly visited or temporarily unavailable site recover.
            entry.retryAfter = NSProcessInfo.processInfo.systemUptime + (art ? 3600 : 30);
            [self->_icons setObject:entry forKey:origin];
            [self->_pending removeObjectForKey:origin];
            for (dispatch_block_t block in waiting.objectEnumerator.allObjects) block();
        });
    });
}
@end

static NSImage *ArcSiteImage(NSString *origin, NSView *row) {
    __weak NSView *weakRow = row;
    [ArcSiteIcons.shared loadOrigin:origin forOwner:row ready:^{
        NSView *view = weakRow;
        if (ArcSidebar.on && view.window) view.needsLayout = YES;
    }];
    return [ArcSiteIcons.shared imageForOrigin:origin];
}

static BOOL ArcIsGlobe(NSImage *image) {
    if (!image.isTemplate) return NO;
    static NSString *spoken;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ spoken = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil].accessibilityDescription; });
    return (spoken.length && [image.accessibilityDescription isEqual:spoken]) ||
        [image.name.lowercaseString isEqual:@"globe"] || [image.description containsString:@"symbol = globe>"];
}

static void ArcReplaceGlobe(NSImageView *view, NSImage *art) {
    NSImage *original = DPDiaValue(view, &ArcSiteKey, view.image);
    if (!ArcIsGlobe(original)) art = nil;
    if (art) DPOverride(view, &ArcSiteKey, original, art);
    else DPSet(view, &ArcSiteKey, nil);
    NSImage *target = art ?: original;
    if (view.image != target && DPMayAdjust(view)) view.image = target;
}

void ArcStyleSiteIcon(NSView *content) {
    NSImageView *view = (NSImageView *)DPFindView(content, ^BOOL(NSView *v) {
        return [v isKindOfClass:NSImageView.class] &&
            (DPGet(v, &ArcSiteKey) || (!v.hiddenOrHasHiddenAncestor && ArcIsGlobe([(NSImageView *)v image])));
    });
    if (!view) return;
    NSString *origin = nil;
    if (ArcSidebar.on && !view.hiddenOrHasHiddenAncestor && ArcIsGlobe(DPDiaValue(view, &ArcSiteKey, view.image))) {
        NSView *tab = content.superview;
        while (tab && !DPIsKind(tab, DPDiaTabView)) tab = tab.superview;
        // A split has its own composite icon and may expose only one URL.
        if (tab && !DPFindView(tab, ^BOOL(NSView *v) { return v != content && DPIsKind(v, DPDiaTabContentView); }))
            origin = ArcRowOrigin(content);
    }
    ArcReplaceGlobe(view, origin ? ArcSiteImage(origin, content) : nil);
}
