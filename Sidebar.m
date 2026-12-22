// Arc's tab list: space title, folder icons, row text, divider with New Tab, and space icons in the footer.
#import "Library.h"
#import "Sources.h"
#import <objc/message.h>

static char ArcIconKey, ArcTextKey, ArcFolderKey, ArcNewTabKey, ArcListKey, ArcItemKey, ArcDotKey, ArcEmojiKey, ArcFooterKey, ArcColorKey, ArcFontKey, ArcTitleKey, ArcRoleKey, ArcDockKey, ArcLineKey, ArcTileKey, ArcCardKey, ArcRaiseKey, ArcSwitcherKey, ArcSectionsKey, ArcRadiusKey, ArcRingKey, ArcBreakKey, ArcShapeKey, ArcBlankKey, ArcDividerKey, ArcOpenedKey, ArcRoomKey, ArcWashKey;
typedef enum { ArcTabText = 1, ArcFolderText, ArcNewText } ArcRole;

#pragma mark Row text

static void ArcStyleLabel(NSTextField *label, ArcRole role) {
    if (!label) return;
    BOOL on = ArcSidebarIn(label.window);
    if (!on && !DPGet(label, &ArcRoleKey)) return;
    DPSet(label, &ArcRoleKey, on ? @(role) : nil);
    ArcTheme *theme = ArcThemeFor(label.window);
    NSFont *diaFont = DPDiaValue(label, &ArcFontKey, label.font);
    NSFont *font = !on ? diaFont : [NSFont systemFontOfSize:14 weight:role == ArcFolderText ? NSFontWeightSemibold : NSFontWeightRegular];
    if (on) DPOverride(label, &ArcFontKey, diaFont, font); else DPSet(label, &ArcFontKey, nil);
    if (![label.font isEqual:font]) label.font = font;
    NSColor *diaColor = DPDiaValue(label, &ArcColorKey, label.textColor);
    NSColor *color = !on ? diaColor : role == ArcNewText ? [theme ink:0.3 dark:0.45] : theme.title;
    if (on) DPOverride(label, &ArcColorKey, diaColor, color); else DPSet(label, &ArcColorKey, nil);
    if (color && ![label.textColor isEqual:color]) label.textColor = color;
}

static void ArcLabel_setTextColor(NSTextField *self, SEL _cmd, NSColor *color) {
    NSNumber *role = ArcSidebarIn(self.window) ? DPGet(self, &ArcRoleKey) : nil;
    if (role && color) {
        NSArray *saved = DPGet(self, &ArcColorKey);
        if (![saved.lastObject isEqual:color]) {
            ArcTheme *theme = ArcThemeFor(self.window);
            NSColor *ours = role.intValue == ArcNewText ? [theme ink:0.3 dark:0.45] : theme.title;
            DPOverride(self, &ArcColorKey, color, ours);
            color = ours;
        }
    }
    DPCallOriginal(ArcLabel_setTextColor, self, color);
}

// Where a row's title goes, given where Dia put it. 14 pt text is a little taller and wider than Dia's 13 pt.
static NSRect ArcTextFrame(NSTextField *label, NSRect dia, CGFloat room) {
    CGFloat x = NSMinX(dia) + 6, want = MAX(NSWidth(dia), ceil(label.attributedStringValue.size.width) + 6);
    return NSMakeRect(x, NSMinY(dia) - 0.5, MAX(0, MIN(want, room - x)), NSHeight(dia) + 1);
}

// Dia sets these frames again on every layout, some of them animated. Changing the frame on its way in keeps the title still,
// where moving it back afterwards made it slide.
static BOOL ArcPinFrame(NSView *view, const void *key, NSRect *frame, NSRect (^ours)(NSRect dia)) {
    NSArray *saved = ArcSidebarIn(view.window) ? DPGet(view, key) : nil;
    if (!saved || [saved.lastObject isEqual:[NSValue valueWithRect:*frame]]) return NO;
    NSRect target = ours(*frame);
    DPOverride(view, key, [NSValue valueWithRect:*frame], [NSValue valueWithRect:target]);
    *frame = target;
    return YES;
}

static void ArcLabel_setFrame(NSTextField *self, SEL _cmd, NSRect frame) {
    NSNumber *room = DPGet(self, &ArcRoomKey);
    if (room) ArcPinFrame(self, &ArcTextKey, &frame, ^NSRect(NSRect dia) { return ArcTextFrame(self, dia, room.doubleValue); });
    DPCallOriginal(ArcLabel_setFrame, self, frame);
}

static void ArcIcons_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    ArcPinFrame(self, &ArcIconKey, &frame, ^NSRect(NSRect dia) { return NSOffsetRect(dia, 3, 0); });
    DPCallOriginal(ArcIcons_setFrame, self, frame);
}

static void ArcShiftRow(NSView *icon, NSView *label, CGFloat room) {
    BOOL on = ArcSidebarIn((label ?: icon).window);
    if (label) DPSet(label, &ArcRoomKey, on ? @(room) : nil);
    ArcShift(icon, &ArcIconKey, on, ^NSRect(NSRect dia) { return NSOffsetRect(dia, 3, 0); });
    ArcShift(label, &ArcTextKey, on, ^NSRect(NSRect dia) { return ArcTextFrame((NSTextField *)label, dia, room); });
    // Arc ends a long title with "…" where Dia fades it out.
    NSTextField *text = (NSTextField *)label;
    if (!text || (!on && !DPGet(text, &ArcBreakKey))) return;
    if (on && !DPGet(text, &ArcBreakKey)) DPSet(text, &ArcBreakKey, @(text.lineBreakMode));
    NSLineBreakMode mode = on ? NSLineBreakByTruncatingTail : [DPGet(text, &ArcBreakKey) unsignedIntegerValue];
    if (text.lineBreakMode != mode) text.lineBreakMode = mode;
    if (!on) DPSet(text, &ArcBreakKey, nil);
    if (on && text.layer.mask) text.layer.mask = nil;
}

static NSTextField *ArcLabelIn(NSView *view) { return (NSTextField *)DPSubview(view, DPDiaFeatheredLabel); }

static void ArcStyleTab(NSView *content) {
    BOOL inList = NO;
    for (NSView *v = content.superview; v && !inList; v = v.superview) inList = DPIsKind(v, DPDiaTabListCollection);
    if (!inList) return;
    NSTextField *label = ArcLabelIn(content);
    NSView *icon = nil;
    for (NSView *sub in content.subviews)
        if (sub.class == NSView.class && NSWidth(sub.frame) > 0 && NSWidth(sub.frame) <= 20) { icon = sub; break; }
    NSView *close = DPFindView(content, ^BOOL(NSView *v) { return DPHasLabel(v, @"Close tab"); });
    CGFloat room = NSWidth(content.bounds) - 13.5;
    if (close && !close.hidden && close.alphaValue > 0.01) room = MIN(room, NSMinX(close.frame) - 4);
    ArcStyleLabel(label, ArcTabText);
    ArcShiftRow(icon, label, room);
    ArcStyleSiteIcon(content);
}

static void ArcTabContent_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcTabContent_layout, self);
    ArcStyleTab(self);
}

// Dia turns its chevron down for an open folder and to the side for a closed one, even while it's hidden here.
static BOOL ArcFolderIsOpen(NSView *chevron) {
    CATransform3D turn = chevron.layer.transform;
    return chevron && fabs(atan2(turn.m12, turn.m11)) < 0.1;
}

static void ArcStyleFolder(NSView *cell) {
    BOOL on = ArcSidebarIn(cell.window);
    NSView *row = nil;
    for (NSView *sub in cell.subviews)
        if (ArcLabelIn(sub)) { row = sub; break; }
    if (!row) return;
    NSTextField *label = ArcLabelIn(row);
    NSView *icons = DPSubview(row, "ARCUI.FlippedView"), *chevron = nil;
    ArcFolderIcon *folder = DPGet(row, &ArcFolderKey);
    ArcRowWash *wash = DPGet(cell, &ArcWashKey);
    if (!on && !wash) return;
    for (NSView *sub in row.subviews)
        if ([sub isKindOfClass:NSImageView.class]) ArcHide(chevron = sub, on);  // Arc's folders have no chevron.
    ArcStyleLabel(label, ArcFolderText);
    ArcShiftRow(icons, label, NSWidth(row.bounds) - 13.5);
    NSImageView *symbol = nil, *emoji = nil;
    for (NSView *sub in icons.subviews)
        if ([sub isKindOfClass:NSImageView.class]) { if (!symbol) symbol = (NSImageView *)sub; else emoji = (NSImageView *)sub; }
    BOOL custom = emoji && !emoji.hidden && emoji.image;
    ArcHide(icons, on && !custom);
    ArcTheme *theme = ArcThemeFor(cell.window);
    if (on) {
        // The whole row lights up under the mouse, the same shape as a tab's.
        if (!wash) {
            DPSet(cell, &ArcWashKey, wash = [[ArcRowWash alloc] initWithFrame:NSZeroRect]);
            wash.radius = 12;
        }
        if (wash.superview != cell) [cell addSubview:wash positioned:NSWindowBelow relativeTo:row];
        NSRect frame = NSMakeRect(8, NSMidY(row.frame) - 18, MAX(0, NSWidth(cell.bounds) - 16), 36);
        if (!NSEqualRects(wash.frame, frame)) DPWithoutAnimation(^{ wash.frame = frame; });
        if (![wash.color isEqual:theme.wash]) { wash.color = theme.wash; wash.needsDisplay = YES; }
        wash.forced = [DPSwiftValue(cell, @"isDropTargetHighlighted") boolValue];
    } else {
        [wash removeFromSuperview];
        DPSet(cell, &ArcWashKey, nil);
    }
    if (!on || custom) {
        [folder removeFromSuperview];
        DPSet(row, &ArcFolderKey, nil);
        return;
    }
    if (!folder) DPSet(row, &ArcFolderKey, folder = [[ArcFolderIcon alloc] initWithFrame:NSZeroRect]);
    if (folder.superview != row) [row addSubview:folder positioned:NSWindowAbove relativeTo:icons];
    NSRect place = NSMakeRect(NSMidX(icons.frame) - 8.5, NSMidY(icons.frame) - 8.5, 17, 17);
    if (!NSEqualRects(folder.frame, place)) DPWithoutAnimation(^{ folder.frame = place; });
    // Dia's plain folder is drawn larger than its box; a chosen symbol isn't.
    NSImage *image = symbol.image;
    // A cell that now shows another folder takes its state at once.
    NSString *title = label.stringValue;
    BOOL sameFolder = [DPGet(folder, &ArcTitleKey) isEqual:title];
    DPSet(folder, &ArcTitleKey, title);
    [folder showGlyph:image && image.size.width < 20 ? image : nil theme:theme state:ArcFolderIsOpen(chevron) ? ArcFolderOpen : ArcFolderClosed animated:sameFolder];
}

static void ArcFolder_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcFolder_layout, self);
    ArcStyleFolder(self);
}

static void ArcFolder_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcFolder_updateLayer, self);
    ArcStyleFolder(self);
}

// Opening a folder changes the list's layout, but not always the folder's own.
void ArcFoldersChanged(NSView *list) {
    static char pending;
    if (!ArcSidebarIn(list.window) || DPGet(list, &pending)) return;
    DPSet(list, &pending, @YES);
    __weak NSView *weak = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSView *rows = weak;
        if (!rows) return;
        DPSet(rows, &pending, nil);
        for (NSView *cell in rows.subviews)
            DPFindView(cell, ^BOOL(NSView *view) {
                if (!DPIsKind(view, DPDiaTabGroupCell)) return NO;
                ArcStyleFolder(view);
                return YES;
            });
    });
}

#pragma mark Section headers

static NSColor *ArcSelectedFill(ArcTheme *theme) {
    return theme.dark ? [NSColor colorWithDisplayP3Red:0.98 green:0.984 blue:1 alpha:0.2] : [NSColor colorWithWhite:1 alpha:0.85];
}

// The selected tab's card, as Arc draws it. It sits inside Dia's, which shows and hides it.
@interface ArcRowCard : NSView
@property (strong) CALayer *fill;
@end
@implementation ArcRowCard
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _fill = [CALayer layer];
    _fill.cornerRadius = 12;
    _fill.cornerCurve = kCACornerCurveContinuous;
    _fill.shadowOpacity = 1;
    _fill.shadowRadius = 1;
    _fill.shadowOffset = CGSizeMake(0, -1);
    [self.layer addSublayer:_fill];
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)layout {
    [super layout];
    [self refresh];
}
- (void)refresh {
    ArcTheme *theme = ArcThemeFor(self.window);
    DPWithoutAnimation(^{
        self.fill.frame = self.bounds;
        self.fill.backgroundColor = ArcSelectedFill(theme).CGColor;
        self.fill.shadowColor = [NSColor colorWithWhite:0 alpha:theme.dark ? 0 : 0.2].CGColor;
        self.fill.opacity = ArcDim(self.window) ? 0.5 : 1;
        CGPathRef path = CGPathCreateWithRoundedRect(self.bounds, MIN(12, NSWidth(self.bounds) / 2), MIN(12, NSHeight(self.bounds) / 2), NULL);
        self.fill.shadowPath = path;
        CGPathRelease(path);
    });
}
@end

static void ArcBlankLayer(CALayer *layer, BOOL blank) {
    NSArray *saved = DPGet(layer, &ArcBlankKey);
    if (blank) {
        if (saved && layer.mask == saved[0]) return;
        CALayer *empty = [CALayer layer];
        DPSet(layer, &ArcBlankKey, (layer.mask ? @[ empty, layer.mask ] : @[ empty ]));
        DPWithoutAnimation(^{ layer.mask = empty; });
    } else if (saved) {
        if (layer.mask == saved[0]) layer.mask = saved.count > 1 ? saved[1] : nil;
        DPSet(layer, &ArcBlankKey, nil);
    }
}

static void ArcStyleShape(NSView *shape) {
    ArcRowCard *card = DPGet(shape, &ArcShapeKey);
    BOOL on = ArcSidebarIn(shape.window);
    if (!on && !card) return;
    if (on && !card) DPSet(shape, &ArcShapeKey, card = [[ArcRowCard alloc] initWithFrame:shape.bounds]);
    if (on && card.superview != shape) [shape addSubview:card];
    for (CALayer *layer in shape.layer.sublayers.copy) if (layer != card.layer) ArcBlankLayer(layer, on);
    if (!on) {
        [card removeFromSuperview];
        DPSet(shape, &ArcShapeKey, nil);
        return;
    }
    if (!NSEqualRects(card.frame, shape.bounds)) card.frame = shape.bounds;
    [card refresh];
}

static void ArcShape_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcShape_layout, self);
    ArcStyleShape(self);
}

@interface ArcNewTabRow : NSView
@property (nonatomic) BOOL hovering;
@end

static NSHashTable<ArcNewTabRow *> *ArcNewTabRows;

@implementation ArcNewTabRow
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    self.accessibilityLabel = @"New Tab";
    if (!ArcNewTabRows) ArcNewTabRows = [NSHashTable weakObjectsHashTable];
    [ArcNewTabRows addObject:self];
    self.wantsLayer = YES;
    return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; self.needsDisplay = YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
// Open on mouse down, without animating the row underneath the bar.
- (void)mouseDown:(NSEvent *)event { [self accessibilityPerformPress]; }
- (BOOL)accessibilityPerformPress { return ArcPressShortcut(self.window, @"New Tab"); }
- (void)drawRect:(NSRect)dirty {
    ArcTheme *theme = ArcThemeFor(self.window);
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds), middle = height / 2;
    BOOL open = ArcBarIsNewTab(self.window);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(8, middle - 18, width - 16, 36) xRadius:12 yRadius:12];
    if (open) {
        CGContextRef context = NSGraphicsContext.currentContext.CGContext;
        [NSGraphicsContext saveGraphicsState];
        CGContextSetAlpha(context, ArcDim(self.window) ? 0.5 : 1);
        CGContextBeginTransparencyLayer(context, NULL);
        if (!theme.dark) {
            [NSGraphicsContext saveGraphicsState];
            NSBezierPath *outside = [NSBezierPath bezierPathWithRect:self.bounds];
            [outside appendBezierPath:shape];
            outside.windingRule = NSWindingRuleEvenOdd;
            [outside addClip];
            NSShadow *shadow = [NSShadow new];
            shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.2];
            shadow.shadowBlurRadius = 2;  // Twice the layer radius Arc uses.
            shadow.shadowOffset = NSMakeSize(0, -1);
            [shadow set];
            [NSColor.blackColor setFill];
            [shape fill];
            [NSGraphicsContext restoreGraphicsState];
            [[NSColor colorWithWhite:0 alpha:0.2] setFill];
            [shape fill];
        }
        [ArcSelectedFill(theme) setFill];
        [shape fill];
        CGContextEndTransparencyLayer(context);
        [NSGraphicsContext restoreGraphicsState];
    } else if (self.hovering) {
        [theme.wash setFill];
        [shape fill];
    }
    [open ? theme.title : [theme ink:0.5 dark:0.5] setStroke];
    NSBezierPath *plus = [NSBezierPath bezierPath];
    plus.lineWidth = 1.6;
    plus.lineCapStyle = NSLineCapStyleRound;
    [plus moveToPoint:NSMakePoint(20.5, middle)]; [plus lineToPoint:NSMakePoint(31.5, middle)];
    [plus moveToPoint:NSMakePoint(26, middle - 5.5)]; [plus lineToPoint:NSMakePoint(26, middle + 5.5)];
    [plus stroke];
    NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:14], NSForegroundColorAttributeName: open ? theme.title : [theme ink:0.3 dark:0.45]};
    NSSize size = [@"New Tab" sizeWithAttributes:style];
    [@"New Tab" drawAtPoint:NSMakePoint(44.5, middle - size.height / 2) withAttributes:style];
}
@end

// The line between pinned tabs and the rest. Dia's "Clear" shows at its end, as in Arc, and the line makes room.
@interface ArcDivider : NSView
@end
@implementation ArcDivider
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { dispatch_async(dispatch_get_main_queue(), ^{ self.needsDisplay = YES; }); }
- (void)mouseExited:(NSEvent *)event { dispatch_async(dispatch_get_main_queue(), ^{ self.needsDisplay = YES; }); }
- (void)drawRect:(NSRect)dirty {
    CGFloat end = NSWidth(self.bounds) - 18;
    for (NSView *sub in self.superview.subviews)
        if (strstr(object_getClassName(sub), "SectionHeaderButton") && !sub.hidden && sub.alphaValue > 0.01) end = MIN(end, NSMinX(sub.frame) - 4);
    [[ArcThemeFor(self.window) ink:0.15 dark:0.15] setFill];
    NSRectFillUsingOperation(NSMakeRect(18, 8, MAX(0, end - 18), 1 / MAX(1, self.window.backingScaleFactor)), NSCompositingOperationSourceOver);
}
@end

void ArcRedrawNewTabRows(void) {
    for (NSView *row in ArcNewTabRows.allObjects) row.needsDisplay = YES;
}

static void ArcStyleHeader(NSView *header) {
    BOOL on = ArcSidebarIn(header.window);
    NSTextField *label = nil;
    NSView *chevron = nil, *firstButton = nil;
    for (NSView *sub in header.subviews) {
        if (!label && [sub isKindOfClass:NSTextField.class]) label = (NSTextField *)sub;
        else if (!chevron && [sub isKindOfClass:NSImageView.class]) chevron = sub;
        else if (!firstButton && strstr(object_getClassName(sub), "SectionHeaderButton")) firstButton = sub;
    }
    if (!label || (!on && !DPGet(header, &ArcTitleKey))) return;
    NSString *dia = DPDiaValue(header, &ArcTitleKey, label.stringValue);
    ArcNewTabRow *row = DPGet(header, &ArcNewTabKey);
    ArcDivider *divider = DPGet(header, &ArcDividerKey);
    BOOL pinned = [dia isEqualToString:@"Pinned"], recents = [dia isEqualToString:@"Recents"];
    if (!on || !(pinned || recents)) {
        if (![label.stringValue isEqualToString:dia]) label.stringValue = dia;
        ArcHide(label, NO);
        ArcHide(chevron, NO);
        for (NSView *sub in header.subviews) ArcShift(sub, &ArcRaiseKey, NO, nil);
        DPSet(header, &ArcTitleKey, nil);
        [row removeFromSuperview];
        [divider removeFromSuperview];
        DPSet(header, &ArcNewTabKey, nil);
        DPSet(header, &ArcDividerKey, nil);
        return;
    }
    ArcTheme *theme = ArcThemeFor(header.window);
    NSString *ours = pinned ? (ArcSpaceName(header.window) ?: dia) : dia;
    DPOverride(header, &ArcTitleKey, dia, ours);
    if (![label.stringValue isEqualToString:ours]) label.stringValue = ours;
    ArcHide(chevron, YES);
    // Arc's sections don't fold, and nothing here would unfold one again.
    if ([DPSwiftValue(header, @"isCollapsed") boolValue] && !DPGet(header, &ArcOpenedKey) && [header respondsToSelector:NSSelectorFromString(@"handleDisclosureButtonClick")]) {
        DPSet(header, &ArcOpenedKey, @YES);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ArcSidebarIn(header.window) && [DPSwiftValue(header, @"isCollapsed") boolValue])
                ((void (*)(id, SEL))objc_msgSend)(header, NSSelectorFromString(@"handleDisclosureButtonClick"));
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DPSet(header, &ArcOpenedKey, nil); });
    }
    // Arc's first row starts 8 points lower than Dia's while the title stays, so the list moves down and the title back up.
    // The buttons at the end of the row ("Clear") line up with the title, or with the divider.
    CGFloat up = 6.5, height = NSHeight(header.bounds);
    for (NSView *sub in header.subviews)
        if (strstr(object_getClassName(sub), "SectionHeaderButton")) ArcShift(sub, &ArcRaiseKey, YES, ^NSRect(NSRect from) {
            if (pinned) return NSOffsetRect(from, 0, header.flipped ? -up : up);
            CGFloat middle = height > 50 ? 8 : 20;
            from.origin.y = round((header.flipped ? middle : height - middle) - NSHeight(from) / 2);
            return from;
        });
    if (pinned) {
        ArcHide(label, NO);
        ArcShift(label, &ArcRaiseKey, YES, ^NSRect(NSRect from) { return NSOffsetRect(from, -1, header.flipped ? -up : up); });
        label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        label.textColor = [theme ink:0.45 dark:0.45];
        [row removeFromSuperview];
        [divider removeFromSuperview];
        DPSet(header, &ArcNewTabKey, nil);
        DPSet(header, &ArcDividerKey, nil);
        return;
    }
    ArcHide(label, YES);
    if (!row) DPSet(header, &ArcNewTabKey, row = [[ArcNewTabRow alloc] initWithFrame:NSZeroRect]);
    if (row.superview != header) [header addSubview:row positioned:firstButton ? NSWindowBelow : NSWindowAbove relativeTo:firstButton];
    if (!divider) DPSet(header, &ArcDividerKey, divider = [[ArcDivider alloc] initWithFrame:NSZeroRect]);
    if (divider.superview != header) [header addSubview:divider positioned:NSWindowBelow relativeTo:row];
    // Until the list has made room for the divider, the header is only as tall as New Tab.
    CGFloat tall = MIN(41, height), width = NSWidth(header.bounds);
    NSRect bottom = NSMakeRect(0, header.flipped ? height - tall : 0, width, tall);
    if (!NSEqualRects(row.frame, bottom)) row.frame = bottom;
    divider.hidden = height < 41 + ArcDividerHeight - 1;
    divider.frame = NSMakeRect(0, header.flipped ? 0 : height - ArcDividerHeight, width, ArcDividerHeight);
    row.needsDisplay = divider.needsDisplay = YES;
    ArcNoteNewTabHeader(header);
}

// Dia's header takes every click for folding the section. New Tab and the end buttons get theirs back.
static NSView *ArcHeader_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    NSView *hit = DPCallOriginal(ArcHeader_hitTest, self, point);
    NSView *row = DPGet(self, &ArcNewTabKey);
    if (!ArcSidebarIn(self.window) || !DPGet(self, &ArcTitleKey)) return hit;
    for (NSView *v = hit; v && v != self; v = v.superview) if (strstr(object_getClassName(v), "SectionHeaderButton")) return hit;
    NSPoint inside = [self convertPoint:point fromView:self.superview];
    if (row.superview == self && NSPointInRect(inside, row.frame)) return row;
    return NSPointInRect(inside, self.bounds) ? self : nil;
}

static void ArcHeader_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcHeader_layout, self);
    ArcStyleHeader(self);
    if (!ArcSidebarIn(self.window)) return;
    for (NSView *v = self.superview; v; v = v.superview)
        if (DPIsKind(v, DPDiaTabList)) { v.needsLayout = YES; break; }
}

#pragma mark Favorite tiles and row cards, inset 8 points like Arc's

static const CGFloat ArcTileHeight = 47, ArcTileGap = 8;

static NSRect ArcTileFrame(NSView *tile, NSRect dia) {
    CGFloat width = NSWidth(tile.superview.bounds), w = NSWidth(dia);
    if (w < 10 || width < 60 || fabs(NSHeight(dia) - 41) > 1) return dia;
    NSInteger columns = MAX(1, lround((width - 6) / (w + 6)));
    CGFloat step = (width - 6) / columns;
    NSInteger column = lround((NSMinX(dia) - 6) / step), row = lround(NSMinY(dia) / 47);
    // A tile being dragged is off the grid and keeps Dia's position.
    if (fabs(NSMinX(dia) - 6 - column * step) > 1.5 || fabs(NSMinY(dia) - row * 47) > 1.5) return dia;
    CGFloat ours = (width - 2 * 8 - (columns - 1) * ArcTileGap) / columns;
    return NSMakeRect(round((8 + column * (ours + ArcTileGap)) * 2) / 2, row * (ArcTileHeight + ArcTileGap), round(ours * 2) / 2, ArcTileHeight);
}

static void ArcTile_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (ArcSidebarIn(self.window) && DPIsKind(self.superview, "TabSurface.TabDockView")) {
        NSArray *saved = DPGet(self, &ArcTileKey);
        if (![saved.lastObject isEqual:[NSValue valueWithRect:frame]]) {
            NSRect ours = ArcTileFrame(self, frame);
            DPOverride(self, &ArcTileKey, [NSValue valueWithRect:frame], [NSValue valueWithRect:ours]);
            frame = ours;
        }
    }
    DPCallOriginal(ArcTile_setFrame, self, frame);
}

// Arc's corners are 12 points where Dia's are 10.
static void ArcRound(NSView *view) {
    BOOL on = ArcSidebarIn(view.window);
    if (!on && !DPGet(view, &ArcRadiusKey)) return;
    if (on && view.layer.cornerRadius != 10) return;
    DPSet(view, &ArcRadiusKey, on ? @YES : nil);
    DPWithoutAnimation(^{ view.layer.cornerRadius = on ? 12 : 10; });
}

@interface ArcTileRing : NSView
@end
@implementation ArcTileRing
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

// Arc paints the showing favorite 80% white (45% in a dark space) instead of the usual tint. Ours goes over that tint, so it makes up for it.
static CGFloat ArcTileWhite(BOOL dark, BOOL dim) {
    CGFloat white = (dark ? 0.45 : 0.8) * (dim ? 0.5 : 1);
    return 1 - (dark ? 1.11 : 0.69) * (1 - white);
}

// The favorite that's showing gets a lighter fill and a 2 point ring.
static void ArcStyleTile(NSView *tile) {
    BOOL on = ArcSidebarIn(tile.window) && DPIsKind(tile.superview, "TabSurface.TabDockView");
    NSView *card = DPSubview(tile, "ARCUI.FlippedView");
    ArcTileRing *ring = DPGet(tile, &ArcRingKey);
    if (!card) return;
    ArcRound(card);
    NSView *outline = nil;
    for (NSView *sub in card.subviews) {
        if (sub.layer.cornerRadius >= 10) ArcRound(sub);
        if (strstr(object_getClassName(sub), "SelectionOutlineView")) outline = sub;
    }
    // Arc's favorites have no shadow.
    for (NSView *sub in tile.subviews) if (strstr(object_getClassName(sub), "DockItemShadowView")) ArcHide(sub, on);
    BOOL dim = ArcDim(tile.window);
    // In front, both apps ring the favorite with its own icon's colors. Behind other windows Arc's ring is grey.
    if (outline) ArcHide(outline, on && dim);
    if (!on || !DPStateSelected(DPTabState(tile))) {
        [ring removeFromSuperview];
        DPSet(tile, &ArcRingKey, nil);
        return;
    }
    if (!ring) {
        DPSet(tile, &ArcRingKey, ring = [ArcTileRing new]);
        ring.wantsLayer = YES;
        ring.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
    if (ring.superview != card) [card addSubview:ring positioned:NSWindowBelow relativeTo:nil];
    ring.frame = card.bounds;
    ArcTheme *theme = ArcThemeFor(tile.window);
    DPWithoutAnimation(^{
        ring.layer.cornerRadius = 12;
        ring.layer.cornerCurve = kCACornerCurveContinuous;
        ring.layer.borderWidth = dim || !outline ? 2 : 0;
        ring.layer.borderColor = [theme ink:0.15 dark:0.15].CGColor;
        ring.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:ArcTileWhite(theme.dark, dim)].CGColor;
    });
}

static void ArcTile_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcTile_layout, self);
    ArcStyleTile(self);
}

void ArcRestyleTiles(void) {
    if (ArcSidebar.on) for (NSView *tile in DPFindViews(DPDiaPinnedTab)) ArcStyleTile(tile);
}

static void ArcStyleCard(NSView *background) {
    CGFloat width = NSWidth(background.bounds);
    for (NSView *sub in background.subviews) {
        if (strstr(object_getClassName(sub), "TabShapeView")) {
            static Class hooked;
            if (hooked != sub.class) DPHookClass(hooked = sub.class, @selector(layout), (IMP)ArcShape_layout);
            ArcStyleShape(sub);
        }
        NSRect dia = [DPDiaValue(sub, &ArcCardKey, [NSValue valueWithRect:sub.frame]) rectValue];
        if (fabs(NSMinX(dia) - 6) > 0.6 || fabs(NSWidth(dia) - (width - 12)) > 0.6) continue;
        // 36 points tall in a 41 point row.
        ArcShift(sub, &ArcCardKey, ArcSidebarIn(sub.window), ^NSRect(NSRect from) { return NSInsetRect(from, 2, MAX(0, (NSHeight(from) - 36) / 2)); });
        ArcRound(sub);
    }
}

static void ArcCard_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcCard_layout, self);
    ArcStyleCard(self);
}

#pragma mark Dia's own New Tab row, under the list

static BOOL ArcHasNewTabRow(NSView *list) {
    return ArcSidebarIn(list.window) && DPFindView(list, ^BOOL(NSView *v) { return [v isKindOfClass:ArcNewTabRow.class]; }) != nil;
}

// Dia's button is hidden for as long as the list has a Recents section. That section's header, with our row in it,
// is taken out of the list while it's scrolled away.
static BOOL ArcReplacesNewTab(NSView *list) {
    if (!ArcSidebarIn(list.window)) return NO;
    NSCollectionView *rows = (NSCollectionView *)DPFindView(list, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTabListCollection); });
    NSNumber *sections = [rows isKindOfClass:NSCollectionView.class] ? @(rows.numberOfSections) : nil;
    BOOL found = ArcHasNewTabRow(list);
    if (found && sections) DPSet(list, &ArcSectionsKey, sections);
    return found || (sections && [DPGet(list, &ArcSectionsKey) isEqual:sections]);
}

static void ArcStyleNewTab(NSView *view) {
    for (NSView *list = view.superview; list; list = list.superview)
        if (DPIsKind(list, DPDiaTabList)) return ArcHide(view, ArcReplacesNewTab(list));
}

static void ArcNewTab_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcNewTab_layout, self);
    ArcStyleNewTab(self);
    if (ArcSidebarIn(self.window) && DPIsKind(self, DPDiaNewTabButton)) ArcNoteNativeButton(self);
}

static void ArcStyleList(NSView *list) {
    NSView *sticky = nil, *scroll = nil;
    for (NSView *sub in list.subviews) {
        if ([sub isKindOfClass:NSScrollView.class]) scroll = sub;
        else if (strstr(object_getClassName(sub), "NewTabStickyView")) sticky = sub;
    }
    // Dia puts its New Tab button below the list or, with a short list, in it as the last row.
    if (!scroll) return;
    BOOL ours = ArcReplacesNewTab(list), on = ArcSidebarIn(list.window);
    NSView *dock = DPSubview(list, "TabSurface.TabDockView");
    __block CGFloat extra = 0;
    if (dock && !dock.hidden) {
        ArcShift(dock, &ArcDockKey, on, ^NSRect(NSRect dia) {
            NSInteger rows = lround((NSHeight(dia) + 6) / 47);
            if (rows > 0) extra = rows * ArcTileHeight + (rows - 1) * ArcTileGap - NSHeight(dia);
            return NSMakeRect(NSMinX(dia), NSMinY(dia), NSWidth(dia), NSHeight(dia) + extra);
        });
        for (NSView *sub in list.subviews)
            if (sub != dock && NSHeight(sub.frame) <= 1.5 && NSMinY(sub.frame) < NSMaxY(dock.frame) + 20)
                ArcShift(sub, &ArcLineKey, on, ^NSRect(NSRect dia) { return NSOffsetRect(dia, 0, extra); });
    }
    ArcHide(sticky, ours);
    DPFindView(list, ^BOOL(NSView *v) { if (DPIsKind(v, DPDiaNewTabButton)) ArcHide(v, ours); return NO; });
    ArcShift(scroll, &ArcListKey, on, ^NSRect(NSRect dia) {
        CGFloat top = NSMinY(dia) + extra + 8, bottom = ours ? MAX(NSMaxY(dia), NSHeight(list.bounds) - 3) : NSMaxY(dia);
        return NSMakeRect(NSMinX(dia), top, NSWidth(dia), MAX(0, bottom - top));
    });
    NSView *cell = DPFindView(list, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaNewTabButton); });
    ArcStyleLabel(ArcLabelIn(cell), ArcNewText);
}

static void ArcList_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcList_layout, self);
    ArcStyleList(self);
}

static NSView *ArcNewTab_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    return ArcSidebarIn(self.window) && ArcIsHidden(self) ? nil : DPCallOriginal(ArcNewTab_hitTest, self, point);
}

#pragma mark Footer

static NSImage *ArcEmoji(NSString *emoji, BOOL grey) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSString *key = [NSString stringWithFormat:@"%d%@", grey, emoji];
    NSImage *image = [cache objectForKey:key];
    if (image) return image;
    NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:12.5]};
    NSSize size = [emoji sizeWithAttributes:style];
    size = NSMakeSize(ceil(size.width), ceil(size.height));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width * 3 pixelsHigh:size.height * 3 bitsPerSample:8
                                                               samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = size;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [emoji drawAtPoint:NSZeroPoint withAttributes:style];
    [NSGraphicsContext restoreGraphicsState];
    if (grey) {
        unsigned char *data = rep.bitmapData;
        for (NSInteger y = 0; y < rep.pixelsHigh; y++)
            for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                unsigned char *p = data + y * rep.bytesPerRow + x * 4;
                p[0] = p[1] = p[2] = (unsigned char)(0.3 * p[0] + 0.59 * p[1] + 0.11 * p[2]);
            }
    }
    image = [[NSImage alloc] initWithSize:size];
    [image addRepresentation:rep];
    [cache setObject:image forKey:key];
    return image;
}

static NSArray<NSView *> *ArcItems(NSView *switcher) {
    NSMutableArray *items = [NSMutableArray new];
    for (NSView *sub in switcher.subviews) if (DPIsKind(sub, DPDiaSpaceSwitcherItem)) [items addObject:sub];
    return items;
}

static NSRect ArcItemFrame(NSView *item, NSRect dia) {
    NSView *switcher = item.superview;
    NSUInteger count = ArcItems(switcher).count;
    CGFloat step = NSWidth(dia), width = NSWidth(switcher.bounds);
    if (!count || step <= 0 || step > 20) return dia;
    CGFloat index = round((NSMinX(dia) - (width - step * count) / 2) / step), pitch = MIN(34, width / count);
    return NSMakeRect(width / 2 + (index - count / 2.0) * pitch, NSMinY(dia), pitch, NSHeight(dia));
}

static void ArcItem_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (ArcSidebarIn(self.window) && DPIsKind(self.superview, DPDiaSpaceSwitcher)) {
        NSArray *saved = DPGet(self, &ArcItemKey);
        if (![saved.lastObject isEqual:[NSValue valueWithRect:frame]]) {
            NSRect ours = ArcItemFrame(self, frame);
            DPOverride(self, &ArcItemKey, [NSValue valueWithRect:frame], [NSValue valueWithRect:ours]);
            frame = ours;
        }
    }
    DPCallOriginal(ArcItem_setFrame, self, frame);
}

static NSColor *ArcPlate(ArcTheme *theme) { return [theme ink:0.071 dark:0.077]; }

static CABasicAnimation *ArcItemScale(NSView *item, CGFloat scale) {
    CGFloat w = NSWidth(item.bounds) / 2, h = NSHeight(item.bounds) / 2;
    CATransform3D to = CATransform3DTranslate(CATransform3DScale(CATransform3DTranslate(item.layer.transform, w, h, 0), scale, scale, 1), -w, -h, 0);
    CABasicAnimation *press = [CABasicAnimation animationWithKeyPath:@"transform"];
    press.fromValue = [NSValue valueWithCATransform3D:(item.layer.presentationLayer ?: item.layer).transform];
    press.toValue = [NSValue valueWithCATransform3D:to];
    press.duration = 0.13;
    press.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.215 :0.61 :0.355 :1];
    if (scale < 1) { press.fillMode = kCAFillModeForwards; press.removedOnCompletion = NO; }
    return press;
}

// Arc's space icon shrinks a little while it's held.
static void ArcItem_mouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    if (!ArcSidebarIn(self.window) || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) { DPCallOriginal(ArcItem_mouseDown, self, event); return; }
    __weak NSView *item = self;
    __block id monitor = nil;
    void (^release)(void) = ^{
        if (!monitor) return;
        [NSEvent removeMonitor:monitor];
        monitor = nil;
        NSView *view = item;
        if (view) [view.layer addAnimation:ArcItemScale(view, 1) forKey:@"arcPress"];
    };
    monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *up) { release(); return up; }];
    [self.layer addAnimation:ArcItemScale(self, 0.95) forKey:@"arcPress"];
    DPCallOriginal(ArcItem_mouseDown, self, event);
    if (!(NSEvent.pressedMouseButtons & 1)) release();
}

static void ArcStyleItem(NSView *item) {
    BOOL on = ArcSidebarIn(item.window);
    NSImageView *emoji = DPGet(item, &ArcEmojiKey);
    ArcRowWash *wash = DPGet(item, &ArcWashKey);
    if (!on && !DPGet(item, &ArcItemKey)) return;
    NSView *dot = nil;
    for (NSView *sub in item.subviews) if (sub.class == NSView.class) { dot = sub; break; }
    ArcTheme *current = ArcThemeFor(item.window), *own = [ArcTheme named:item.accessibilityLabel dark:NO];
    BOOL selected = [DPSwiftValue(item, @"isSelected") boolValue];
    // The hover square is taller than Dia's strip, which cuts off what sticks out.
    NSView *strip = item;
    while (strip && !DPIsKind(strip, DPDiaSpaceSwitcher)) strip = strip.superview;
    if (strip.clipsToBounds == on) strip.clipsToBounds = !on;
    if (strip.layer.masksToBounds == on) strip.layer.masksToBounds = !on;
    if (!on) {
        ArcShift(item, &ArcItemKey, NO, nil);
        dot.alphaValue = 1;
        dot.layer.cornerRadius = 3;
        [emoji removeFromSuperview];
        DPSet(item, &ArcEmojiKey, nil);
        [wash removeFromSuperview];
        DPSet(item, &ArcWashKey, nil);
        item.needsLayout = YES;
        item.needsDisplay = YES;
        return;
    }
    // The square behind the icon, and the icon in color, while the mouse is over it.
    if (!wash) {
        DPSet(item, &ArcWashKey, wash = [[ArcRowWash alloc] initWithFrame:NSZeroRect]);
        wash.radius = 6;
        __weak NSView *weak = item;
        wash.changed = ^{ if (weak) ArcStyleItem(weak); };
    }
    if (wash.superview != item) [item addSubview:wash positioned:NSWindowBelow relativeTo:nil];
    NSRect square = NSMakeRect(NSMidX(item.bounds) - MIN(32, NSWidth(item.bounds)) / 2, NSMidY(item.bounds) - 16, MIN(32, NSWidth(item.bounds)), 32);
    if (!NSEqualRects(wash.frame, square)) wash.frame = square;
    NSColor *plate = ArcPlate(current);
    if (![wash.color isEqual:plate]) { wash.color = plate; wash.needsDisplay = YES; }
    BOOL lit = wash.hovering;
    ArcShift(dot, &ArcDotKey, YES, ^NSRect(NSRect dia) { return NSMakeRect(NSMidX(item.bounds) - 4, NSMidY(item.bounds) - 4, 8, 8); });
    DPWithoutAnimation(^{
        dot.layer.cornerRadius = 4;
        dot.layer.backgroundColor = (selected ? [current ink:0.3 dark:0.45] : lit ? [current ink:0.21 dark:0.315] : [current ink:0.15 dark:0.2]).CGColor;
    });
    dot.alphaValue = own.icon ? 0 : 1;
    if (!own.icon) {
        [emoji removeFromSuperview];
        DPSet(item, &ArcEmojiKey, nil);
        return;
    }
    if (!emoji) {
        emoji = [NSImageView new];
        emoji.imageScaling = NSImageScaleNone;
        DPSet(item, &ArcEmojiKey, emoji);
    }
    if (emoji.superview != item) [item addSubview:emoji];
    emoji.image = ArcEmoji(own.icon, !selected && !lit);
    emoji.alphaValue = selected ? 1 : lit ? 0.7 : 0.4;
    emoji.frame = item.bounds;
}

static void ArcItem_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcItem_layout, self);
    ArcStyleItem(self);
}

static void ArcItem_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcItem_updateLayer, self);
    ArcStyleItem(self);
    if (![DPSwiftValue(self, @"isSelected") boolValue]) return;
    NSWindow *window = self.window;
    static char lastKey;
    if (!window || [DPGet(window, &lastKey) isEqual:self.accessibilityLabel]) return;
    DPSet(window, &lastKey, self.accessibilityLabel);
    dispatch_async(dispatch_get_main_queue(), ^{ ArcRestyleWindow(window); });
}

// Arc's box with things flying out of it.
static NSImage *ArcArchiveImage(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(14, 17) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor set];
        NSBezierPath *box = [NSBezierPath bezierPath];
        [box moveToPoint:NSMakePoint(2.2, 7.6)];
        [box appendBezierPathWithArcFromPoint:NSMakePoint(13.2, 7.6) toPoint:NSMakePoint(13.2, 16.6) radius:1];
        [box appendBezierPathWithArcFromPoint:NSMakePoint(13.2, 16.6) toPoint:NSMakePoint(1.2, 16.6) radius:2.4];
        [box appendBezierPathWithArcFromPoint:NSMakePoint(1.2, 16.6) toPoint:NSMakePoint(1.2, 7.6) radius:2.4];
        [box appendBezierPathWithArcFromPoint:NSMakePoint(1.2, 7.6) toPoint:NSMakePoint(2.2, 7.6) radius:1];
        [box closePath];
        [box appendBezierPathWithRoundedRect:NSMakeRect(5.1, 8.5, 4.3, 2.2) xRadius:1 yRadius:1];
        box.windingRule = NSWindingRuleEvenOdd;
        [box fill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(8.2, 0.1, 2.1, 2.1)] fill];
        const NSPoint hat[] = {{0.7, 5.3}, {3.1, 4.6}, {3.7, 1.9}, {4.5, 1.8}, {5.7, 4.0}, {8.4, 3.9}, {7.7, 5.4}}, chip[] = {{11.5, 3.6}, {13.2, 5.1}, {11.2, 5.6}};
        for (int i = 0; i < 2; i++) {
            NSBezierPath *path = [NSBezierPath bezierPath];
            [path appendBezierPathWithPoints:(NSPointArray)(i ? chip : hat) count:i ? 3 : 7];
            [path closePath];
            path.lineWidth = 1;
            path.lineJoinStyle = NSLineJoinStyleRound;
            [path fill];
            [path stroke];
        }
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = @"Library";
    return image;
}

@interface ArcFooterButtons : NSObject
@property (strong) ArcButton *archive, *add;
@end
@implementation ArcFooterButtons
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _archive = ArcMakeLibraryButton(ArcArchiveImage());
    _add = [ArcButton symbol:@"plus" size:17 tip:@"New…" target:self action:@selector(menu:)];
    return self;
}
- (void)menu:(ArcButton *)sender {
    NSMenu *menu = [NSMenu new];
    [menu addItem:DPMenuItem(@"New Tab", ^{ ArcPressShortcut(sender.window, @"New Tab"); })];
    for (NSString *title in @[ @"New Window", @"New Incognito Window" ]) [menu addItem:DPMenuItem(title, ^{ ArcPerformMenuItem(title); })];
    [sender turn:YES];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, sender.flipped ? -6 : NSHeight(sender.bounds) + 6) inView:sender];
    [sender turn:NO];
}
@end

static void ArcStyleFooter(NSView *footer) {
    BOOL on = ArcSidebarIn(footer.window);
    ArcFooterButtons *buttons = DPGet(footer, &ArcFooterKey);
    NSView *switcher = DPSubview(footer, DPDiaSpaceSwitcher);
    // Arc centers these 25 points above the bottom of the window.
    ArcShift(switcher, &ArcSwitcherKey, on, ^NSRect(NSRect dia) {
        CGFloat bottom = footer.flipped ? NSHeight(footer.bounds) - NSMidY(dia) : NSMidY(dia);
        return NSOffsetRect(dia, 0, (footer.flipped ? -1 : 1) * (25 - bottom));
    });
    if (!on) {
        [buttons.archive removeFromSuperview];
        [buttons.add removeFromSuperview];
        DPSet(footer, &ArcFooterKey, nil);
        return;
    }
    if (!buttons) DPSet(footer, &ArcFooterKey, buttons = [ArcFooterButtons new]);
    CGFloat middle = switcher ? NSMidY(switcher.frame) : NSHeight(footer.bounds) / 2, width = NSWidth(footer.bounds);
    buttons.archive.frame = NSMakeRect(8, middle - 16, 32, 32);
    buttons.add.frame = NSMakeRect(width - 40, middle - 16, 32, 32);
    for (ArcButton *button in @[ buttons.archive, buttons.add ]) {
        if (button.superview != footer) [footer addSubview:button];
        [button restyle];
    }
}

static void ArcFooter_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(ArcFooter_layout, self);
    if (ArcSidebarIn(self.window) || DPGet(self, &ArcFooterKey)) ArcStyleFooter(self);
}

#pragma mark Patch

void ArcRestyleSidebar(NSWindow *window) {
    DPFindView(window.contentView.superview ?: window.contentView, ^BOOL(NSView *view) {
        if (DPIsKind(view, DPDiaTabContentView)) ArcStyleTab(view);
        else if (DPIsKind(view, DPDiaTabGroupCell)) ArcStyleFolder(view);
        else if (DPIsKind(view, "TabList.TabListSectionHeaderView")) ArcStyleHeader(view);
        else if (DPIsKind(view, DPDiaTabList)) ArcStyleList(view);
        else if (DPIsKind(view, DPDiaPinnedTab)) {
            ArcShift(view, &ArcTileKey, ArcSidebarIn(window), ^NSRect(NSRect dia) { return ArcTileFrame(view, dia); });
            ArcStyleTile(view);
        }
        else if (DPIsKind(view, DPDiaTabBackground)) ArcStyleCard(view);
        else if (DPIsKind(view, DPDiaSpaceSwitcherItem)) ArcStyleItem(view);
        else if (DPIsKind(view, DPDiaSidebarFooter)) ArcStyleFooter(view);
        return NO;
    });
}

void ArcRestyleActive(void) {
    for (ArcButton *button in DPFindAllViews("ArcButton")) [button restyle];
    if (!ArcSidebar.on) return;
    for (ArcRowCard *card in DPFindAllViews("ArcRowCard")) [card refresh];
    ArcRedrawNewTabRows();
    ArcRestyleTiles();
}

static void ArcInstallSidebar(void) {
    ArcInstallShared();
    DPHook(DPDiaTabContentView, @selector(layout), (IMP)ArcTabContent_layout);
    DPHook(DPDiaTabGroupCell, @selector(layout), (IMP)ArcFolder_layout);
    DPHook(DPDiaTabGroupCell, @selector(updateLayer), (IMP)ArcFolder_updateLayer);
    DPHook(DPDiaFeatheredLabel, @selector(setFrame:), (IMP)ArcLabel_setFrame);
    DPHook("ARCUI.FlippedView", @selector(setFrame:), (IMP)ArcIcons_setFrame);
    DPHook(DPDiaFeatheredLabel, @selector(setTextColor:), (IMP)ArcLabel_setTextColor);
    DPHook("_TtC7TabList24TabListSectionHeaderView", @selector(layout), (IMP)ArcHeader_layout);
    DPHook("_TtC7TabList24TabListSectionHeaderView", @selector(hitTest:), (IMP)ArcHeader_hitTest);
    ArcInstallList();
    ArcInstallLibrary();
    DPHook(DPDiaTabList, @selector(layout), (IMP)ArcList_layout);
    DPHook(DPDiaNewTabButton, @selector(hitTest:), (IMP)ArcNewTab_hitTest);
    DPHook(DPDiaNewTabButton, @selector(layout), (IMP)ArcNewTab_layout);
    DPHook("_TtC7TabList16NewTabStickyView", @selector(layout), (IMP)ArcNewTab_layout);
    DPHook(DPDiaSpaceSwitcherItem, @selector(setFrame:), (IMP)ArcItem_setFrame);
    DPHook(DPDiaSpaceSwitcherItem, @selector(layout), (IMP)ArcItem_layout);
    DPHook(DPDiaSpaceSwitcherItem, @selector(mouseDown:), (IMP)ArcItem_mouseDown);
    DPHook(DPDiaSpaceSwitcherItem, @selector(updateLayer), (IMP)ArcItem_updateLayer);
    DPHook(DPDiaPinnedTab, @selector(setFrame:), (IMP)ArcTile_setFrame);
    DPHook(DPDiaPinnedTab, @selector(layout), (IMP)ArcTile_layout);
    DPHook(DPDiaTabBackground, @selector(layout), (IMP)ArcCard_layout);
    DPHook(DPDiaSidebarFooter, @selector(layout), (IMP)ArcFooter_layout);
}

static void ArcApplySidebar(DPPatch *patch) {
    ArcApplyList();
    if (!ArcSidebar.on) [ArcLibraryFiles.shared stop];
    for (NSView *switcher in DPFindAllViews(DPDiaSpaceSwitcher)) switcher.needsLayout = YES;
    for (NSWindow *window in NSApp.windows) ArcRestyleSidebar(window);
    for (NSView *header in DPFindAllViews(DPDiaSidebarHeader)) header.needsLayout = YES;
    for (NSView *list in DPFindAllViews(DPDiaTabList)) list.needsLayout = YES;
}

DP_PATCH(ArcSidebar) {
    .key = @"arcSidebar",
    .defaultOn = NO,
    .order = 2,
    .title = @"Arc Sidebar",
    .detail = @"Arc’s folder icons, tab text, space title, New Tab divider and space icons at the bottom.",
    .symbol = @"sidebar.left",
    .tint = @"systemBlueColor",
    .section = @"Arc Look",
    .classes = DPClasses(DPDiaTabContentView, DPDiaTabGroupCell, DPDiaTabList, DPDiaSpaceSwitcherItem),
    .install = ArcInstallSidebar,
    .apply = ArcApplySidebar,
};
