// Arc's folder icon. The front panel tips forward and the back leans away as the folder opens.
// The shape, angles and shading are the ones in Arc's own folder view.
#import "ArcLook.h"

static CGFloat ArcPixel(CGFloat value, CGFloat scale) { return round(value * scale) / scale; }

@implementation ArcFolderIcon {
    CAShapeLayer *_back, *_front, *_backMask;
    CAGradientLayer *_backShade, *_frontShade;
    CALayer *_frontBox, *_mark;
    NSImage *_glyph;
    ArcTheme *_theme;
    ArcFolderState _state;
    BOOL _ready;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    _back = [CAShapeLayer layer];
    _front = [CAShapeLayer layer];
    _backMask = [CAShapeLayer layer];
    _backShade = [CAGradientLayer layer];
    _frontShade = [CAGradientLayer layer];
    _frontBox = [CALayer layer];
    _mark = [CALayer layer];
    NSColor *clear = [NSColor colorWithWhite:0 alpha:0];
    _backShade.colors = @[ (id)clear.CGColor, (id)[NSColor colorWithWhite:0 alpha:0.36].CGColor ];
    _backShade.startPoint = CGPointMake(0, 0);
    _backShade.endPoint = CGPointMake(0.6, 1);
    _backShade.mask = _backMask;
    _frontShade.colors = @[ (id)clear.CGColor, (id)[NSColor colorWithWhite:0 alpha:0.15].CGColor ];
    _frontShade.startPoint = CGPointMake(0.1, 0);
    _frontShade.endPoint = CGPointMake(0.9, 1);
    _frontShade.masksToBounds = YES;
    _mark.contentsGravity = kCAGravityResizeAspect;
    [_back addSublayer:_backShade];
    [_frontBox addSublayer:_front];
    [_frontBox addSublayer:_frontShade];
    [_frontBox addSublayer:_mark];
    [self.layer addSublayer:_back];
    [self.layer addSublayer:_frontBox];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)layout {
    [super layout];
    DPWithoutAnimation(^{ [self place]; });
}

- (void)place {
    CGFloat scale = self.window.backingScaleFactor ?: 2, w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    if (w <= 0 || h <= 0) return;
    CGFloat r = round(w / 7), top = ArcPixel(h / 4, scale), dip = floor(top / 1.5), line = ArcPixel(1.25, scale);
    CGFloat x1 = ArcPixel(0.42 * w, scale), x2 = ArcPixel(0.58 * w, scale);
    CATransform3D lean = _back.transform, tip = _frontBox.transform;
    _back.transform = _frontBox.transform = CATransform3DIdentity;

    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, r, 0);
    CGPathAddLineToPoint(path, NULL, x1, 0);
    CGPathAddLineToPoint(path, NULL, x2, dip);
    CGPathAddLineToPoint(path, NULL, w - r, dip);
    CGPathAddArc(path, NULL, w - r, r + dip, r, -M_PI_2, 0, false);
    CGPathAddLineToPoint(path, NULL, w, h - r);
    CGPathAddArc(path, NULL, w - r, h - r, r, 0, M_PI_2, false);
    CGPathAddLineToPoint(path, NULL, r, h);
    CGPathAddArc(path, NULL, r, h - r, r, M_PI_2, M_PI, false);
    CGPathAddLineToPoint(path, NULL, 0, r);
    CGPathAddArc(path, NULL, r, r, r, M_PI, 3 * M_PI_2, false);
    CGPathCloseSubpath(path);
    _back.anchorPoint = _frontBox.anchorPoint = CGPointMake(0, 1);
    _back.frame = CGRectMake(0, 0, w, h);
    _back.path = _backMask.path = path;
    _back.lineWidth = _front.lineWidth = line;
    _back.lineJoin = kCALineJoinRound;
    _backShade.frame = _backMask.frame = _back.bounds;
    CGPathRelease(path);

    _frontBox.frame = CGRectMake(0, top, w, h - top);
    _front.frame = _frontShade.frame = _frontBox.bounds;
    CGPathRef rounded = CGPathCreateWithRoundedRect(_frontBox.bounds, r, r, NULL);
    _front.path = rounded;
    CGPathRelease(rounded);
    _frontShade.cornerRadius = r;
    CGFloat side = [self peeked] ? MIN(w, h - top) - 4 : MIN(w - 2.5, h - top - 2.5) - 1.5;
    _mark.bounds = CGRectMake(0, 0, side, side);
    _mark.position = CGPointMake(w / 2, (h - top) / 2);
    _back.transform = lean;
    _frontBox.transform = tip;
}

- (BOOL)peeked { return _state == ArcFolderPeekedOpen || _state == ArcFolderPeekedClosed; }

- (void)paint {
    NSColor *accent = _theme.accent;
    _back.strokeColor = _front.strokeColor = accent.CGColor;
    _front.fillColor = _theme.fill.CGColor;
    _back.fillColor = [_theme.fill blendedColorWithFraction:0.5 ofColor:accent].CGColor;
    CGFloat scale = self.window.backingScaleFactor ?: 2;
    NSImage *image = _glyph;
    if ([self peeked])
        image = [[NSImage imageWithSystemSymbolName:@"ellipsis" accessibilityDescription:nil]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightBold]];
    if (!image || !accent) { _mark.contents = nil; return; }
    NSImage *tinted = [NSImage imageWithSize:image.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [image drawInRect:rect];
        [accent set];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
        return YES;
    }];
    _mark.contentsScale = scale * 2;
    _mark.contents = [tinted layerContentsForContentsScale:scale * 2];
}

static CATransform3D ArcTilt(CGFloat shift, CGFloat turn, CGFloat tip) {
    CATransform3D t = CATransform3DIdentity;
    t.m34 = -1.0 / 350;
    t = CATransform3DTranslate(t, shift, 0, 0);
    t = CATransform3DRotate(t, turn * M_PI / 180, 0, 1, 0);
    return CATransform3DRotate(t, tip * M_PI / 180, 1, 0, 0);
}

- (void)pose {
    static const struct { CGFloat shift, turn, back, front; } poses[] = { { 0, 0, 0, 0 }, { 3, 32, 28, -30 }, { 1.5, 16, 14, -15 }, { 0, 0, 0, 0 } };
    BOOL open = _state == ArcFolderOpen || _state == ArcFolderPeekedOpen;
    _back.transform = ArcTilt(poses[_state].shift, poses[_state].turn, poses[_state].back);
    _frontBox.transform = ArcTilt(poses[_state].shift, poses[_state].turn, poses[_state].front);
    _frontShade.opacity = open ? 1 : 0;
    // The closed folder's faint shade is already in the back panel's color.
    _backShade.opacity = open ? 0.8 : 0;
}

- (void)showGlyph:(NSImage *)glyph theme:(ArcTheme *)theme state:(ArcFolderState)state animated:(BOOL)animated {
    BOOL same = _ready && glyph == _glyph && theme == _theme, moved = !_ready || state != _state;
    if (same && !moved) return;
    BOOL wasPeeked = [self peeked];
    _glyph = glyph;
    _theme = theme;
    _state = state;
    if (!same || wasPeeked != [self peeked]) DPWithoutAnimation(^{ [self paint]; [self place]; });
    if (moved) {
        [CATransaction begin];
        CATransaction.animationDuration = 0.25;
        CATransaction.disableActions = !animated || !_ready || !self.window || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        [self pose];
        [CATransaction commit];
    }
    _ready = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    DPWithoutAnimation(^{ [self place]; if (self->_theme) [self paint]; });
}
@end

// The plain rounded fill under a folder row while the mouse is over it.
@implementation ArcRowWash {
    BOOL _hovering, _forced;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    self.layer.cornerRadius = self.radius;
    self.layer.backgroundColor = (_hovering || _forced ? self.color : NSColor.clearColor).CGColor;
}
- (BOOL)hovering { return _hovering; }
- (void)setHovering:(BOOL)hovering {
    if (_hovering == hovering) return;
    _hovering = hovering;
    self.needsDisplay = YES;
    if (self.changed) self.changed();
}
- (BOOL)forced { return _forced; }
- (void)setForced:(BOOL)forced {
    if (_forced == forced) return;
    _forced = forced;
    self.needsDisplay = YES;
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; }
// Rows move under a still mouse when a folder opens, and no exit event comes for that.
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    NSWindow *window = self.window;
    if (!_hovering || !window) return;
    if (!NSPointInRect([self convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil], self.bounds)) self.hovering = NO;
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) self.hovering = NO;
}
@end
