// A compact shelf on hover and a scrollable Library on click. Both live
// inside the browser window so hovering never takes keyboard focus.
#import "Library.h"
#import "Sources.h"
#import <Quartz/Quartz.h>

static NSString *const ArcHideShots = @"ArcLookHideScreenshots";
static NSHashTable *ArcLibraryButtons;

@interface ArcLibraryButton : ArcButton
@property (strong) NSView *shelf;
@property (strong) NSScrollView *scroll;
@property (strong) CALayer *badge;
@property (strong) CAShapeLayer *ring;
@property (strong) id monitor;
@property (strong) QLPreviewView *preview;
@property (strong) ArcLibraryEntry *selected;
@property BOOL connected, expanded, dragging, menuOpen;
@property NSInteger filter;
- (void)dismiss;
- (void)update;
- (void)showPreview:(ArcLibraryEntry *)entry;
- (void)leave;
- (void)downloads;
@end

BOOL ArcHasLibrary(NSWindow *window) {
    if (!ArcSidebar.on || !ArcSwitcher(window)) return NO;
    for (ArcLibraryButton *button in ArcLibraryButtons) if (button.window == window) return YES;
    return NO;
}

// Keep the old switch for people who explicitly enabled it. A new
// installation does not scan screenshot folders or query Spotlight.
BOOL ArcShowsShots(void) {
    id hidden = [NSUserDefaults.standardUserDefaults objectForKey:ArcHideShots];
    return [hidden isKindOfClass:NSNumber.class] && ![hidden boolValue];
}
static void ArcReveal(NSURL *url) { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]]; }
static void ArcCopy(id<NSPasteboardWriting> object) {
    if (!object) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard writeObjects:@[object]];
}

@interface ArcLibraryTile : NSView <NSDraggingSource>
@property (weak) ArcLibraryButton *owner;
@property (strong) ArcLibraryEntry *entry;
@property (strong) NSImageView *icon;
@property NSPoint start;
@property BOOL dragged;
@end

@implementation ArcLibraryTile
- (instancetype)initWithFrame:(NSRect)frame entry:(ArcLibraryEntry *)item owner:(ArcLibraryButton *)owner {
    if (!(self = [super initWithFrame:frame])) return nil;
    _entry = item;
    _owner = owner;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    NSString *title = item.url.lastPathComponent;
    if (item.progress) title = item.progress.doubleValue < 0 ? @"Downloading…" : [NSString stringWithFormat:@"%.0f%%", item.progress.doubleValue * 100];
    self.accessibilityLabel = self.toolTip = title;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 9;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    BOOL caption = owner.expanded || item.progress;
    NSRect image = NSInsetRect(self.bounds, 5, 5);
    if (caption) {
        NSTextField *label = [NSTextField labelWithString:title];
        label.font = [NSFont systemFontOfSize:10 weight:NSFontWeightMedium];
        label.alignment = NSTextAlignmentCenter;
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
        label.frame = NSMakeRect(3, 4, NSWidth(frame) - 6, 14);
        [self addSubview:label];
        image.origin.y += 16;
        image.size.height -= 16;
    }
    _icon = [[NSImageView alloc] initWithFrame:image];
    _icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    _icon.wantsLayer = YES;
    _icon.layer.cornerRadius = 5;
    _icon.layer.masksToBounds = YES;
    [self addSubview:_icon];
    __weak NSImageView *icon = _icon;
    [item thumbnail:^(NSImage *image) { icon.image = image; }];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    return self;
}
- (NSView *)hitTest:(NSPoint)p { return [super hitTest:p] ? self : nil; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseEntered:(NSEvent *)event { self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.09].CGColor; }
- (void)mouseExited:(NSEvent *)event { self.layer.backgroundColor = nil; }
- (void)mouseDown:(NSEvent *)event { self.start = event.locationInWindow; self.dragged = NO; }
- (BOOL)accessibilityPerformPress { [self.owner showPreview:self.entry]; return YES; }
- (void)mouseUp:(NSEvent *)event {
    if (self.dragged || !NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) return;
    if (event.modifierFlags & NSEventModifierFlagCommand && !self.entry.progress) ArcReveal(self.entry.url);
    else [self accessibilityPerformPress];
}
- (void)mouseDragged:(NSEvent *)event {
    if (self.entry.progress || self.dragged || hypot(event.locationInWindow.x - self.start.x, event.locationInWindow.y - self.start.y) < 3) return;
    self.dragged = self.owner.dragging = YES;
    NSDraggingItem *drag = [[NSDraggingItem alloc] initWithPasteboardWriter:self.entry.url];
    [drag setDraggingFrame:self.icon.frame contents:self.icon.image ?: [NSWorkspace.sharedWorkspace iconForFile:self.entry.url.path]];
    [self beginDraggingSessionWithItems:@[drag] event:event source:self];
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context { return NSDragOperationCopy; }
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)p operation:(NSDragOperation)op {
    self.owner.dragging = NO;
    if (op) [self.owner dismiss]; else [self.owner leave];
}
- (void)rightMouseDown:(NSEvent *)event {
    if (self.entry.progress) { [self.owner downloads]; return; }
    NSURL *url = self.entry.url;
    NSMenu *menu = [NSMenu new];
    [menu addItem:DPMenuItem(@"Quick Look", ^{ [self accessibilityPerformPress]; })];
    [menu addItem:DPMenuItem(@"Open", ^{ [NSWorkspace.sharedWorkspace openURL:url]; })];
    [menu addItem:DPMenuItem(@"Show in Finder", ^{ ArcReveal(url); })];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:DPMenuItem(@"Copy File", ^{ ArcCopy(url); })];
    if (!self.entry.download) [menu addItem:DPMenuItem(@"Copy Image", ^{ ArcCopy([[NSImage alloc] initWithContentsOfURL:url]); })];
    [menu addItem:DPMenuItem(@"Share…", ^{
        [[[NSSharingServicePicker alloc] initWithItems:@[url]] showRelativeToRect:self.bounds ofView:self preferredEdge:NSMaxYEdge];
    })];
    self.owner.menuOpen = YES;
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
    self.owner.menuOpen = NO;
    [self.owner leave];
}
@end

@interface ArcLibraryGrid : NSView
@end
@implementation ArcLibraryGrid
- (BOOL)isFlipped { return YES; }
@end

static NSButton *ArcLibraryAction(NSString *name, NSString *tip, id target, SEL action, CGFloat x, CGFloat y) {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:name accessibilityDescription:tip] target:target action:action];
    button.bordered = NO;
    button.toolTip = tip;
    button.frame = NSMakeRect(x, y, 24, 24);
    return button;
}

@implementation ArcLibraryButton
- (void)viewDidMoveToWindow {
    self.connected = NO;
    [super viewDidMoveToWindow];
    [self dismiss];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (!self.window) return;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(filesChanged:) name:ArcLibraryChanged object:nil];
    for (NSString *name in @[NSWindowWillCloseNotification, NSWindowDidResizeNotification, NSWindowDidResignMainNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowChanged:) name:name object:self.window];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowChanged:) name:NSApplicationDidResignActiveNotification object:nil];
    [self connect];
}
// Dia can attach the footer before it registers the space switcher.
- (void)restyle {
    [super restyle];
    if (!self.connected && self.window) [self connect];
}
- (void)connect {
    if (self.connected || !ArcHasLibrary(self.window)) return;
    self.connected = YES;
    [ArcLibraryFiles.shared refresh];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.window) return;
        for (NSView *header in DPFindAllViews(DPDiaSidebarHeader))
            if (header.window == self.window) header.needsLayout = YES;
    });
    [self updateProgress];
}
- (void)windowChanged:(NSNotification *)note { if (!self.dragging) [self dismiss]; }
- (void)dealloc { if (_monitor) [NSEvent removeMonitor:_monitor]; }
- (void)clearBadge {
    [self.badge removeFromSuperlayer];
    self.badge = nil;
}
- (void)updateProgress {
    [self.ring removeFromSuperlayer];
    self.ring = nil;
    for (ArcLibraryEntry *item in ArcLibraryFiles.shared.items) if (item.progress) {
        CAShapeLayer *ring = [CAShapeLayer layer];
        CGPathRef path = CGPathCreateWithEllipseInRect(CGRectMake(2, 2, 28, 28), NULL);
        ring.path = path;
        CGPathRelease(path);
        ring.lineWidth = 2;
        ring.lineCap = kCALineCapRound;
        ring.strokeColor = NSColor.controlAccentColor.CGColor;
        ring.fillColor = nil;
        ring.strokeEnd = item.progress.doubleValue < 0 ? 0.35 : MAX(0.04, item.progress.doubleValue);
        [self.layer addSublayer:ring];
        self.ring = ring;
        break;
    }
}
- (void)filesChanged:(NSNotification *)note {
    if (!ArcHasLibrary(self.window)) return;
    [self clearBadge];
    [self updateProgress];
    if (self.shelf) {
        if (!self.dragging && !self.menuOpen && !self.preview) [self update];
        return;
    }
    ArcLibraryEntry *entry = note.userInfo[@"new"];
    if (!entry || (!entry.download && !ArcShowsShots()) || [NSUserDefaults.standardUserDefaults boolForKey:@"ArcLookClickOnly"]) return;
    CALayer *badge = self.badge = [CALayer layer];
    [entry thumbnail:^(NSImage *image) {
        if (!image || self.badge != badge || self.shelf || !self.window) return;
        badge.frame = CGRectMake(10, 10, 22, 20);
        badge.backgroundColor = NSColor.windowBackgroundColor.CGColor;
        badge.borderColor = NSColor.whiteColor.CGColor;
        badge.borderWidth = 1;
        badge.contents = [image layerContentsForContentsScale:self.window.backingScaleFactor];
        badge.contentsGravity = kCAGravityResizeAspect;
        badge.cornerRadius = 3;
        badge.masksToBounds = YES;
        badge.transform = CATransform3DMakeRotation(-0.14, 0, 0, 1);
        [self.layer addSublayer:badge];
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
            spring.fromValue = @0.3;
            spring.toValue = @1;
            spring.damping = 14;
            spring.duration = spring.settlingDuration;
            [badge addAnimation:spring forKey:@"arrival"];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (self.badge == badge) [self clearBadge];
        });
    }];
}
- (void)dismiss {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    if (self.monitor) [NSEvent removeMonitor:self.monitor];
    self.monitor = nil;
    [self.preview close];
    self.preview = nil;
    self.selected = nil;
    [self.shelf removeFromSuperview];
    self.scroll = nil;
    self.shelf = nil;
    self.expanded = NO;
}
- (BOOL)inside:(NSView *)view {
    return view && NSPointInRect([view convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], view.visibleRect);
}
- (void)leave {
    if (self.expanded || self.dragging || self.menuOpen || !self.shelf) return;
    if (![self inside:self] && ![self inside:self.shelf]) [self dismiss];
}
- (void)mouseEntered:(NSEvent *)event {
    if (event.trackingArea.userInfo[@"shelf"]) return;
    [super mouseEntered:event];
    [self performSelector:@selector(hover) withObject:nil afterDelay:0.14];
}
- (void)mouseExited:(NSEvent *)event {
    if (!event.trackingArea.userInfo[@"shelf"]) [super mouseExited:event];
    [self performSelector:@selector(leave) withObject:nil afterDelay:0.24];
}
- (void)hover {
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"ArcLookClickOnly"]) return;
    if (!self.shelf && !self.menuOpen && [self inside:self] && NSApp.active && ArcHasLibrary(self.window)) [self show:NO];
}
- (void)send {
    if (!ArcHasLibrary(self.window)) return;
    if (self.expanded) [self dismiss]; else [self show:YES];
}
- (void)downloads {
    [self dismiss];
    TweakOpenInNewTab(self.window, @"chrome://downloads/");
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    if (!ArcHasLibrary(self.window)) return nil;
    [self dismiss];
    NSMenu *menu = [NSMenu new];
    [menu addItem:DPMenuItem(@"Downloads", ^{ [self downloads]; })];
    [menu addItem:DPMenuItem(@"Show History…", ^{ ArcPerformMenuItem(@"Show History…"); })];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *toggle = DPMenuItem(@"Show Screenshots", ^{
        [NSUserDefaults.standardUserDefaults setBool:ArcShowsShots() forKey:ArcHideShots];
        for (ArcLibraryButton *b in ArcLibraryButtons) { [b clearBadge]; [b dismiss]; }
        [ArcLibraryFiles.shared stop];
        [ArcLibraryFiles.shared refresh];
    });
    toggle.state = ArcShowsShots() ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:toggle];
    NSMenuItem *hover = DPMenuItem(@"Preview Files on Hover", ^{
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        [prefs setBool:![prefs boolForKey:@"ArcLookClickOnly"] forKey:@"ArcLookClickOnly"];
        for (ArcLibraryButton *b in ArcLibraryButtons) { [b clearBadge]; [b dismiss]; }
    });
    hover.state = [NSUserDefaults.standardUserDefaults boolForKey:@"ArcLookClickOnly"] ? NSControlStateValueOff : NSControlStateValueOn;
    [menu addItem:hover];
    return menu;
}
- (void)show:(BOOL)expanded {
    [self dismiss];
    [self clearBadge];
    self.expanded = expanded;
    self.filter = 0;
    [ArcLibraryFiles.shared refresh];
    NSVisualEffectView *shelf = [NSVisualEffectView new];
    shelf.material = NSVisualEffectMaterialPopover;
    shelf.state = NSVisualEffectStateActive;
    shelf.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    shelf.wantsLayer = YES;
    shelf.layer.cornerCurve = kCACornerCurveContinuous;
    shelf.layer.cornerRadius = 14;
    shelf.layer.masksToBounds = YES;
    shelf.layer.borderWidth = 0.5;
    shelf.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.18].CGColor;
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = 14;
    shadow.shadowOffset = NSMakeSize(0,-4);
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.25];
    shelf.shadow = shadow;
    [shelf addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:@{@"shelf":@YES}]];
    self.shelf = shelf;
    [self.window.contentView addSubview:shelf positioned:NSWindowAbove relativeTo:nil];
    [self update];
    __weak ArcLibraryButton *weak = self;
    self.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        ArcLibraryButton *button = weak;
        if (!button || button.menuOpen || button.dragging) return event;
        if (event.type == NSEventTypeKeyDown) {
            BOOL escape = event.keyCode == 53;
            if (escape && button.preview) [button back]; else [button dismiss];
            return escape ? nil : event;
        }
        if (event.window != button.window || (![button inside:button] && ![button inside:button.shelf])) [button dismiss];
        return event;
    }];
}
- (void)position:(NSSize)size {
    NSView *host = self.window.contentView;
    NSRect anchor = [self convertRect:self.bounds toView:host];
    CGFloat x = MAX(6, MIN(NSMinX(anchor), NSWidth(host.bounds) - size.width - 6));
    CGFloat y = host.flipped ? NSMinY(anchor) - size.height - 5 : NSMaxY(anchor) + 5;
    self.shelf.frame = NSMakeRect(x, MAX(6, MIN(y, NSHeight(host.bounds) - size.height - 6)), size.width, size.height);
    self.shelf.subviews = @[];
}
- (void)filterChanged:(NSSegmentedControl *)control {
    self.filter = control.selectedSegment;
    self.scroll = nil;
    [self update];
}
- (void)update {
    if (!self.shelf) return;
    NSMutableArray *items = [NSMutableArray new];
    for (ArcLibraryEntry *entry in ArcLibraryFiles.shared.items) {
        if (entry.download ? self.filter == 2 : (!ArcShowsShots() || self.filter == 1)) continue;
        [items addObject:entry];
    }
    NSSize room = self.window.contentView.bounds.size;
    BOOL full = self.expanded;
    NSInteger cols = MAX(1, MIN(full ? 3 : 5, floor((room.width - 32) / (full ? 100 : 64))));
    if (!full) cols = MIN(cols, MAX(3, (NSInteger)items.count));
    NSInteger count = MIN(full ? 48 : cols, (NSInteger)items.count);
    CGFloat pitch = full ? 100 : 64, row = full ? 90 : 62, top = full ? 44 : 8;
    CGFloat width = MIN(room.width - 12, MAX(full ? 274 : 180, cols * pitch + 16));
    CGFloat listHeight = MAX(1, (count + cols - 1) / cols) * row;
    CGFloat visible = MIN(room.height - top - 72, full ? MIN(listHeight, 4 * row) : row);
    if (visible < 32 || width < 120) { [self dismiss]; return; }
    CGFloat height = top + visible + 8;
    CGFloat offset = self.scroll.contentView.bounds.origin.y;
    [self position:NSMakeSize(width, height)];
    if (full) {
        NSArray *labels = ArcShowsShots() ? @[@"All", @"Downloads", @"Screenshots"] : @[@"Downloads"];
        NSSegmentedControl *tabs = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(filterChanged:)];
        tabs.controlSize = NSControlSizeSmall;
        tabs.selectedSegment = self.filter;
        tabs.frame = NSMakeRect(10, height - 34, width - 76, 24);
        [self.shelf addSubview:tabs];
        [self.shelf addSubview:ArcLibraryAction(@"arrow.down.circle", @"Manage Downloads", self, @selector(downloads), width-62, height-34)];
        [self.shelf addSubview:ArcLibraryAction(@"xmark", @"Close", self, @selector(dismiss), width-34, height-34)];
    }
    if (!count) {
        NSTextField *empty = [NSTextField labelWithString:!ArcLibraryFiles.shared.items ? @"Loading…" : self.filter == 2 ? @"No screenshots" : self.filter == 1 ? @"No downloads" : @"No recent files"];
        empty.textColor = NSColor.secondaryLabelColor;
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(8, visible / 2, width - 16, 18);
        [self.shelf addSubview:empty];
        return;
    }
    NSScrollView *scroll = self.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(8, 8, width-16, visible)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = full && listHeight > visible;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    [self.shelf addSubview:scroll];
    CGFloat column = scroll.contentSize.width / cols;
    ArcLibraryGrid *grid = [[ArcLibraryGrid alloc] initWithFrame:NSMakeRect(0, 0, scroll.contentSize.width, listHeight)];
    scroll.documentView = grid;
    for (NSInteger i = 0; i < count; ++i) {
        NSRect frame = NSMakeRect((i % cols) * column, (i / cols) * row, column, row);
        [grid addSubview:[[ArcLibraryTile alloc] initWithFrame:frame entry:items[i] owner:self]];
    }
    [grid scrollPoint:NSMakePoint(0, MAX(0, MIN(offset, listHeight - visible)))];
}
- (void)back {
    [self.preview close];
    self.preview = nil;
    self.selected = nil;
    [self update];
}
- (void)openFile { [NSWorkspace.sharedWorkspace openURL:self.selected.url]; }
- (void)revealFile { ArcReveal(self.selected.url); }
- (void)showPreview:(ArcLibraryEntry *)entry {
    if (entry.progress) { [self downloads]; return; }
    // Load Quick Look only in response to a click.
    if (!NSClassFromString(@"QLPreviewView"))
        [[NSBundle bundleWithPath:@"/System/Library/Frameworks/Quartz.framework/Frameworks/QuickLookUI.framework"] load];
    NSSize room = self.window.contentView.bounds.size;
    CGFloat w = MIN(540, room.width - 24), h = MIN(400, room.height - 80);
    QLPreviewView *preview = [[NSClassFromString(@"QLPreviewView") alloc] initWithFrame:NSMakeRect(8, 8, w-16, MAX(1, h-52))];
    if (!preview || h < 100) { ArcReveal(entry.url); return; }
    self.expanded = YES;
    self.preview = preview;
    self.selected = entry;
    [self position:NSMakeSize(w, h)];
    [self.shelf addSubview:preview];
    preview.previewItem = entry.url;
    NSTextField *name = [NSTextField labelWithString:entry.url.lastPathComponent];
    name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    name.frame = NSMakeRect(39, h-30, w-138, 18);
    [self.shelf addSubview:name];
    [self.shelf addSubview:ArcLibraryAction(@"chevron.left", @"Back", self, @selector(back), 8, h-34)];
    [self.shelf addSubview:ArcLibraryAction(@"folder", @"Show in Finder", self, @selector(revealFile), w-90, h-34)];
    [self.shelf addSubview:ArcLibraryAction(@"arrow.up.right.square", @"Open", self, @selector(openFile), w-62, h-34)];
    [self.shelf addSubview:ArcLibraryAction(@"xmark", @"Close", self, @selector(dismiss), w-34, h-34)];
}
@end

ArcButton *ArcMakeLibraryButton(NSImage *image) {
    if (!ArcLibraryButtons) ArcLibraryButtons = [NSHashTable weakObjectsHashTable];
    ArcLibraryButton *button = [ArcLibraryButton image:image tip:@"Library" target:nil action:NULL];
    button.toolTip = nil;
    [ArcLibraryButtons addObject:button];
    return button;
}

// A new file gets a badge on the Library instead of opening Dia's second
// download list over the page. Leave all other popovers and windows alone.
static void ArcDownloadPopover(NSPopover *self, SEL _cmd, NSRect rect, NSView *anchor, NSRectEdge edge) {
    if (ArcSidebar.on && DPIsKind(self.contentViewController, DPDiaDownloadsMenu) && ArcHasLibrary(anchor.window)) {
        [ArcLibraryFiles.shared refresh];
        return;
    }
    DPCallOriginal(ArcDownloadPopover, self, rect, anchor, edge);
}

void ArcInstallLibrary(void) {
    DPHookClass(NSPopover.class, @selector(showRelativeToRect:ofView:preferredEdge:), (IMP)ArcDownloadPopover);
}
