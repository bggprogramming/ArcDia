#import "StdPatch/StdPatch.h"

extern DPPatch ArcAddressBar, ArcSidebar, ArcColors, ArcPageCard, ArcBar, ArcUndo;

@interface ArcTheme : NSObject
@property (nonatomic) BOOL dark, custom;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic, copy) NSArray<NSColor *> *colors;
@property (nonatomic, strong) NSColor *title, *subtitle, *accent, *fill, *wash, *selection;
+ (ArcTheme *)named:(NSString *)space dark:(BOOL)dark;
// Arc's sidebar greys: plain black in a light space and plain white in a dark one, at a fixed strength.
- (NSColor *)ink:(CGFloat)light dark:(CGFloat)dark;
@end

// The window's space switcher, its selected space's name, and that space's colors.
NSView *ArcSwitcher(NSWindow *window);
static inline BOOL ArcSidebarIn(NSWindow *window) { return ArcSidebar.on && ArcSwitcher(window); }
NSString *ArcSpaceName(NSWindow *window);
ArcTheme *ArcThemeFor(NSWindow *window);
BOOL ArcPerformMenuItem(NSString *title);
BOOL ArcPressShortcut(NSWindow *window, NSString *title);
void ArcShift(NSView *view, const void *key, BOOL on, NSRect (^ours)(NSRect dia));
// Hides a view with an empty mask. Dia sets alphaValue and hidden on its own views, which would bring them back.
void ArcHide(NSView *view, BOOL hide);
BOOL ArcIsHidden(NSView *view);
// Arc draws the selected row and favorite at half strength while the window is in the background.
BOOL ArcDim(NSWindow *window);
void ArcRestyleActive(void);
void ArcRestyleWindow(NSWindow *window);
void ArcRestyleAll(void);
void ArcInstallShared(void);
// Looks for closed tabs soon, for undo.
void ArcTabsChanged(void);
// Opens Arc's command bar; NO when that tweak is off or the window has no spaces.
NSImage *ArcMagnifier(void);
BOOL ArcShowBar(NSWindow *window, BOOL newTab);
BOOL ArcBarIsNewTab(NSWindow *window);
// The window's address pill, or nil when it isn't showing.
NSView *ArcPillIn(NSWindow *window);
// Row spacing in the tab list. The divider's height is added above New Tab.
extern const CGFloat ArcDividerHeight;
void ArcInstallList(void);
void ArcApplyList(void);
void ArcNoteNewTabHeader(NSView *header);
void ArcNoteNativeButton(NSView *button);
void ArcRefreshBlankRows(NSWindow *window, BOOL opened);
// Checks soon whether folders in this list opened or closed.
void ArcFoldersChanged(NSView *list);

// Arc's icon button, 32 points square, with its hover, press and background-window colors.
@interface ArcButton : NSView
@property (nonatomic) BOOL enabled;
@property (nonatomic) CGFloat nudge;  // how far the icon moves sideways while pressed
@property (copy) NSString *symbolName;
+ (instancetype)symbol:(NSString *)name size:(CGFloat)size tip:(NSString *)tip target:(id)target action:(SEL)action;
+ (instancetype)image:(NSImage *)image tip:(NSString *)tip target:(id)target action:(SEL)action;
- (void)showSymbol:(NSString *)name size:(CGFloat)size;
- (void)turn:(BOOL)open;  // the plus leans over while its menu is open
- (void)restyle;
@end

typedef enum { ArcFolderClosed = 0, ArcFolderOpen, ArcFolderPeekedOpen, ArcFolderPeekedClosed } ArcFolderState;

@interface ArcFolderIcon : NSView
- (void)showGlyph:(NSImage *)glyph theme:(ArcTheme *)theme state:(ArcFolderState)state animated:(BOOL)animated;
@end

// A rounded fill that shows while the mouse is over it. Clicks go through.
@interface ArcRowWash : NSView
@property (nonatomic, strong) NSColor *color;
@property (nonatomic) CGFloat radius;
@property (nonatomic) BOOL hovering, forced;
@property (nonatomic, copy) void (^changed)(void);
@end
