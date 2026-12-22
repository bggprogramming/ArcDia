// Arc's small icon button: Back, Forward, Reload, the sidebar button and the two at the bottom of the sidebar.
// Sizes, colors and motion are the ones in Arc's own button style.
#import "ArcLook.h"

static const NSTimeInterval ArcFade = 0.1;

static CASpringAnimation *ArcSpring(NSString *key, double response, double damping) {
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:key];
    spring.mass = 1;
    spring.stiffness = pow(2 * M_PI / response, 2);
    spring.damping = 4 * M_PI * damping / response;
    spring.duration = spring.settlingDuration;
    return spring;
}

@implementation ArcButton {
    CALayer *_stage, *_plate, *_glyph;
    BOOL _hovering, _pressed;
    NSImage *_image;
    __weak id _buttonTarget;
    SEL _buttonAction;
}

+ (instancetype)symbol:(NSString *)name size:(CGFloat)size tip:(NSString *)tip target:(id)target action:(SEL)action {
    NSImage *image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:tip] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
    return [self image:image tip:tip target:target action:action];
}

+ (instancetype)image:(NSImage *)image tip:(NSString *)tip target:(id)target action:(SEL)action {
    ArcButton *button = [[self alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
    button->_buttonTarget = target;
    button->_buttonAction = action;
    button->_image = image;
    button.toolTip = button.accessibilityLabel = tip;
    button->_glyph = [button glyphFor:image];
    [button->_stage addSublayer:button->_glyph];
    return button;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    _enabled = YES;
    _stage = [CALayer layer];
    _plate = [CALayer layer];
    _plate.cornerRadius = 6;
    _plate.cornerCurve = kCACornerCurveContinuous;
    [_stage addSublayer:_plate];
    [self.layer addSublayer:_stage];
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)accessibilityPerformPress { if (self.enabled) [self send]; return self.enabled; }
- (BOOL)isAccessibilityEnabled { return self.enabled; }

// The picture is a mask over a plain color, so the color can fade.
- (CALayer *)glyphFor:(NSImage *)image {
    CALayer *glyph = [CALayer layer], *mask = [CALayer layer];
    CGFloat scale = self.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor ?: 2;
    NSSize size = image.size;
    glyph.bounds = mask.bounds = CGRectMake(0, 0, size.width, size.height);
    mask.position = CGPointMake(size.width / 2, size.height / 2);
    mask.contentsScale = scale;
    mask.contents = [image layerContentsForContentsScale:scale];
    glyph.mask = mask;
    glyph.backgroundColor = [self inkPressed:NO].CGColor;
    return glyph;
}

- (void)place {
    CGFloat scale = self.window.backingScaleFactor ?: 2;
    CGPoint middle = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
    _stage.bounds = _plate.frame = self.bounds;
    _stage.position = middle;
    CGSize size = _glyph.bounds.size;
    _glyph.position = CGPointMake(round((middle.x - size.width / 2) * scale) / scale + size.width / 2, round((middle.y - size.height / 2) * scale) / scale + size.height / 2);
}
- (void)layout { [super layout]; DPWithoutAnimation(^{ [self place]; }); }
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    if (!_image) return;
    DPWithoutAnimation(^{
        CALayer *fresh = [self glyphFor:self->_image];
        [self->_stage replaceSublayer:self->_glyph with:fresh];
        self->_glyph = fresh;
        [self place];
    });
}
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; _hovering = _pressed = NO; [self restyle]; }

- (NSColor *)inkPressed:(BOOL)pressed {
    ArcTheme *theme = ArcThemeFor(self.window);
    if (!self.enabled || ArcDim(self.window)) return [theme ink:0.22 dark:0.249];
    return pressed ? [theme ink:0.91 dark:0.923] : [theme ink:0.565 dark:0.592];
}

- (void)restyle { [self restyleOver:0]; }
- (void)restyleOver:(NSTimeInterval)duration {
    ArcTheme *theme = ArcThemeFor(self.window);
    NSColor *fill = !self.enabled || !_hovering ? [theme ink:0 dark:0] : _pressed ? [theme ink:0.09 dark:0.103] : [theme ink:0.071 dark:0.077];
    [CATransaction begin];
    if (duration > 0) {
        CATransaction.animationDuration = duration;
        CATransaction.animationTimingFunction = [CAMediaTimingFunction functionWithControlPoints:0.25 :0.1 :0.25 :1];
    } else CATransaction.disableActions = YES;
    _plate.backgroundColor = fill.CGColor;
    _glyph.backgroundColor = [self inkPressed:_pressed].CGColor;
    [CATransaction commit];
}

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    _enabled = enabled;
    [self restyleOver:ArcFade];
}

- (void)move:(CALayer *)layer key:(NSString *)key to:(CGFloat)value response:(double)response {
    CASpringAnimation *spring = ArcSpring(key, response, 0.6);
    spring.fromValue = [(layer.presentationLayer ?: layer) valueForKeyPath:key];
    spring.toValue = @(value);
    DPWithoutAnimation(^{ [layer setValue:@(value) forKeyPath:key]; });
    [layer addAnimation:spring forKey:key];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    [self restyleOver:ArcFade];
    [self move:_stage key:@"transform.scale" to:pressed ? 0.95 : 1 response:0.3];
    if (self.nudge) [self move:_glyph key:@"transform.translation.x" to:pressed ? self.nudge : 0 response:0.3];
}

// Reload turns into Stop: one spins away as the other spins in.
- (void)showSymbol:(NSString *)name size:(CGFloat)size {
    if ([name isEqualToString:self.symbolName]) return;
    BOOL first = !self.symbolName;
    self.symbolName = name;
    if (first) return;
    _image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
    CALayer *old = _glyph, *fresh = [self glyphFor:_image];
    _glyph = fresh;
    DPWithoutAnimation(^{ [self->_stage addSublayer:fresh]; [self place]; });
    [self restyle];
    if (!self.window.visible) { [old removeFromSuperlayer]; return; }
    CABasicAnimation *(^fade)(CGFloat, CGFloat) = ^CABasicAnimation *(CGFloat from, CGFloat to) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @(from); a.toValue = @(to); a.duration = 0.2;
        return a;
    };
    [CATransaction begin];
    CATransaction.completionBlock = ^{ [old removeFromSuperlayer]; };
    for (CALayer *layer in @[ old, fresh ]) {
        BOOL in = layer == fresh;
        for (NSString *key in [name isEqualToString:@"xmark"] || [name isEqualToString:@"arrow.clockwise"] ? @[ @"transform.scale", @"transform.rotation.z" ] : @[ @"transform.scale" ]) {
            BOOL turn = [key hasSuffix:@"z"];
            CASpringAnimation *spring = ArcSpring(key, 0.2, 0.6);
            spring.fromValue = turn ? @(in ? -M_PI_2 : 0) : @(in ? 0.7 : 1);
            spring.toValue = turn ? @(in ? 0 : M_PI_2) : @(in ? 1 : 0.7);
            DPWithoutAnimation(^{ [layer setValue:spring.toValue forKeyPath:key]; });
            [layer addAnimation:spring forKey:key];
        }
        [layer addAnimation:fade(in ? 0 : 1, in ? 1 : 0) forKey:@"opacity"];
    }
    DPWithoutAnimation(^{ old.opacity = 0; });
    [CATransaction commit];
}

- (void)turn:(BOOL)open {
    [self move:_glyph key:@"transform.rotation.z" to:open ? M_PI_4 : 0 response:0.3];
    if (!open) _hovering = NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], self.bounds);
    [self restyle];
    [CATransaction flush];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) if (area.owner == self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { _hovering = YES; [self restyleOver:ArcFade]; }
- (void)mouseExited:(NSEvent *)event { _hovering = NO; [self restyleOver:ArcFade]; }

- (void)send { [NSApp sendAction:_buttonAction to:_buttonTarget from:self]; }
- (BOOL)holds:(NSEvent *)event { return NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds); }
- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    _hovering = YES;
    [self setPressed:YES];
}
- (void)mouseDragged:(NSEvent *)event { if (self.enabled) [self setPressed:[self holds:event]]; }
- (void)mouseUp:(NSEvent *)event {
    BOOL fire = _pressed && [self holds:event];
    [self setPressed:NO];
    if (fire) [self send];
}
@end
