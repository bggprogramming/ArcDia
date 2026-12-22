// Each space's Arc gradient behind the window, and Arc's margin around the page.
#import "ArcLook.h"

void ArcRestyleAddressBar(NSWindow *window);
void ArcRestyleSidebar(NSWindow *window);
static char ArcGradientKey, ArcAppearanceKey, ArcPaneKey;

@interface ArcGradientView : NSView
@end
@implementation ArcGradientView
- (BOOL)isOpaque { return NO; }
- (CALayer *)makeBackingLayer { return [CAGradientLayer layer]; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static void ArcPaint(NSView *tint, BOOL animated) {
    ArcGradientView *view = DPGet(tint, &ArcGradientKey);
    // Windows without spaces (private windows, pop-ups, Settings) keep Dia's own look.
    if (!ArcColors.on || !ArcSwitcher(tint.window)) {
        [view removeFromSuperview];
        DPSet(tint, &ArcGradientKey, nil);
        return;
    }
    if (!view) {
        view = [[ArcGradientView alloc] initWithFrame:tint.bounds];
        view.wantsLayer = YES;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        DPSet(tint, &ArcGradientKey, view);
        animated = NO;
    }
    if (view.superview != tint || tint.subviews.lastObject != view) [tint addSubview:view];
    if (!NSEqualRects(view.frame, tint.bounds)) view.frame = tint.bounds;
    CAGradientLayer *layer = (CAGradientLayer *)view.layer;
    NSMutableArray *colors = [NSMutableArray new];
    NSArray<NSColor *> *stops = ArcThemeFor(tint.window).colors;
    for (NSUInteger i = 0; i < 3; i++) {  // Always three, so one space can fade into the next.
        NSColor *color = stops.count == 3 ? stops[i] : i == 1 ? [stops[0] blendedColorWithFraction:0.5 ofColor:stops.lastObject] : i ? stops.lastObject : stops[0];
        [colors addObject:(__bridge id)color.CGColor];
    }
    if ([layer.colors isEqual:colors]) return;
    NSArray *from = layer.presentationLayer ? ((CAGradientLayer *)layer.presentationLayer).colors : layer.colors;
    DPWithoutAnimation(^{
        // The layer's y runs up, so top left is (0, 1).
        layer.startPoint = CGPointMake(0, 1);
        layer.endPoint = CGPointMake(1, 0);
        layer.locations = @[ @0, @0.5, @1 ];
        layer.colors = colors;
    });
    if (animated && from.count == 3 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = from;
        fade.toValue = colors;
        fade.duration = 0.25;
        [layer addAnimation:fade forKey:@"arcFade"];
    }
}

static void ArcTint_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcTint_updateLayer, self);
    if (ArcColors.on || DPGet(self, &ArcGradientKey)) ArcPaint(self, NO);
}

void ArcRestyleWindow(NSWindow *window) {
    if (!window) return;
    ArcTheme *theme = ArcThemeFor(window);
    DPFindView(window.contentView.superview ?: window.contentView, ^BOOL(NSView *view) {
        if (DPIsKind(view, DPDiaWindowTint)) ArcPaint(view, YES);
        if (DPIsKind(view, DPDiaSidebarContainerRoot)) {
            // A dark space gets light text, and Dia's dark selection, even while macOS is light.
            BOOL force = ArcColors.on && ArcSwitcher(window) && theme.custom;
            NSAppearance *wanted = force ? [NSAppearance appearanceNamed:theme.dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua] : nil;
            if (force || DPGet(view, &ArcAppearanceKey)) {
                if (view.appearance != wanted) view.appearance = wanted;
                DPSet(view, &ArcAppearanceKey, force ? @YES : nil);
            }
        }
        return NO;
    });
    ArcRestyleAddressBar(window);
    ArcRestyleSidebar(window);
}

static void ArcInstallColors(void) {
    ArcInstallShared();
    DPHook(DPDiaWindowTint, @selector(updateLayer), (IMP)ArcTint_updateLayer);
}

static void ArcApplyColors(DPPatch *patch) {
    for (NSView *tint in DPFindAllViews(DPDiaWindowTint)) ArcPaint(tint, NO);
    ArcRestyleAll();
}

DP_PATCH(ArcColors) {
    .key = @"arcColors",
    .defaultOn = NO,
    .order = 3,
    .title = @"Arc Colors",
    .detail = @"Use each space’s Arc theme behind the window. Spaces without one get Arc’s default gradient.",
    .symbol = @"paintpalette.fill",
    .tint = @"systemPinkColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaWindowTint, DPDiaSpaceSwitcher),
    .install = ArcInstallColors,
    .apply = ArcApplyColors,
};

#pragma mark Page margin

#define ArcPaneShadowView "_TtC15TabPresentation14PaneShadowView"
static char ArcPaneShadowKey;

static void ArcPane_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSView *parent = self.superview;
    NSArray *saved = DPGet(self, &ArcPaneKey);
    if (saved && [saved.lastObject isEqual:[NSValue valueWithRect:frame]]) return DPCallOriginal(ArcPane_setFrame, self, frame);
    BOOL use = ArcPageCard.on && parent && ArcSwitcher(self.window) && !(self.window.styleMask & NSWindowStyleMaskFullScreen);
    if (use && NSWidth(frame) > 200 && NSHeight(frame) > 200) {
        // Dia leaves 5 points around the page and Arc 10. Only edges on the outside move, so split panes keep their gap.
        NSRect ours = frame;
        if (NSMinY(frame) < 0.5) { ours.origin.y += 5; ours.size.height -= 5; }
        if (NSMaxY(frame) > NSHeight(parent.bounds) - 0.5) ours.size.height -= 5;
        if (NSMaxX(frame) > NSWidth(parent.bounds) - 0.5) ours.size.width -= 5;
        DPOverride(self, &ArcPaneKey, [NSValue valueWithRect:frame], [NSValue valueWithRect:ours]);
        frame = ours;
    } else if (saved) {
        DPSet(self, &ArcPaneKey, nil);
    }
    DPCallOriginal(ArcPane_setFrame, self, frame);
}

// Arc's page has a wider, stronger shadow than Dia's.
static void ArcStylePaneShadow(NSView *view) {
    BOOL on = ArcPageCard.on && ArcSwitcher(view.window);
    for (CALayer *layer in view.layer.sublayers) {
        NSArray *saved = DPGet(layer, &ArcPaneShadowKey);
        if (on && (saved || layer.shadowOpacity > 0)) {
            CGFloat down = saved ? [saved[2] sizeValue].height : layer.shadowOffset.height;
            if (!saved) DPSet(layer, &ArcPaneShadowKey, (@[ @(layer.shadowOpacity), @(layer.shadowRadius), [NSValue valueWithSize:layer.shadowOffset] ]));
            DPWithoutAnimation(^{
                layer.shadowOpacity = 0.25;
                layer.shadowRadius = 3;
                layer.shadowOffset = CGSizeMake(0, down < 0 ? -0.4 : 0.4);
            });
        } else if (!on && saved) {
            layer.shadowOpacity = [saved[0] floatValue];
            layer.shadowRadius = [saved[1] doubleValue];
            layer.shadowOffset = [saved[2] sizeValue];
            DPSet(layer, &ArcPaneShadowKey, nil);
        }
    }
}

static void ArcPaneShadow_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcPaneShadow_layout, self);
    ArcStylePaneShadow(self);
}

static void ArcInstallPageCard(void) {
    ArcInstallShared();
    DPHook(ArcPaneShadowView, @selector(layout), (IMP)ArcPaneShadow_layout);
    DPHook(DPDiaPaneFrame, @selector(setFrame:), (IMP)ArcPane_setFrame);
}

static void ArcApplyPageCard(DPPatch *patch) {
    for (NSView *view in DPFindAllViews(ArcPaneShadowView)) ArcStylePaneShadow(view);
    for (NSView *pane in DPFindAllViews(DPDiaPaneFrame)) pane.frame = [DPDiaValue(pane, &ArcPaneKey, [NSValue valueWithRect:pane.frame]) rectValue];
}

DP_PATCH(ArcPageCard) {
    .key = @"arcPageCard",
    .defaultOn = NO,
    .order = 4,
    .title = @"Arc Page Margin",
    .detail = @"Leave Arc’s wider margin around the page.",
    .symbol = @"rectangle.inset.filled",
    .tint = @"systemTealColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaPaneFrame),
    .install = ArcInstallPageCard,
    .apply = ArcApplyPageCard,
};
