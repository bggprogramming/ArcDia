// From DayPatch (github.com/ejthbit/daypatch, MIT License, see LICENSE-DayPatch.txt), adapted for ArcLook.
// Result sources and ranking for the daypatch command bar.
#import <AppKit/AppKit.h>

extern NSString *const ArcSnapshotUpdated;
BOOL ArcLocalQuery(NSString *input);
NSArray *ArcRefreshWindows(void);
NSArray *ArcCurrentWindows(void);
void ArcInstallTabTracking(void);
NSString *ArcDisplayedURL(NSWindow *window);
void ArcAddressChanged(NSWindow *window, NSString *url);
void ArcRefreshSelection(NSWindow *window);
id ArcScriptWindow(NSWindow *window);
id TweakActiveTabForWindow(NSWindow *window);
NSString *TweakURLForWindow(NSWindow *window);
void TweakNavigateWindow(NSWindow *window, NSString *url);
void TweakOpenInNewTab(NSWindow *window, NSString *url);
void ArcCloseTab(NSWindow *window, NSString *tabID);
NSString *TweakResolveURL(NSString *input);
NSString *TweakResolveInput(NSString *input);
id ArcScriptTab(NSString *windowID, NSString *tabID);
void ArcNoteActiveTab(NSWindow *window);
id ArcRecentSurvivor(NSWindow *window, NSString *closing);
BOOL ArcIsBlankURL(NSString *url);
void ArcStyleSiteIcon(NSView *content);


typedef NS_ENUM(NSInteger, TweakItemKind) {
    TweakItemSearch,
    TweakItemURL,       // what was typed, when it looks like an address
    TweakItemCommand,   // a Dia menu command
    TweakItemPage,      // a chrome:// page
    TweakItemTab,       // an open tab
    TweakItemBookmark,
    TweakItemHistory,
    TweakItemCalculation,
    TweakItemScope,
};

@interface TweakItem : NSObject
@property (nonatomic) TweakItemKind kind;
@property (nonatomic, readonly) BOOL usesSiteIcon;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;     // URL, shortcut, or "Switch to tab"
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy) NSString *symbol;     // SF Symbol when there's no favicon
@property (nonatomic, strong) NSMenuItem *menuItem;
@property (nonatomic, copy) NSString *tabId;
@property (nonatomic, copy) NSString *windowId;
@property (nonatomic, copy) NSString *scopePrefix;
@property (nonatomic, copy) NSString *spaceName;
@property (nonatomic) double score;
@property (nonatomic) double frecency;            // history/bookmark/tab prior
@end

@interface TweakCommandSources : NSObject
// Prepare suggestions for the current window.
- (void)prepareForWindow:(NSWindow *)window;
- (void)cancelQuery;
// Results are local. Callbacks run on main.
- (void)query:(NSString *)text done:(void (^)(NSArray<TweakItem *> *items))done;
// For editing the current address: that page first, then the sites visited most.
- (void)suggestionsForPage:(NSString *)url done:(void (^)(NSArray<TweakItem *> *items))done;
// The host to complete inline for `text`, if any (e.g. "git" -> "github.com").
- (NSString *)completionFor:(NSString *)text inItems:(NSArray<TweakItem *> *)items;
- (NSString *)searchURLFor:(NSString *)text;
@property (nonatomic, copy) NSString *activeTabID;
- (void)loadIconsFor:(NSArray<TweakItem *> *)items ready:(void (^)(void))ready;
- (NSImage *)faviconFor:(NSString *)url;  // saved artwork or a site initial for web URLs
@end

NSString *TweakShortcutString(NSMenuItem *item);
