// Arc's command bar for ⌘T, ⌘L, the address pill and blank tabs, at the sizes and colors in Arc's own code.
// The panel and key handling follow DayPatch (github.com/ejthbit/daypatch, MIT License).
#import "ArcLook.h"
#import "Sources.h"
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"

static const CGFloat ArcBarWidth = 766, ArcInputHeight = 64, ArcRowTop = 70.5, ArcRowHeight = 46, ArcRowPitch = 50, ArcBarBottom = 12, ArcShadowRoom = 170;
// Over the address pill Arc's bar is smaller.
static const CGFloat ArcMiniWidth = 350, ArcMiniInputHeight = 50, ArcMiniRowTop = 52, ArcMiniFullHeight = 310;
static const CGFloat ArcFullHeight = 328.5;  // The bar with its five rows, which is what Arc centers.
static char ArcCoverKey, ArcPageAlphaKey, ArcClosedKey;
void ArcRedrawNewTabRows(void);

static NSColor *ArcWhite(CGFloat white, CGFloat alpha) { return [NSColor colorWithSRGBRed:white green:white blue:white alpha:alpha]; }

@class ArcResults;
@interface ArcCommandBar : NSObject <NSTextFieldDelegate, NSWindowDelegate>
@property (strong) NSPanel *panel;
@property (strong) NSView *card, *rim;
@property (strong) CALayer *shade;
@property (strong) NSTextField *field;
@property (strong) NSImageView *glass;
@property (strong) ArcResults *results;
@property (strong) TweakCommandSources *sources;
@property (strong) ArcTheme *theme;
@property (weak) NSWindow *host;
@property (copy) NSString *typed, *shownQuery;
@property BOOL newTab, blank, suppressCompletion, mini;
@property NSRect pill;
+ (instancetype)shared;
- (void)activateRow:(NSInteger)row inNewTab:(BOOL)newTab;
- (void)close;
- (void)updateGlass;
@end

static void ArcDrawTinted(NSImage *image, NSRect box, NSColor *tint) {
    if (!image) return;
    NSSize size = image.size;
    NSImage *tinted = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [image drawInRect:rect];
        [tint set];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
        return YES;
    }];
    [tinted drawInRect:NSMakeRect(NSMidX(box) - size.width / 2, NSMidY(box) - size.height / 2, size.width, size.height) fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}

static NSImage *ArcSymbol(NSString *name, CGFloat size, NSFontWeight weight) {
    return [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
}

// Arc's arrow and magnifier are from the Feather icon set (MIT License), drawn on a 24 unit grid.
static void ArcDrawFeather(BOOL arrow, NSPoint center, CGFloat size, NSColor *color) {
    CGFloat scale = size / 24, left = center.x - size / 2, top = center.y - size / 2;
    NSPoint (^at)(CGFloat, CGFloat) = ^NSPoint(CGFloat x, CGFloat y) { return NSMakePoint(left + x * scale, top + y * scale); };
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = 2.35 * scale;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    if (arrow) {
        [path moveToPoint:at(5, 12)]; [path lineToPoint:at(19, 12)];
        [path moveToPoint:at(12, 5)]; [path lineToPoint:at(19, 12)]; [path lineToPoint:at(12, 19)];
    } else {
        [path appendBezierPathWithOvalInRect:NSMakeRect(left + 3 * scale, top + 3 * scale, 16 * scale, 16 * scale)];
        [path moveToPoint:at(21, 21)]; [path lineToPoint:at(16.65, 16.65)];
    }
    [color setStroke];
    [path stroke];
}

NSImage *ArcMagnifier(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(14, 14) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        ArcDrawFeather(NO, NSMakePoint(7, 7), 14, NSColor.blackColor);
        return YES;
    }];
    image.template = YES;
    return image;
}

static void ArcFillRound(NSRect rect, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}

static NSString *ArcShortURL(NSString *url) {
    for (NSString *prefix in @[ @"https://", @"http://", @"www." ]) if ([url hasPrefix:prefix]) url = [url substringFromIndex:prefix.length];
    return [url hasSuffix:@"/"] ? [url substringToIndex:url.length - 1] : url;
}

#pragma mark Rows

@interface ArcResults : NSView
@property (nonatomic, copy) NSArray<TweakItem *> *items;
@property (nonatomic) NSInteger selected, hovered;
@property (weak) ArcCommandBar *bar;
@end

@implementation ArcResults
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)setItems:(NSArray<TweakItem *> *)items { _items = [items copy]; _selected = items.count ? 0 : -1; _hovered = -1; self.needsDisplay = YES; }
- (void)setSelected:(NSInteger)selected { _selected = selected; self.needsDisplay = YES; }
- (void)setHovered:(NSInteger)hovered { if (_hovered != hovered) self.needsDisplay = YES; _hovered = hovered; }
- (NSRect)rowRect:(NSInteger)row { return NSMakeRect(10, (self.bar.mini ? ArcMiniRowTop : ArcRowTop) + row * ArcRowPitch, NSWidth(self.bounds) - 20, ArcRowHeight); }
- (NSInteger)rowAt:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    for (NSInteger row = 0; row < (NSInteger)self.items.count; row++) if (NSPointInRect(point, [self rowRect:row])) return row;
    return -1;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
// Pointing at a row shades it. Only the arrow keys move the selection, as in Arc.
- (void)mouseMoved:(NSEvent *)event { self.hovered = [self rowAt:event]; }
- (void)mouseExited:(NSEvent *)event { self.hovered = -1; }
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {
    NSInteger row = [self rowAt:event];
    if (row >= 0) [self.bar activateRow:row inNewTab:(event.modifierFlags & NSEventModifierFlagCommand) != 0];
}

- (void)drawRect:(NSRect)dirty {
    ArcTheme *theme = self.bar.theme;
    BOOL dark = theme.dark;
    CGFloat width = NSWidth(self.bounds);
    if (self.items.count && !self.bar.mini) {
        [(dark ? ArcWhite(1, 0.1) : ArcWhite(0, 0.1)) setFill];
        NSRectFillUsingOperation(NSMakeRect(12, ArcInputHeight, width - 24, 1 / MAX(1, self.window.backingScaleFactor)), NSCompositingOperationSourceOver);
    }
    if (!self.items.count && ArcLocalQuery(self.bar.typed) && [self.bar.shownQuery isEqual:self.bar.typed]) {
        NSRect row = [self rowRect:0];
        NSString *message = [self.bar.typed hasPrefix:@"="] ? @"Try = (24 + 6) × 15%" : @"No local matches. Try fewer words.";
        [message drawInRect:NSMakeRect(22, NSMidY(row) - 8, MAX(1, width - 44), 18)
            withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],
                             NSForegroundColorAttributeName:ArcWhite(dark ? 1 : 0, 0.7)}];
        return;
    }
    // Choose the higher-contrast foreground for the actual composited background.
    NSColor *accent = theme.selection, *rgb = [accent colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat (^linear)(CGFloat) = ^CGFloat(CGFloat channel) {
        CGFloat value = channel * 0.9 + (dark ? 0.1 : 0.97) * 0.1;
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4);
    };
    CGFloat luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent);
    BOOL paleAccent = luminance > 0.179;
    NSColor *onAccent = paleAccent ? NSColor.blackColor : NSColor.whiteColor;
    NSColor *text = dark ? ArcWhite(1, 0.8) : ArcWhite(0, 0.8), *grey = dark ? ArcWhite(1, 0.68) : ArcWhite(0, 0.62);
    NSColor *chip = dark ? ArcWhite(1, 0.05) : ArcWhite(0, 0.05), *symbol = dark ? ArcWhite(1, 0.66) : ArcWhite(0, 0.5);
    NSFont *font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    NSMutableParagraphStyle *truncate = [NSMutableParagraphStyle new];
    truncate.lineBreakMode = NSLineBreakByTruncatingTail;

    for (NSInteger r = 0; r < (NSInteger)self.items.count; r++) {
        TweakItem *item = self.items[r];
        NSRect row = [self rowRect:r], tile = NSMakeRect(20, NSMidY(row) - 12, 24, 24);
        BOOL on = r == self.selected, plain = item.kind == TweakItemScope || item.kind == TweakItemCalculation || item.kind == TweakItemCommand || item.kind == TweakItemPage || item.kind == TweakItemSearch;
        if (on) ArcFillRound(row, 6, [accent colorWithAlphaComponent:0.9]);  // Arc shows the space's color at 90%.
        else if (r == self.hovered) ArcFillRound(row, 6, chip);
        NSImage *icon = plain ? nil : [self.bar.sources faviconFor:item.url];
        if (on) ArcFillRound(tile, 4, paleAccent ? ArcWhite(0.2, 1) : NSColor.whiteColor);
        else if (plain && item.kind != TweakItemSearch) ArcFillRound(tile, 4, chip);
        if (icon) [icon drawInRect:NSInsetRect(tile, 5, 5) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES
                             hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        else ArcDrawTinted(ArcSymbol(item.symbol ?: @"globe", 12, NSFontWeightMedium), tile, on ? accent : symbol);

        CGFloat x = 52, right = width - 23;
        NSDictionary *detailStyle = @{NSFontAttributeName: font, NSForegroundColorAttributeName: on ? onAccent : grey, NSParagraphStyleAttributeName: truncate};
        if (item.kind == TweakItemTab) {
            NSRect box = NSMakeRect(right - 24, NSMidY(row) - 12, 24, 24);
            ArcFillRound(box, 4, on ? (paleAccent ? ArcWhite(0.2, 1) : NSColor.whiteColor) : chip);
            ArcDrawFeather(YES, NSMakePoint(NSMidX(box), NSMidY(box) + 0.4), 19, on ? accent : symbol);
            NSSize size = [@"Switch to Tab" sizeWithAttributes:detailStyle];
            right = NSMinX(box) - 8 - size.width;
            [@"Switch to Tab" drawAtPoint:NSMakePoint(right, NSMidY(row) - size.height / 2) withAttributes:detailStyle];
            right -= 16;
        } else if ((item.kind == TweakItemCommand || item.kind == TweakItemScope) && item.detail.length) {
            NSSize size = [item.detail sizeWithAttributes:detailStyle];
            right -= size.width;
            [item.detail drawAtPoint:NSMakePoint(right, NSMidY(row) - size.height / 2) withAttributes:detailStyle];
            right -= 16;
        }
        NSDictionary *titleStyle = @{NSFontAttributeName: font, NSForegroundColorAttributeName: on ? onAccent : text, NSParagraphStyleAttributeName: truncate};
        NSString *title = item.title ?: @"", *detail = nil;
        if (item.kind == TweakItemHistory || item.kind == TweakItemBookmark || item.kind == TweakItemPage) detail = self.bar.mini ? nil : ArcShortURL(item.url);
        else if (item.kind == TweakItemSearch || item.kind == TweakItemCalculation) detail = item.detail;
        else if (item.kind == TweakItemTab && !self.bar.mini) detail = item.spaceName;
        NSSize size = [title sizeWithAttributes:titleStyle];
        CGFloat room = MAX(0, right - x), titleWidth = MIN(ceil(size.width), MIN(self.bar.mini ? 210 : 480, detail.length ? room * 0.65 : room));
        [title drawInRect:NSMakeRect(x, NSMidY(row) - size.height / 2, titleWidth, size.height) withAttributes:titleStyle];
        if (detail.length && right - x - titleWidth > 30) {
            NSMutableParagraphStyle *middle = [truncate mutableCopy];
            middle.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [[@"— " stringByAppendingString:detail] drawInRect:NSMakeRect(x + titleWidth + 4, NSMidY(row) - size.height / 2, MIN(280, right - x - titleWidth - 4), size.height)
                                                withAttributes:@{NSFontAttributeName: font, NSParagraphStyleAttributeName: middle,
                                                                 NSForegroundColorAttributeName: on ? [onAccent colorWithAlphaComponent:0.88] : grey}];
        }
    }
}
@end

#pragma mark Bar

@interface ArcBarPanel : NSPanel
@end
@implementation ArcBarPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end

// Holds the card and its shadow. A click beside the card closes the bar.
@interface ArcBarBackdrop : NSView
@end
@implementation ArcBarBackdrop
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)event { [ArcCommandBar.shared close]; }
@end
@interface ArcBarCard : NSView
@end
@implementation ArcBarCard
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)event {}
@end

// Arc's second, inner edge in dark spaces.
@interface ArcBarRim : NSView
@end
@implementation ArcBarRim
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@implementation ArcCommandBar
+ (instancetype)shared {
    static ArcCommandBar *bar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ bar = [ArcCommandBar new]; });
    return bar;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _sources = [TweakCommandSources new];
    _panel = [[ArcBarPanel alloc] initWithContentRect:NSMakeRect(0, 0, 900, 500) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = NO;
    _panel.delegate = self;
    _panel.releasedWhenClosed = NO;
    _panel.hidesOnDeactivate = YES;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.title = @"Command Bar";
    ArcBarBackdrop *backdrop = [ArcBarBackdrop new];
    backdrop.wantsLayer = YES;
    _panel.contentView = backdrop;

    _card = [ArcBarCard new];
    _card.wantsLayer = YES;
    _card.layer.cornerRadius = 12;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.borderWidth = 0.5;
    _card.layer.masksToBounds = NO;
    // AppKit clears a shadow set on a view's own layer, so it gets a layer of its own.
    _shade = [CALayer layer];
    _shade.shadowColor = NSColor.blackColor.CGColor;
    _shade.shadowOpacity = 0.5;
    _shade.shadowRadius = 48;
    // The backdrop is flipped, so down is positive.
    _shade.shadowOffset = CGSizeMake(0, 24);
    [backdrop.layer addSublayer:_shade];
    [backdrop addSubview:_card];

    _results = [ArcResults new];
    _results.bar = self;
    [_card addSubview:_results];
    _rim = [ArcBarRim new];
    _rim.wantsLayer = YES;
    _rim.layer.cornerRadius = 11.5;
    _rim.layer.cornerCurve = kCACornerCurveContinuous;
    _rim.layer.borderWidth = 1;
    [_card addSubview:_rim];
    _glass = [NSImageView new];
    [_card addSubview:_glass];
    _field = [NSTextField new];
    _field.bezeled = NO;
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont systemFontOfSize:18 weight:NSFontWeightMedium];
    _field.cell.scrollable = YES;
    _field.cell.wraps = NO;
    _field.accessibilityLabel = @"Search or Enter URL";
    _field.toolTip = @"Use @tabs, @bookmarks, @history or > with a space. Start with = to calculate.";
    _field.accessibilityHelp = _field.toolTip;
    _field.delegate = self;
    [_card addSubview:_field];
    return self;
}

- (void)showIn:(NSWindow *)window newTab:(BOOL)newTab {
    if (self.panel.visible) [self close];
    self.host = window;
    NSString *url = ArcDisplayedURL(window);
    // Dia can briefly have no selected tab after closing a group. Keep
    // the field empty and create a tab on Return if there is none to reuse.
    if (!url) url = TweakURLForWindow(window);
    self.blank = ArcIsBlankURL(url);
    self.newTab = self.blank ? !TweakActiveTabForWindow(window) : newTab;
    // Editing the address opens the small bar over the pill. Without a side panel it's centered like the rest.
    NSView *pill = newTab || self.blank ? nil : ArcPillIn(window);
    self.mini = pill != nil;
    self.pill = pill ? [pill convertRect:pill.bounds toView:nil] : NSZeroRect;
    self.field.font = [NSFont systemFontOfSize:self.mini ? 13 : 18 weight:NSFontWeightMedium];
    ArcTheme *theme = self.theme = ArcThemeFor(window);
    self.panel.appearance = [NSAppearance appearanceNamed:theme.dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    DPWithoutAnimation(^{
        self.card.layer.backgroundColor = (theme.dark ? [NSColor colorWithSRGBRed:0.1 green:0.1 blue:0.105 alpha:1] : [NSColor colorWithSRGBRed:247 / 255.0 green:247 / 255.0 blue:249 / 255.0 alpha:1]).CGColor;
        self.card.layer.borderColor = ArcWhite(0, theme.dark ? 0.9 : 0.34).CGColor;
        self.card.layer.borderWidth = 1 / MAX(1, window.backingScaleFactor);
        self.rim.layer.borderColor = ArcWhite(1, theme.dark ? 0.23 : 0).CGColor;
    });
    self.field.textColor = theme.dark ? [NSColor colorWithDisplayP3Red:0.98 green:0.984 blue:1 alpha:0.9] : [NSColor colorWithDisplayP3Red:0.055 green:0.059 blue:0.063 alpha:0.8];
    self.field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:(self.mini ? @"Search or enter URL…" : @"Search or enter URL   ·   @ filters   ·   = calculator")
        attributes:@{NSFontAttributeName: self.field.font, NSForegroundColorAttributeName: ArcWhite(theme.dark ? 1 : 0, 0.5)}];
    NSString *initial = newTab || self.blank ? @"" : (self.mini ? ArcShortURL(url) : url) ?: @"";
    self.field.stringValue = self.typed = initial;
    self.suppressCompletion = NO;
    // Set the card's final bounds before ordering it on screen. Recent tabs
    // arrive synchronously and history fills the remaining slots off-thread.
    self.results.items = @[];
    [self layoutFor:initial.length ? 0 : 5];
    [self updateGlass];
    [window addChildWindow:self.panel ordered:NSWindowAbove];
    [self.panel makeKeyAndOrderFront:nil];
    [self.panel makeFirstResponder:self.field];
    [self.field.currentEditor selectAll:nil];
    [self.sources prepareForWindow:window];
    // Like Arc, editing the current address starts with it selected, over that page and the sites visited most.
    if (!initial.length) [self runQuery];
    else {
        __weak ArcCommandBar *weak = self;
        [self.sources suggestionsForPage:url done:^(NSArray<TweakItem *> *items) {
            ArcCommandBar *bar = weak;
            if (!bar.panel.visible || ![bar.typed isEqualToString:initial]) return;
            bar.shownQuery = initial;
            [bar showItems:items];
        }];
    }
    ArcRedrawNewTabRows();
}

- (void)layoutFor:(NSUInteger)rows {
    NSRect window = self.host.frame;
    BOOL mini = self.mini;
    CGFloat full = mini ? ArcMiniFullHeight : ArcFullHeight;
    CGFloat width = mini ? MAX(ArcMiniWidth, NSWidth(self.pill)) : MIN(ArcBarWidth, NSWidth(window) - 40);
    CGFloat height = rows ? (mini ? ArcMiniRowTop : ArcRowTop) + (rows - 1) * ArcRowPitch + ArcRowHeight + ArcBarBottom : mini ? ArcMiniInputHeight : ArcInputHeight;
    // The top edge stays put while the list grows and shrinks.
    CGFloat top = NSMaxY(window) - MAX(20, (NSHeight(window) - ArcFullHeight) / 2 - 4.5), room = ArcShadowRoom;
    CGFloat x = round(NSMidX(window) - width / 2);
    if (mini) {
        x = NSMinX(window) + NSMinX(self.pill);
        top = NSMinY(window) + NSMaxY(self.pill) + 2;
    }
    NSRect frame = NSMakeRect(x - room, (mini ? top - full - 1.5 : round(top - full - 1)) - room, width + 2 * room, full + 1.5 + 2 * room);
    // Arc's bar is part of its window, so its shadow ends at the window's edge.
    NSPoint corner = NSMakePoint(NSMinX(frame) + room, NSMaxY(frame) - room);
    NSRect inside = NSIntersectionRect(frame, window);
    if (NSWidth(inside) > width && NSHeight(inside) > height) frame = inside;
    CGFloat left = corner.x - NSMinX(frame), above = NSMaxY(frame) - corner.y;
    if (!NSEqualRects(self.panel.frame, frame)) [self.panel setFrame:frame display:NO];
    DPWithoutAnimation(^{
        self.card.frame = NSMakeRect(left, above, width, height);
        CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(0, 0, width, height), 12, 12, NULL);
        self.shade.frame = self.card.frame;
        self.shade.shadowPath = path;
        CGPathRelease(path);
    });
    self.results.frame = self.card.bounds;
    self.rim.frame = NSInsetRect(self.card.bounds, 0.5, 0.5);
    self.glass.frame = NSMakeRect(20, mini ? 13 : 20, 24, 24);
    self.field.frame = mini ? NSMakeRect(50, 17, width - 50 - 20, 16) : NSMakeRect(50, 21.5, width - 50 - 20, 23);
}

- (void)close {
    if (!self.panel.visible) return;
    NSWindow *host = self.host;
    [self hide];
    [host makeKeyWindow];
}

- (void)windowDidResignKey:(NSNotification *)note { [self hide]; }

- (void)hide {
    if (!self.panel.visible) return;
    [self.sources cancelQuery];
    [self.host removeChildWindow:self.panel];
    [self.panel orderOut:nil];
    ArcRedrawNewTabRows();
}

- (void)runQuery {
    NSString *query = self.typed ?: @"";
    self.shownQuery = nil;
    __weak ArcCommandBar *weak = self;
    __block BOOL immediate = YES;
    // A previous result can still be visible until an asynchronous query finishes.
    self.results.items = @[];
    [self.sources query:query done:^(NSArray<TweakItem *> *items) {
        ArcCommandBar *bar = weak;
        if (!bar.panel.visible || ![bar.typed isEqualToString:query]) return;
        // Do not move the selection when history finishes loading.
        if ([bar.shownQuery isEqualToString:query] && bar.results.selected > 0) return;
        BOOL firstBatch = immediate && !query.length;
        bar.shownQuery = query;
        [bar showItems:items reserveRows:firstBatch ? 5 : items.count];
        [bar completeFrom:items];
    }];
    immediate = NO;
}

- (void)showItems:(NSArray<TweakItem *> *)items {
    [self showItems:items reserveRows:items.count];
}

- (void)showItems:(NSArray<TweakItem *> *)items reserveRows:(NSUInteger)rows {
    self.results.items = items;
    BOOL emptyFilter = !items.count && ArcLocalQuery(self.typed);
    [self layoutFor:emptyFilter ? 1 : rows];
    [self updateGlass];
    [self.sources loadIconsFor:items ready:^{
        if (!self.panel.visible) return;
        self.results.needsDisplay = YES;
        [self updateGlass];
    }];
}

- (void)updateGlass {
    NSInteger row = self.results.selected;
    TweakItem *item = self.typed.length && row >= 0 && row < (NSInteger)self.results.items.count ? self.results.items[row] : nil;
    if (item) self.field.accessibilityHelp = [NSString stringWithFormat:@"%ld of %lu, %@, %@", (long)row + 1,
        (unsigned long)self.results.items.count, item.title ?: @"", item.detail ?: @""];
    else self.field.accessibilityHelp = ArcLocalQuery(self.typed) ? @"No local matches" : self.field.toolTip;
    NSImage *icon = item && item.url && item.kind != TweakItemSearch && item.kind != TweakItemPage ? [self.sources faviconFor:item.url] : nil;
    if (icon) {
        icon = [icon copy];
        icon.size = self.mini ? NSMakeSize(16, 16) : NSMakeSize(14, 14);
    }
    self.glass.image = icon ?: ArcMagnifier();
    self.glass.contentTintColor = self.theme.dark ? NSColor.whiteColor : NSColor.blackColor;
}

// "git" becomes "github.com" with the added part selected.
- (void)completeFrom:(NSArray<TweakItem *> *)items {
    NSTextView *editor = (NSTextView *)self.field.currentEditor;
    if (ArcLocalQuery(self.typed) || self.suppressCompletion || ![editor isKindOfClass:NSTextView.class] || editor.hasMarkedText) return;
    NSUInteger length = self.typed.length;
    NSString *now = editor.string;
    // Anything past what was typed has to be our own completion, still selected.
    if (![now hasPrefix:self.typed] || (now.length > length && !NSEqualRanges(editor.selectedRange, NSMakeRange(length, now.length - length))) || (now.length == length && editor.selectedRange.location != length)) return;
    NSString *whole = [self.sources completionFor:self.typed inItems:items], *text = whole ? [self.typed stringByAppendingString:[whole substringFromIndex:length]] : self.typed;
    if ([text isEqualToString:now]) return;
    editor.string = text;
    editor.selectedRange = NSMakeRange(length, text.length - length);
}

- (void)controlTextDidChange:(NSNotification *)note {
    NSString *now = self.field.stringValue;
    self.suppressCompletion = now.length <= self.typed.length && [self.typed hasPrefix:now];
    self.typed = now;
    [self runQuery];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
    NSInteger count = self.results.items.count;
    if (command == @selector(moveDown:) || command == @selector(moveUp:)) {
        if (count) self.results.selected = (self.results.selected + (command == @selector(moveDown:) ? 1 : count - 1)) % count;
        [self updateGlass];
        return YES;
    }
    if (command == @selector(insertTab:)) {
        if ([self.typed isEqual:@"@"]) {
            [self activateRow:self.results.selected inNewTab:NO];
            return YES;
        }
        view.selectedRange = NSMakeRange(view.string.length, 0);
        if (![self.typed isEqualToString:view.string]) {
            self.typed = view.string;
            [self runQuery];
        }
        return YES;
    }
    if (command == @selector(insertNewline:)) {
        BOOL stale = ![self.shownQuery isEqualToString:self.typed];
        [self activateRow:stale ? -1 : self.results.selected inNewTab:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagCommand) != 0];
        return YES;
    }
    if (command == @selector(cancelOperation:)) {
        [self close];
        return YES;
    }
    return NO;
}

- (void)activateRow:(NSInteger)row inNewTab:(BOOL)forceNewTab {
    NSWindow *window = self.host;
    TweakItem *item = row >= 0 && row < (NSInteger)self.results.items.count ? self.results.items[row] : nil;
    NSString *text = self.field.stringValue, *url = item.url;
    BOOL newTab = self.newTab || forceNewTab, blank = self.blank;
    // A local filter must never fall through to the web, even on a fast Return
    // or a click on a previous query while SQLite is still reading.
    if (ArcLocalQuery(self.typed) && (!item || ![self.shownQuery isEqualToString:self.typed])) {
        NSBeep();
        return;
    }
    if (item && ![self.shownQuery isEqualToString:self.typed]) return;
    if (item.kind == TweakItemScope && item.scopePrefix.length) {
        NSText *editor = self.field.currentEditor;
        self.typed = item.scopePrefix;
        self.field.stringValue = self.typed;
        editor.string = self.typed;
        editor.selectedRange = NSMakeRange(self.typed.length, 0);
        [self runQuery];
        return;
    }
    if (!item && !text.length) return;
    [self close];
    if (item && item.kind == TweakItemCalculation) {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        [board clearContents];
        [board setString:item.title forType:NSPasteboardTypeString];
        return;
    }
    if (item.kind == TweakItemCommand && item) {
        NSMenuItem *menuItem = item.menuItem;
        dispatch_async(dispatch_get_main_queue(), ^{
            [menuItem.menu update];
            if (menuItem.menu && menuItem.enabled && !menuItem.hidden) [NSApp sendAction:menuItem.action to:menuItem.target from:menuItem];
        });
        return;
    }
    if (item.kind == TweakItemTab && item) {
        id tab = ArcScriptTab(item.windowId, item.tabId), left = blank ? ArcScriptTab(window.identifier, self.sources.activeTabID) : nil;
        if (![tab respondsToSelector:@selector(focus:)]) { NSBeep(); return; }
        [tab performSelector:@selector(focus:) withObject:nil];
        // Arc has no empty tabs, so don't leave the one the bar was opened over.
        SEL closeTab = NSSelectorFromString(@"close:");
        if (left && left != tab && [left respondsToSelector:closeTab] && ArcIsBlankURL(DPValueForKey(left, @"URL")))
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
                // Navigation can start during the transition. Do not close that tab.
                if (ArcIsBlankURL(DPValueForKey(left, @"URL"))) [left performSelector:closeTab withObject:nil];
            });
        return;
    }
    if (!item) url = TweakResolveURL(text) ?: [self.sources searchURLFor:text];
    else if (item.kind == TweakItemURL) url = TweakResolveURL(text) ?: url;
    if (!url.length) return;
    if (newTab) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0;
            context.allowsImplicitAnimation = NO;
            DPWithoutAnimation(^{ TweakOpenInNewTab(window, url); });
        } completionHandler:nil];
    } else {
        TweakNavigateWindow(window, url);
        if (blank) ArcRefreshBlankRows(window, NO);
    }
}
@end

BOOL ArcShowBar(NSWindow *window, BOOL newTab) {
    if (!ArcBar.on || !ArcSwitcher(window)) return NO;
    [ArcCommandBar.shared showIn:window newTab:newTab];
    return YES;
}

BOOL ArcBarIsNewTab(NSWindow *window) {
    return ArcBar.on && ArcCommandBar.shared.panel.visible && ArcCommandBar.shared.host == window && (ArcCommandBar.shared.newTab || ArcCommandBar.shared.blank);
}

#pragma mark Shortcuts

static BOOL ArcMatches(NSEvent *event, NSString *key) {
    NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    return flags == NSEventModifierFlagCommand && [event.charactersIgnoringModifiers.lowercaseString isEqualToString:key];
}

static NSEvent *ArcBarKey(NSEvent *event) {
    if (!ArcBar.on) return event;
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    if (mods == (NSEventModifierFlagShift | NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqual:@"c"]) {
        ArcCommandBar *active = ArcCommandBar.shared;
        if (!active.panel.visible || event.window != active.panel) return event;
        NSInteger row = active.results.selected;
        if (row >= 0 && row < (NSInteger)active.results.items.count && [active.shownQuery isEqual:active.typed]) {
            TweakItem *it = active.results.items[row];
            NSString *value = it.kind == TweakItemCalculation ? it.title : it.url;
            if (value.length) {
                NSPasteboard *board = NSPasteboard.generalPasteboard;
                [board clearContents];
                [board setString:value forType:NSPasteboardTypeString];
                [active close];
                return nil;
            }
        }
        NSBeep();
        return nil;
    }
    if (ArcMatches(event, @"w") && ArcSwitcher(event.window)) {
        NSString *tab = DPValueForKey(TweakActiveTabForWindow(event.window), @"tabId");
        DPSet(event.window, &ArcClosedKey, @[NSDate.date, tab ?: @""]);
        return event;
    }
    BOOL newTab = ArcMatches(event, @"t"), address = !newTab && ArcMatches(event, @"l");
    if (!newTab && !address) return event;
    ArcCommandBar *bar = ArcCommandBar.shared;
    if (bar.panel.visible && event.window == bar.panel) {
        if (!event.isARepeat) [bar close];
        return nil;
    }
    if (event.window.attachedSheet || !ArcSwitcher(event.window)) return event;
    if (event.isARepeat) return nil;
    return ArcShowBar(event.window, newTab) ? nil : event;
}

#pragma mark Blank tabs

// Covers Dia's "Ask anything" page with an empty one. Clicking or typing brings the bar back.
@interface ArcBlankCover : NSView
@property BOOL offered;
@end
@implementation ArcBlankCover
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)event { ArcShowBar(self.window, NO); }
- (void)keyDown:(NSEvent *)event {
    NSString *text = event.characters;
    if ((event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) || !text.length || [text characterAtIndex:0] < 0x20 || [text characterAtIndex:0] >= 0xF700) return [super keyDown:event];
    if (ArcShowBar(self.window, NO)) [(NSTextView *)ArcCommandBar.shared.field.currentEditor insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
}
- (void)viewDidUnhide { [super viewDidUnhide]; self.offered = NO; [self offer]; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; self.offered = NO; [self offer]; }
- (void)offer {
    if (self.offered || !self.window) return;
    __weak ArcBlankCover *weak = self;
    // Finish attaching the page before moving focus.
    dispatch_async(dispatch_get_main_queue(), ^{
        ArcBlankCover *cover = weak;
        NSWindow *window = cover.window;
        if (!window || cover.offered || !ArcBar.on || cover.hiddenOrHasHiddenAncestor || NSIsEmptyRect(cover.visibleRect) || !window.keyWindow || !NSApp.active) return;
        NSArray *close = DPGet(window, &ArcClosedKey);
        if (!ArcIsBlankURL(TweakURLForWindow(window))) return;
        DPSet(window, &ArcClosedKey, nil);
        cover.offered = YES;
        // Two quick closes can leave Dia with no selection. Return to a
        // surviving recent page instead of opening a new command bar.
        if (close && -[close.firstObject timeIntervalSinceNow] < 0.6) {
            id previous = ArcRecentSurvivor(window, close.lastObject);
            if ([previous respondsToSelector:@selector(focus:)]) {
                [previous performSelector:@selector(focus:) withObject:nil];
                return;
            }
        }
        [window makeFirstResponder:cover];
        ArcShowBar(window, NO);
    });
}
@end

static void ArcCoverPage(NSView *page) {
    ArcBlankCover *cover = DPGet(page, &ArcCoverKey);
    BOOL on = ArcBar.on && ArcSwitcher(page.window);
    if (!on && !cover) return;
    for (NSView *sub in page.subviews) {
        if (sub == cover) continue;
        if (on) {
            if (!DPGet(sub, &ArcPageAlphaKey)) DPSet(sub, &ArcPageAlphaKey, @(sub.alphaValue));
            sub.alphaValue = 0;
        } else if (DPGet(sub, &ArcPageAlphaKey)) {
            sub.alphaValue = [DPGet(sub, &ArcPageAlphaKey) doubleValue];
            DPSet(sub, &ArcPageAlphaKey, nil);
        }
    }
    if (!on) {
        [cover removeFromSuperview];
        DPSet(page, &ArcCoverKey, nil);
        return;
    }
    if (!cover) {
        ArcRefreshBlankRows(page.window, YES);
        DPSet(page, &ArcCoverKey, cover = [[ArcBlankCover alloc] initWithFrame:page.bounds]);
    }
    cover.frame = page.bounds;
    if (cover.superview != page || page.subviews.lastObject != cover) [page addSubview:cover positioned:NSWindowAbove relativeTo:nil];
    else [cover offer];
}

static void ArcPage_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcPage_layout, self);
    ArcCoverPage(self);
}

#pragma mark Patch

static void ArcInstallBar(void) {
    ArcInstallShared();
    DPHook(DPDiaNewTabPage, @selector(layout), (IMP)ArcPage_layout);
    DPOnLaunch(^{
        // Build the reusable panel once, away from the first shortcut.
        dispatch_async(dispatch_get_main_queue(), ^{ if (ArcBar.on) (void)ArcCommandBar.shared; });
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { return ArcBarKey(event); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (!ArcBar.on || !ArcSwitcher(note.object)) return;
            for (NSView *page in DPFindViews(DPDiaNewTabPage)) if (page.window == note.object) [(ArcBlankCover *)DPGet(page, &ArcCoverKey) offer];
        }];
    });
}

static void ArcApplyBar(DPPatch *patch) {
    if (!ArcBar.on) [ArcCommandBar.shared close];
    for (NSView *page in DPFindAllViews(DPDiaNewTabPage)) ArcCoverPage(page);
}

DP_PATCH(ArcBar) {
    .key = @"arcCommandBar",
    .defaultOn = NO,
    .order = 0,
    .title = @"Arc Command Bar",
    .detail = @"⌘T, ⌘L, the address and empty tabs open Arc’s command bar instead of Dia’s. Turn off Command Bar when using this.",
    .symbol = @"magnifyingglass",
    .tint = @"systemPurpleColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaSpaceSwitcher, DPDiaNewTabPage),
    .install = ArcInstallBar,
    .apply = ArcApplyBar,
};
