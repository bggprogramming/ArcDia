// The address pill and Back/Forward/Reload in the sidebar, where Arc has them.
// The idea and the container layout follow DayPatch (github.com/ejthbit/daypatch, MIT License).
#import "Library.h"
#import "Sources.h"

static const CGFloat ArcPillTop = 46, ArcPillHeight = 36, ArcBodyTop = 90, ArcInset = 8;
static char ArcBarKey, ArcNavKey, ArcBodyKey, ArcPlaceKey, ArcPlacedKey, ArcToggleKey;
void ArcRestyleTiles(void);
static NSHashTable<NSView *> *ArcContainers;

// Peek owns a separate toolbar. Its controls must stay on the card, and
// the sidebar should keep driving the page underneath it.
static BOOL ArcInPeek(NSView *view) {
    const char *host = DPPeekHostViewName();
    for (; view; view = view.superview) if (DPIsKind(view, host)) return YES;
    return NO;
}

static void ArcToolbar_setInPlace(id self, SEL _cmd, BOOL keep) {
    if (!keep && ArcAddressBar.on) {
        NSView *pane = DPValueForKey(self, @"pane");
        if (ArcInPeek(pane)) {
            DPPatch *hide = DPPatchNamed(@"hidePeekURLBar");
            keep = !hide || !hide->on;
        } else if (pane.window && !ArcSwitcher(pane.window)) {
            // Hide Toolbar applies globally. Incognito needs the native
            // address field because it has no ArcLook command bar.
            keep = YES;
        }
    }
    DPCallOriginal(ArcToolbar_setInPlace, self, keep);
}

static NSView *ArcPageToolbar(NSWindow *window) {
    return DPFindView(window.contentView, ^BOOL(NSView *view) {
        return DPIsKind(view, DPDiaToolbar) && !view.hiddenOrHasHiddenAncestor && !ArcInPeek(view);
    });
}

static NSControl *ArcToolbarControl(NSView *bar, NSString *labelStart) {
    return (NSControl *)DPFindView(bar, ^BOOL(NSView *view) {
        return [view isKindOfClass:NSControl.class] && [view.accessibilityLabel hasPrefix:labelStart];
    });
}

@interface ArcAddressPill : NSView
@property (strong) NSTextField *label;
@property (strong) NSImageView *search;
@property (strong) ArcButton *linkButton;
@property (copy) NSString *url;
@property (nonatomic) BOOL hovering;
@end

@implementation ArcAddressPill
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 12;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont systemFontOfSize:13];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_label];
    _search = [NSImageView imageViewWithImage:ArcMagnifier()];
    _search.frame = NSMakeRect(11, 11, 14, 14);
    [self addSubview:_search];
    _linkButton = [ArcButton symbol:@"link" size:12 tip:@"Copy URL" target:self action:@selector(copyURL:)];
    _linkButton.symbolName = @"link";
    _linkButton.hidden = YES;
    [self addSubview:_linkButton];
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    self.accessibilityLabel = @"Address";
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)layout {
    [super layout];
    CGFloat right = self.linkButton.hidden ? 12 : 36;
    CGFloat left = self.search.hidden ? 11 : 32;
    self.label.frame = NSMakeRect(left, (NSHeight(self.bounds) - 17) / 2 + 0.5, MAX(0, NSWidth(self.bounds) - left - right), 17);
    self.linkButton.frame = NSMakeRect(NSWidth(self.bounds) - 33, (NSHeight(self.bounds) - 24) / 2, 24, 24);
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; }
- (void)setHovering:(BOOL)hovering {
    _hovering = hovering;
    self.linkButton.hidden = !hovering || ArcIsBlankURL(self.url);
    self.needsLayout = YES;
    [self restyle];
}
- (void)restyle {
    ArcTheme *theme = ArcThemeFor(self.window);
    DPWithoutAnimation(^{
        self.layer.backgroundColor = [theme.wash colorWithAlphaComponent:theme.wash.alphaComponent * (!self.hovering ? 1 : theme.dark ? 1.5 : 2)].CGColor;
    });
    self.search.contentTintColor = [theme ink:0.4 dark:0.4];
    self.label.textColor = !ArcIsBlankURL(self.url) ? [theme ink:0.6 dark:0.6] : [theme ink:0.3 dark:0.3];
    [self.linkButton restyle];
}
- (void)refresh {
    NSString *url = ArcDisplayedURL(self.window), *text = url ?: @"";
    if (self.label.stringValue.length && (url == self.url || [url isEqualToString:self.url])) return;
    self.url = url;
    ArcAddressChanged(self.window, url);
    NSString *host = url.length ? [NSURL URLWithString:url].host : nil;
    if (host.length) text = [host hasPrefix:@"www."] ? [host substringFromIndex:4] : host;
    BOOL blank = ArcIsBlankURL(url);
    self.search.hidden = !blank;
    self.label.font = [NSFont systemFontOfSize:13 weight:blank ? NSFontWeightMedium : NSFontWeightRegular];
    self.label.stringValue = blank ? @"Search or Enter URL…" : text;
    self.accessibilityValue = self.label.stringValue;
    [self setHovering:_hovering];
}
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self accessibilityPerformPress];
}
- (BOOL)accessibilityPerformPress {
    return ArcPressShortcut(self.window, @"Open Command Bar");
}
- (void)copyURL:(id)sender {
    if (!self.url.length) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:self.url forType:NSPasteboardTypeString];
    [self.linkButton showSymbol:@"checkmark" size:12];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [self.linkButton showSymbol:@"link" size:12];
    });
}
@end

@interface ArcNavButtons : NSView
@end

static NSString *const ArcNavLabels[] = {@"Go back", @"Go forward", @"Reload"};

@implementation ArcNavButtons
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    NSArray *symbols = @[ @"arrow.left", @"arrow.right", @"arrow.clockwise" ], *tips = @[ @"Back", @"Forward", @"Reload" ];
    for (NSUInteger i = 0; i < 3; i++) {
        ArcButton *button = [ArcButton symbol:symbols[i] size:16 tip:tips[i] target:self action:@selector(press:)];
        button.nudge = i == 0 ? -3 : i == 1 ? 3 : 0;
        button.symbolName = symbols[i];
        button.frame = NSMakeRect(i * 34, 0, 32, 32);
        [self addSubview:button];
    }
    return self;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)loading {
    id tab = TweakActiveTabForWindow(self.window);
    for (NSString *key in @[ @"loading", @"isLoading" ])
        if ([tab respondsToSelector:NSSelectorFromString(key)]) return [DPValueForKey(tab, key) boolValue];
    return NO;
}
- (void)press:(ArcButton *)button {
    NSUInteger tag = [self.subviews indexOfObject:button];
    if (tag > 2) return;
    NSView *bar = ArcPageToolbar(self.window);
    if (tag == 2 && [button.symbolName isEqualToString:@"xmark"]) {
        NSControl *stop = ArcToolbarControl(bar, @"Stop");
        if (![stop accessibilityPerformPress]) ArcPerformMenuItem(@"Stop");
        [self follow];
        return;
    }
    NSControl *control = ArcToolbarControl(bar, ArcNavLabels[tag]);
    if (control.target && control.action) [control performClick:nil];
    else if (![control accessibilityPerformPress] && tag == 2) ArcPerformMenuItem(@"Refresh");
    [self follow];
}
// Pages load and buttons turn on or off just after a press.
- (void)follow {
    for (NSNumber *delay in @[ @0.1, @0.4, @0.8, @1.3 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self restyle]; });
}
- (void)restyle {
    NSView *bar = ArcPageToolbar(self.window);
    NSUInteger tag = 0;
    for (ArcButton *button in self.subviews) {
        NSControl *control = ArcToolbarControl(bar, ArcNavLabels[tag]);
        button.enabled = !control || control.enabled;
        if (tag == 2) {
            BOOL loading = ArcToolbarControl(bar, @"Stop") != nil || (!control && self.loading);
            [button showSymbol:loading ? @"xmark" : @"arrow.clockwise" size:16];
            button.toolTip = button.accessibilityLabel = loading ? @"Stop" : @"Reload";
        }
        [button restyle];
        tag++;
    }
}
@end

static const CGFloat ArcButtonsMiddle = 24;

// Dia's auto layout puts these views back after every pass, so the place is corrected as the frame is set.
static void ArcPlaced_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSRect (^place)(NSRect) = DPGet(self, &ArcPlaceKey);
    if (place) {
        NSArray *values = DPGet(self, &ArcPlacedKey);
        NSRect dia = values && NSEqualRects(frame, [values[1] rectValue]) ? [values[0] rectValue] : frame;
        frame = place(dia);
        DPSet(self, &ArcPlacedKey, (@[ [NSValue valueWithRect:dia], [NSValue valueWithRect:frame] ]));
    }
    DPCallOriginal(ArcPlaced_setFrame, self, frame);
}

static void ArcPlace(NSView *view, BOOL on, NSRect (^place)(NSRect dia)) {
    if (!view) return;
    NSArray *values = DPGet(view, &ArcPlacedKey);
    if (!on) {
        if (!values) return;
        DPSet(view, &ArcPlaceKey, nil);
        DPSet(view, &ArcPlacedKey, nil);
        view.frame = [values[0] rectValue];
        return;
    }
    static NSMutableSet *hooked;
    if (!hooked) hooked = [NSMutableSet set];
    if (![hooked containsObject:view.class]) {
        [hooked addObject:view.class];
        DPHookClass(view.class, @selector(setFrame:), (IMP)ArcPlaced_setFrame);
    }
    DPSet(view, &ArcPlaceKey, [place copy]);
    NSRect target = place(values ? [values[0] rectValue] : view.frame);
    if (!NSEqualRects(view.frame, target)) view.frame = values ? [values[0] rectValue] : view.frame;
}

// macOS draws the window buttons 14 points wide for Dia and 12 for Arc.
static void ArcScaleLights(NSView *lights) {
    BOOL on = ArcAddressBar.on && ArcSwitcher(lights.window);
    for (NSNumber *type in @[ @(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton) ]) {
        NSButton *button = [lights.window standardWindowButton:type.unsignedIntegerValue];
        CALayer *layer = button.layer;
        if (!layer || ![button isDescendantOf:lights]) continue;
        CGFloat width = NSWidth(button.bounds), scale = on && width > 12.5 ? 12 / width : 1;
        CATransform3D shrink = CATransform3DMakeScale(scale, scale, 1);
        shrink.m41 = (0.5 - layer.anchorPoint.x) * width * (1 - scale);
        shrink.m42 = (0.5 - layer.anchorPoint.y) * NSHeight(button.bounds) * (1 - scale);
        if (!CATransform3DEqualToTransform(layer.sublayerTransform, shrink)) DPWithoutAnimation(^{ layer.sublayerTransform = shrink; });
    }
}

static void ArcLights_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcLights_layout, self);
    if (ArcSwitcher(self.window)) ArcScaleLights(self);
}

@interface ArcTogglePress : NSObject
@end
@implementation ArcTogglePress
- (void)toggle:(ArcButton *)button {
    NSView *dia = button.superview;
    if ([dia isKindOfClass:NSControl.class] && ((NSControl *)dia).action) [(NSControl *)dia performClick:nil];
    else if (![dia accessibilityPerformPress]) ArcPerformMenuItem(@"Toggle Sidebar");
}
@end

// The window buttons and the sidebar button, at Arc's height, size and spacing.
static void ArcLayoutButtons(NSView *header) {
    BOOL on = ArcAddressBar.on && ArcSwitcher(header.window);
    NSView *lights = DPFindView(header, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTrafficLights); });
    NSStackView *row = (NSStackView *)lights.superview;
    if (!row || row == header || ![row isKindOfClass:NSStackView.class] || (!on && !DPGet(row, &ArcPlacedKey))) return;
    __weak NSView *weakHeader = header, *weakLights = lights;
    ArcPlace(row, on, ^NSRect(NSRect dia) {
        NSView *bar = weakHeader;
        if (!bar) return dia;
        CGFloat middle = bar.flipped ? ArcButtonsMiddle : NSHeight(bar.bounds) - ArcButtonsMiddle;
        return NSMakeRect(13, middle - NSHeight(dia) / 2, NSWidth(dia), NSHeight(dia));
    });
    ArcScaleLights(lights);
    NSView *toggle = DPFindView(row, ^BOOL(NSView *view) { return DPHasLabel(view, @"Toggle sidebar"); });
    ArcPlace(toggle.superview == row ? toggle : nil, on, ^NSRect(NSRect dia) {
        NSView *before = weakLights;
        // With the window buttons gone (full screen) Dia's own place is right.
        if (!before || before.hidden || !before.superview || NSMinX(dia) < NSWidth(before.frame)) return dia;
        return NSMakeRect(NSMaxX(before.frame) + 3.5, NSMinY(dia), NSWidth(dia), NSHeight(dia));
    });
    // Arc's button goes over Dia's, whose own picture and hover are hidden.
    ArcButton *ours = DPGet(toggle, &ArcToggleKey);
    if (!toggle || (!on && !ours)) return;
    for (NSView *sub in toggle.subviews) if (sub != ours) ArcHide(sub, on);
    if (!on) {
        [ours removeFromSuperview];
        DPSet(toggle, &ArcToggleKey, nil);
        return;
    }
    if (!ours) {
        static ArcTogglePress *press;
        if (!press) press = [ArcTogglePress new];
        DPSet(toggle, &ArcToggleKey, ours = [ArcButton symbol:@"sidebar.left" size:16 tip:@"Toggle Sidebar" target:press action:@selector(toggle:)]);
    }
    if (ours.superview != toggle) [toggle addSubview:ours];
    ours.frame = NSMakeRect((NSWidth(toggle.bounds) - 32) / 2, (NSHeight(toggle.bounds) - 32) / 2, 32, 32);
    [ours restyle];
}

// Keep the native slot usable until there is a Library in this window.
// Alpha also removes the native click target without collapsing the stack.
static CGFloat ArcNavigationRight(NSView *header, BOOL library) {
    static char savedAlpha;
    __block CGFloat right = NSWidth(header.bounds) - 6;
    DPFindView(header, ^BOOL(NSView *v) {
        NSNumber *saved = DPGet(v, &savedAlpha);
        if (saved && !library) {
            v.alphaValue = saved.doubleValue;
            DPSet(v, &savedAlpha, nil);
        }
        if (v == header || v.hiddenOrHasHiddenAncestor || NSWidth(v.bounds) <= 0 ||
            [v isKindOfClass:ArcButton.class] || [v isKindOfClass:ArcNavButtons.class]) return NO;
        BOOL named = DPIsKind(v, DPDiaDownloadsButton) || DPHasLabel(v, @"Downloads");
        // Dia also wraps the indicator in an unlabelled trailing control.
        if (!named && (NSWidth(v.bounds) > 40 || NSWidth(v.bounds) < 24 || v.accessibilityLabel.length ||
            (![v isKindOfClass:NSControl.class] && ![v.accessibilityRole isEqual:NSAccessibilityButtonRole]))) return NO;
        NSRect slot = [v convertRect:v.bounds toView:header];
        if (!named && (NSMaxX(slot) < NSWidth(header.bounds) - 12 || NSMinX(slot) <= 112)) return NO;
        if (library) {
            if (!saved) DPSet(v, &savedAlpha, @(v.alphaValue));
            if (v.alphaValue != 0) v.alphaValue = 0;
        } else if (NSIntersectsRect(slot, header.bounds)) right = MIN(right, NSMinX(slot) - 2);
        return NO;
    });
    return right;
}

static void ArcLayoutNavigation(NSView *header) {
    ArcNavButtons *nav = DPGet(header, &ArcNavKey);
    CGFloat right = ArcNavigationRight(header, ArcHasLibrary(header.window));
    if (!nav) return;
    // The corner header's sidebar toggle ends at x=111. On narrow
    // sidebars tighten the spacing before dropping Forward, then Back.
    CGFloat room = MAX(0, right - 113);
    NSInteger count = MIN(3, (NSInteger)(room / 24));
    CGFloat side = count ? MIN(32, floor(room / count)) : 0;
    CGFloat gap = room >= 100 ? 2 : 0;
    CGFloat width = count * side + MAX(0, count - 1) * gap;
    if (nav.hidden != (count == 0)) nav.hidden = count == 0;
    NSRect frame = NSMakeRect(right - width, ArcButtonsMiddle - 16, width, 32);
    if (!NSEqualRects(nav.frame, frame)) nav.frame = frame;
    NSUInteger i = 0, shown = 0;
    const NSInteger minimum[] = { 2, 3, 1 }; // Back, Forward, Reload
    for (ArcButton *button in nav.subviews) {
        BOOL hidden = count < minimum[i];
        if (button.hidden != hidden) button.hidden = hidden;
        if (!hidden) {
            NSRect target = NSMakeRect(shown++ * (side + gap), 0, side, 32);
            if (!NSEqualRects(button.frame, target)) button.frame = target;
        }
        i++;
    }
}

static void ArcHeaderBar_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcHeaderBar_layout, self);
    // The window's corner has its own copy of this header, and that's the one whose buttons usually show.
    if (ArcSwitcher(self.window)) ArcLayoutButtons(self);
    ArcLayoutNavigation(self);
}

static void ArcLayoutContainer(NSView *container) {
    BOOL on = ArcAddressBar.on && ArcSwitcher(container.window);
    ArcAddressPill *pill = DPGet(container, &ArcBarKey);
    NSView *header = DPSubview(container, DPDiaSidebarHeader);
    if (!on && !pill) return;
    ArcNavButtons *nav = DPGet(header, &ArcNavKey);
    if (on && !pill) DPSet(container, &ArcBarKey, pill = [[ArcAddressPill alloc] initWithFrame:NSZeroRect]);
    if (on && !nav && header) DPSet(header, &ArcNavKey, nav = [[ArcNavButtons alloc] initWithFrame:NSZeroRect]);
    for (NSView *sub in container.subviews)
        if (!strcmp(object_getClassName(sub), "ARCUI.FlippedView") || DPIsKind(sub, "ARCUI.FlippedView")) {
            ArcShift(sub, &ArcBodyKey, on, ^NSRect(NSRect dia) {
                CGFloat down = MAX(0, ArcBodyTop - NSMinY(dia));
                return NSMakeRect(NSMinX(dia), NSMinY(dia) + down, NSWidth(dia), MAX(0, NSHeight(dia) - down));
            });
            break;
        }
    if (header) ArcLayoutButtons(header);
    NSView *profile = DPFindView(header, ^BOOL(NSView *view) { return strstr(object_getClassName(view), "ProfileIndicatorWrapperView") != NULL; });
    static char indicatorKey;
    if (profile) {
        NSNumber *saved = DPGet(profile, &indicatorKey);
        if (on && !saved) DPSet(profile, &indicatorKey, @(profile.alphaValue));
        if (on && profile.alphaValue != 0) profile.alphaValue = 0;
        else if (!on && saved) {
            profile.alphaValue = saved.doubleValue;
            DPSet(profile, &indicatorKey, nil);
        }
    }
    if (!on) {
        [pill removeFromSuperview];
        [nav removeFromSuperview];
        DPSet(container, &ArcBarKey, nil);
        if (header) DPSet(header, &ArcNavKey, nil);
        return;
    }
    if (pill.superview != container) [container addSubview:pill positioned:NSWindowAbove relativeTo:header];
    pill.frame = NSMakeRect(ArcInset, ArcPillTop, MAX(0, NSWidth(container.bounds) - 2 * ArcInset), ArcPillHeight);
    if (header) {
        if (nav.superview != header) [header addSubview:nav];
        ArcLayoutNavigation(header);
    }
    [pill refresh];
}

static void ArcContainer_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcContainer_layout, self);
    [ArcContainers addObject:self];
    ArcLayoutContainer(self);
}

void ArcRestyleAddressBar(NSWindow *window) {
    for (NSView *container in ArcContainers.allObjects)
        if (container.window == window) {
            [(ArcAddressPill *)DPGet(container, &ArcBarKey) restyle];
            [(ArcNavButtons *)DPGet(DPSubview(container, DPDiaSidebarHeader), &ArcNavKey) restyle];
        }
    for (NSView *header in DPFindAllViews(DPDiaSidebarHeader)) if (header.window == window) {
        ArcLayoutButtons(header);
        ArcLayoutNavigation(header);
    }
}

NSView *ArcPillIn(NSWindow *window) {
    if (!ArcAddressBar.on || !ArcSwitcher(window)) return nil;
    for (NSView *container in ArcContainers.allObjects) {
        NSView *pill = DPGet(container, &ArcBarKey);
        if (container.window != window || pill.window != window || pill.hiddenOrHasHiddenAncestor || NSWidth(pill.frame) < 100) continue;
        // A closed side panel is off the window's edge or fully transparent.
        NSRect rect = [pill convertRect:pill.bounds toView:nil];
        BOOL clear = NO;
        for (NSView *v = pill; v; v = v.superview) if (v.alphaValue < 0.5) clear = YES;
        if (!clear && NSMinX(rect) >= 0 && NSMaxX(rect) <= NSWidth(window.frame)) return pill;
    }
    return nil;
}

static void ArcRefreshBars(NSWindow *changed) {
    if (!ArcAddressBar.on) return;
    for (NSView *container in ArcContainers.allObjects) {
        if ((changed && container.window != changed) || !container.window.visible || container.hiddenOrHasHiddenAncestor ||
            !ArcSwitcher(container.window)) continue;
        if (container.window.mainWindow) ArcNoteActiveTab(container.window);

        [(ArcAddressPill *)DPGet(container, &ArcBarKey) refresh];
        NSView *header = DPSubview(container, DPDiaSidebarHeader);
        ArcLayoutNavigation(header);
        [(ArcNavButtons *)DPGet(header, &ArcNavKey) restyle];
    }
    if (!changed) ArcRestyleTiles();
}

// Switching between pages with the same title may not emit a title change.
// Merge selection and title notifications before redrawing this window.
void ArcRefreshSelection(NSWindow *window) {
    static char pending;
    if (!ArcAddressBar.on || !ArcSwitcher(window) || DPGet(window, &pending)) return;
    DPSet(window, &pending, @YES);
    dispatch_async(dispatch_get_main_queue(), ^{
        DPSet(window, &pending, nil);
        ArcRefreshBars(window);
    });
}

static void ArcWindow_setTitle(NSWindow *self, SEL _cmd, NSString *title) {
    DPCallOriginal(ArcWindow_setTitle, self, title);
    if (!ArcAddressBar.on || !ArcSwitcher(self)) return;
    ArcRefreshSelection(self);
    static char settling;
    if (DPGet(self, &settling)) return;
    DPSet(self, &settling, @YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        DPSet(self, &settling, nil);
        ArcRefreshBars(self);
    });
}

static NSView *ArcProfileButton_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    return ArcAddressBar.on && ArcSwitcher(self.window) ? nil : DPCallOriginal(ArcProfileButton_hitTest, self, point);
}

static void ArcInstallAddressBar(void) {
    ArcInstallShared();
    ArcContainers = [NSHashTable weakObjectsHashTable];
    DPHook(DPDiaSidebarContainerRoot, @selector(layout), (IMP)ArcContainer_layout);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)ArcHeaderBar_layout);
    DPHook(DPDiaTrafficLights, @selector(layout), (IMP)ArcLights_layout);
    DPHook(DPDiaWindow, @selector(setTitle:), (IMP)ArcWindow_setTitle);
    DPHook("DPToolbarHover", NSSelectorFromString(@"setInPlace:"), (IMP)ArcToolbar_setInPlace);
    DPHook("_TtC10TabSidebar28SidebarProfileIndicatorButton", @selector(hitTest:), (IMP)ArcProfileButton_hitTest);
    DPOnLaunch(^{
        [NSNotificationCenter.defaultCenter addObserverForName:ArcSnapshotUpdated object:nil queue:nil usingBlock:^(NSNotification *note) {
            ArcRefreshBars(nil);
        }];
        NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *timer) { if (NSApp.active) ArcRefreshBars(nil); }];
        timer.tolerance = 0.5;
    });
}

static void ArcApplyAddressBar(DPPatch *patch) {
    for (NSView *pane in DPFindAllViews(DPDiaContentPane))
        if (ArcInPeek(pane) || !ArcSwitcher(pane.window)) pane.needsLayout = YES;
    for (NSView *container in DPFindAllViews(DPDiaSidebarContainerRoot)) {
        ArcLayoutContainer(container);
        container.needsLayout = YES;
        ArcRestyleAddressBar(container.window);
    }
}

DP_PATCH(ArcAddressBar) {
    .key = @"arcAddressBar",
    .defaultOn = NO,
    .order = 1,
    .title = @"Arc Address Bar",
    .detail = @"Put the address and the Back, Forward and Reload buttons in the sidebar, like Arc. Best with Hide Toolbar on.",
    .symbol = @"character.cursor.ibeam",
    .tint = @"systemIndigoColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaSidebarContainerRoot, DPDiaSidebarHeader),
    .install = ArcInstallAddressBar,
    .apply = ArcApplyAddressBar,
};
