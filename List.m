// Arc's row spacing in Dia's tab list. Arc leaves room for a divider above New Tab and none around folders.
// Dia's layout runs untouched. This moves the positions it hands out, and moves drag locations back by the same amount.
#import "ArcLook.h"
#import "Sources.h"

// Same diffable row identifiers as DiaTweaks' sidebar. Older builds can
// still identify the duplicate button by its actual collection view item.
extern NSString *DPRowName(NSCollectionView *, NSIndexPath *) __attribute__((weak_import));
extern NSString *DPTabIn(NSString *) __attribute__((weak_import));

const CGFloat ArcDividerHeight = 16.5;
static const CGFloat ArcWidestGap = 4;
static char ArcSpacingKey, ArcHeaderPathKey, ArcNativePathKey, ArcBlanksKey, ArcCountKey;
static BOOL ArcRaw;

@interface ArcSpacing : NSObject
@property (strong) NSMutableDictionary<NSIndexPath *, NSNumber *> *shifts;
@property (strong) NSMutableArray<NSArray<NSNumber *> *> *steps;  // Dia's top edge and how far it moves, from the top down.
@property (strong) NSIndexPath *header, *firstTab;
@property (strong) NSMutableSet<NSIndexPath *> *omitted;
@property CGFloat end, largest;
@end
@implementation ArcSpacing
- (CGFloat)shiftAt:(CGFloat)y {
    CGFloat shift = 0;
    for (NSArray<NSNumber *> *step in self.steps) {
        if (step[0].doubleValue > y + 0.01) break;
        shift = step[1].doubleValue;
    }
    return shift;
}
- (CGFloat)diaY:(CGFloat)y {
    CGFloat shift = 0, next = CGFLOAT_MAX;
    for (NSArray<NSNumber *> *step in self.steps) {
        if (step[0].doubleValue + step[1].doubleValue > y + 0.01) { next = step[0].doubleValue; break; }
        shift = step[1].doubleValue;
    }
    // New Tab's row is taller than Dia's, so stay inside it.
    return MIN(y - shift, next - 0.5);
}
@end

static NSArray<NSCollectionViewLayoutAttributes *> *ArcLayout_inRect(NSCollectionViewLayout *self, SEL _cmd, NSRect rect);

static NSIndexPath *ArcHeaderPath(NSCollectionViewLayout *layout) {
    NSArray *saved = DPGet(layout, &ArcHeaderPathKey);
    NSCollectionView *rows = layout.collectionView;
    NSIndexPath *path = saved.firstObject;
    if (!path || rows.numberOfSections != [saved[1] integerValue] || path.section >= rows.numberOfSections) return nil;
    return path;
}

// A blank page can be selected, restored in the background, or the last
// tab in the window. Keep the page alive, omitting just its sidebar row.
static BOOL ArcPlaceholderTab(id tab) {
    NSString *url = [DPValueForKey(tab, @"URL") description];
    if (!ArcIsBlankURL(url) || [DPValueForKey(tab, @"isPinned") boolValue]) return NO;
    NSString *title = [DPValueForKey(tab, @"title") description];
    return !title.length || [title isEqual:@"New"] || [title isEqual:@"New Tab"] ||
        [title isEqual:@"New Page"] || [title isEqual:url];
}

static NSSet *ArcBlankIDs(NSWindow *window) {
    NSMutableSet *blanks = [NSMutableSet new];
    id script = ArcScriptWindow(window);
    for (id tab in DPValueForKey(script, @"appleScriptTabs")) {
        if (!ArcPlaceholderTab(tab)) continue;
        NSString *key = DPValueForKey(tab, @"tabId");
        if (key.length) [blanks addObject:key.uppercaseString];
    }
    return blanks;
}

// Refresh when Dia attaches a blank page or navigates it, even when
// the same tab keeps its ID, index and total number of rows.
void ArcRefreshBlankRows(NSWindow *window, BOOL opened) {
    static char pending;
    if (!ArcSidebarIn(window) || DPGet(window, &pending)) return;
    if (opened) ArcTabsChanged();
    DPSet(window, &pending, @YES);
    dispatch_async(dispatch_get_main_queue(), ^{
        DPSet(window, &pending, nil);
        if (!ArcSidebar.on || !ArcSwitcher(window)) return;
        NSSet *blanks = ArcBlankIDs(window);
        if ([blanks isEqual:DPGet(window, &ArcBlanksKey)]) return;
        DPSet(window, &ArcBlanksKey, blanks);
        for (NSView *list in DPFindAllViews(DPDiaTabListCollection))
            if (list.window == window && [list isKindOfClass:NSCollectionView.class])
                [((NSCollectionView *)list).collectionViewLayout invalidateLayout];
    });
}

static NSString *ArcRowIdentifier(NSCollectionView *rows, NSIndexPath *path) {
    if (!DPRowName || !path || path.section >= rows.numberOfSections ||
        path.item >= [rows numberOfItemsInSection:path.section]) return nil;
    return DPRowName(rows, path);
}

static BOOL ArcDuplicateButton(NSString *name) {
    if (![name containsString:@"newTab"]) return NO;
    for (NSString *part in [name componentsSeparatedByString:@"."]) {
        if ([part isEqual:@"newTab"] || [part hasPrefix:@"newTab("] ||
            [part isEqual:@"newTabButton"] || [part hasPrefix:@"newTabButton("]) return YES;
    }
    return NO;
}

static ArcSpacing *ArcMeasureRows(NSArray *all, NSIndexPath *header, BOOL (^omit)(NSIndexPath *)) {
    ArcSpacing *spacing = [ArcSpacing new];
    spacing.shifts = [NSMutableDictionary new];
    spacing.steps = [NSMutableArray new];
    spacing.omitted = [NSMutableSet new];
    BOOL belowHeader = NO;
    CGFloat shift = 0, bottom = -CGFLOAT_MAX;
    for (NSCollectionViewLayoutAttributes *item in [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSCollectionViewLayoutAttributes *a, NSCollectionViewLayoutAttributes *b) {
             return [@(NSMinY(a.frame)) compare:@(NSMinY(b.frame))];
         }]) {
        NSRect frame = item.frame;
        CGFloat gap = NSMinY(frame) - bottom;
        if (bottom > -CGFLOAT_MAX && gap > 0 && gap <= ArcWidestGap) shift -= gap;
        // Some builds leave an empty button-sized inset instead of an item.
        if (belowHeader && fabs(gap - 41) <= ArcWidestGap) shift -= gap;
        BOOL cell = item.representedElementCategory == NSCollectionElementCategoryItem && item.indexPath;
        if (cell && ![item.indexPath isEqual:header] && omit(item.indexPath)) {
            [spacing.omitted addObject:item.indexPath];
            shift -= NSHeight(frame);
            bottom = MAX(bottom, NSMaxY(frame));
            spacing.largest = MAX(spacing.largest, fabs(shift));
            continue;
        }
        if (cell && belowHeader) {
            spacing.firstTab = item.indexPath;
            belowHeader = NO;
        }
        [spacing.steps addObject:@[ @(NSMinY(frame)), @(shift) ]];
        if (item.indexPath) spacing.shifts[item.indexPath] = @(shift);
        spacing.largest = MAX(spacing.largest, fabs(shift));
        if (cell && header && [item.indexPath isEqual:header] && NSHeight(frame) > 30) {
            spacing.header = header;
            belowHeader = YES;
            shift += ArcDividerHeight;
        }
        bottom = MAX(bottom, NSMaxY(frame));
    }
    spacing.largest = MAX(spacing.largest, fabs(shift));
    spacing.end = shift;
    return spacing;
}

static ArcSpacing *ArcSpacingFor(NSCollectionViewLayout *layout) {
    ArcSpacing *spacing = DPGet(layout, &ArcSpacingKey);
    if (spacing) return spacing;
    SEL _cmd = @selector(layoutAttributesForElementsInRect:);
    ArcRaw = YES;
    NSArray *all = DPCallOriginal(ArcLayout_inRect, layout, NSMakeRect(-1000, -10000, 100000, 1000000));
    ArcRaw = NO;
    NSIndexPath *header = ArcHeaderPath(layout);
    NSCollectionView *rows = layout.collectionView;
    NSWindow *window = rows.window;
    NSSet *blanks = DPGet(window, &ArcBlanksKey);
    if (window && (!blanks || ![DPGet(layout, &ArcCountKey) isEqual:@(all.count)])) {
        blanks = ArcBlankIDs(window);
        DPSet(window, &ArcBlanksKey, blanks);
        DPSet(layout, &ArcCountKey, @(all.count));
        ArcTabsChanged();
    }
    NSArray *native = DPGet(layout, &ArcNativePathKey);
    spacing = ArcMeasureRows(all, header, ^BOOL(NSIndexPath *path) {
        BOOL nearHeader = header && (path.item <= 1 || [path isEqual:native.firstObject]);
        if (!nearHeader && !blanks.count) return NO;
        NSString *name = ArcRowIdentifier(rows, path);
        if (nearHeader && ArcDuplicateButton(name)) return YES;
        if (nearHeader && [native.firstObject isEqual:path] && [native[1] isEqual:name ?: @""] &&
            [native.lastObject isEqual:@(all.count)]) return YES;
        NSString *tab = blanks.count && DPTabIn ? DPTabIn(name) : nil;
        return tab && [blanks containsObject:tab.uppercaseString];
    });
    DPSet(layout, &ArcSpacingKey, spacing);
    return spacing;
}

static NSCollectionViewLayoutAttributes *ArcMoved(ArcSpacing *spacing, NSCollectionViewLayoutAttributes *item) {
    if (!item) return nil;
    NSRect frame = item.frame;
    if (item.representedElementCategory == NSCollectionElementCategoryItem && item.indexPath &&
        [spacing.omitted containsObject:item.indexPath]) {
        item = [item copy];
        item.hidden = YES;
        item.alpha = 0;
        item.frame = NSMakeRect(NSMinX(frame), NSMinY(frame), NSWidth(frame), 0);
        return item;
    }
    NSNumber *known = item.indexPath ? spacing.shifts[item.indexPath] : nil;
    CGFloat shift = known ? known.doubleValue : [spacing shiftAt:NSMinY(frame)], taller = spacing.header && [item.indexPath isEqual:spacing.header] ? ArcDividerHeight : 0;
    if (!shift && !taller) return item;
    item = [item copy];
    item.frame = NSMakeRect(NSMinX(frame), NSMinY(frame) + shift, NSWidth(frame), NSHeight(frame) + taller);
    return item;
}

static NSArray<NSCollectionViewLayoutAttributes *> *ArcLayout_inRect(NSCollectionViewLayout *self, SEL _cmd, NSRect rect) {
    if (ArcRaw || !ArcSidebarIn(self.collectionView.window)) return DPCallOriginal(ArcLayout_inRect, self, rect);
    ArcSpacing *spacing = ArcSpacingFor(self);
    ArcRaw = YES;
    NSArray<NSCollectionViewLayoutAttributes *> *items = DPCallOriginal(ArcLayout_inRect, self, NSInsetRect(rect, 0, -spacing.largest));
    ArcRaw = NO;
    NSMutableArray *out = [NSMutableArray new];
    for (NSCollectionViewLayoutAttributes *item in items) {
        NSCollectionViewLayoutAttributes *moved = ArcMoved(spacing, item);
        if (!moved.hidden && NSMaxY(moved.frame) >= NSMinY(rect) && NSMinY(moved.frame) <= NSMaxY(rect)) [out addObject:moved];
    }
    return out;
}

static NSCollectionViewLayoutAttributes *ArcLayout_item(NSCollectionViewLayout *self, SEL _cmd, NSIndexPath *path) {
    if (ArcRaw || !ArcSidebarIn(self.collectionView.window)) return DPCallOriginal(ArcLayout_item, self, path);
    ArcSpacing *spacing = ArcSpacingFor(self);
    ArcRaw = YES;
    NSCollectionViewLayoutAttributes *item = DPCallOriginal(ArcLayout_item, self, path);
    ArcRaw = NO;
    return ArcMoved(spacing, item);
}

// AppKit slides every surviving row up when a tab closes. The disappearing
// item's attributes only control that one row. Set the duration for the
// list update itself and restore the caller's timing before returning.
static char ArcBatchKey;

static void ArcList_batch(NSCollectionView *self, SEL _cmd, void (^updates)(void), void (^done)(BOOL)) {
    if (!ArcSidebarIn(self.window)) return DPCallOriginal(ArcList_batch, self, updates, done);
    NSAnimationContext *context = NSAnimationContext.currentContext;
    NSTimeInterval duration = context.duration;
    NSAnimationContext *outer = DPGet(self, &ArcBatchKey);
    DPSet(self, &ArcBatchKey, context);
    @try {
        DPCallOriginal(ArcList_batch, self, updates, done);
    } @finally {
        DPSet(self, &ArcBatchKey, outer);
        if (context.duration != duration) context.duration = duration;
    }
}

static BOOL ArcClosingTabs(NSArray<NSCollectionViewUpdateItem *> *updates, NSIndexPath *header) {
    if (!header || !updates.count) return NO;
    for (NSCollectionViewUpdateItem *update in updates) {
        NSIndexPath *path = update.indexPathBeforeUpdate;
        if (update.updateAction != NSCollectionUpdateActionDelete || !path ||
            path.section != header.section || path.item <= header.item || path.item == NSNotFound) return NO;
    }
    return YES;
}

static void ArcLayout_updates(NSCollectionViewLayout *self, SEL _cmd, NSArray *updates) {
    NSAnimationContext *context = DPGet(self.collectionView, &ArcBatchKey);
    if (context && ArcClosingTabs(updates, ArcHeaderPath(self))) context.duration = 0;
    DPCallOriginal(ArcLayout_updates, self, updates);
}

static NSCollectionViewLayoutAttributes *ArcLayout_appearing(NSCollectionViewLayout *self, SEL _cmd, NSIndexPath *path) {
    if (ArcRaw || !ArcSidebarIn(self.collectionView.window)) return DPCallOriginal(ArcLayout_appearing, self, path);
    ArcSpacing *spacing = ArcSpacingFor(self);
    // The row directly under New Tab should be visible at its final size
    // immediately. Leave animations for folders and other sections alone.
    if ([path isEqual:spacing.firstTab] || [spacing.omitted containsObject:path]) {
        NSCollectionViewLayoutAttributes *final = [self layoutAttributesForItemAtIndexPath:path];
        if (final) return final;
    }
    // AppKit already has the shifted frames from the layout. Shifting its
    // transition attributes again makes the first remaining tab jump up.
    return DPCallOriginal(ArcLayout_appearing, self, path);
}

static NSSize ArcLayout_size(NSCollectionViewLayout *self, SEL _cmd) {
    NSSize size = DPCallOriginal(ArcLayout_size, self);
    if (ArcRaw || !ArcSidebarIn(self.collectionView.window)) return size;
    ArcSpacing *spacing = ArcSpacingFor(self);
    CGFloat visible = NSHeight(self.collectionView.enclosingScrollView.contentView.bounds);
    // A list that fits is as tall as the view. Only make it scroll when its rows no longer fit.
    if (size.height > visible + 0.5) size.height = MAX(visible, size.height + spacing.end);
    else if (spacing.end > 0) {
        CGFloat bottom = 0;
        for (NSArray<NSNumber *> *step in spacing.steps) bottom = MAX(bottom, step[0].doubleValue + step[1].doubleValue + 41);
        size.height = MAX(size.height, bottom);
    }
    return size;
}

static void ArcLayout_prepare(NSCollectionViewLayout *self, SEL _cmd) {
    DPSet(self, &ArcSpacingKey, nil);
    DPCallOriginal(ArcLayout_prepare, self);
    DPSet(self, &ArcSpacingKey, nil);
    ArcFoldersChanged(self.collectionView);
}
static void ArcLayout_invalidate(NSCollectionViewLayout *self, SEL _cmd) {
    DPSet(self, &ArcSpacingKey, nil);
    DPCallOriginal(ArcLayout_invalidate, self);
}
static void ArcLayout_invalidateWith(NSCollectionViewLayout *self, SEL _cmd, NSCollectionViewLayoutInvalidationContext *context) {
    DPSet(self, &ArcSpacingKey, nil);
    DPCallOriginal(ArcLayout_invalidateWith, self, context);
}

// Fallback for versions that don't expose a diffable name for this cell.
void ArcNoteNativeButton(NSView *button) {
    NSView *view = button;
    while (view.superview && ![view.superview isKindOfClass:NSCollectionView.class]) view = view.superview;
    NSCollectionView *rows = (NSCollectionView *)view.superview;
    NSCollectionViewLayout *layout = rows.collectionViewLayout;
    if (!DPIsKind(layout, DPDiaTabListLayout)) return;
    for (NSCollectionViewItem *item in rows.visibleItems) {
        if (item.view != view) continue;
        NSIndexPath *path = [rows indexPathForItem:item];
        if (!path) return;
        NSString *name = ArcRowIdentifier(rows, path);
        if (ArcDuplicateButton(name) || (DPTabIn && DPTabIn(name))) return;
        NSInteger count = 0;
        for (NSInteger i = 0; i < rows.numberOfSections; ++i) count += [rows numberOfItemsInSection:i];
        NSArray *now = @[path, name ?: @"", @(count)];
        if ([now isEqual:DPGet(layout, &ArcNativePathKey)]) return;
        DPSet(layout, &ArcNativePathKey, now);
        dispatch_async(dispatch_get_main_queue(), ^{ [layout invalidateLayout]; });
        return;
    }
}

// The Recents header becomes the divider and New Tab.
void ArcNoteNewTabHeader(NSView *header) {
    NSView *view = header.superview;
    while (view && ![view isKindOfClass:NSCollectionView.class]) view = view.superview;
    NSCollectionView *rows = (NSCollectionView *)view;
    NSCollectionViewLayout *layout = rows.collectionViewLayout;
    if (!DPIsKind(layout, DPDiaTabListLayout)) return;
    for (NSCollectionViewItem *item in rows.visibleItems) {
        if (item.view != header) continue;
        NSIndexPath *path = [rows indexPathForItem:item];
        // Only a section's first row is certain to keep its place.
        if (!path || path.item != 0) return;
        NSArray *now = @[ path, @(rows.numberOfSections) ];
        if ([now isEqual:DPGet(layout, &ArcHeaderPathKey)]) return;
        DPSet(layout, &ArcHeaderPathKey, now);
        dispatch_async(dispatch_get_main_queue(), ^{ [layout invalidateLayout]; });
        return;
    }
}

#pragma mark Dragging

// Dia looks up where a dragged tab would land in its own spacing.
@interface ArcDragInfo : NSObject
@property (strong) id<NSDraggingInfo> info;
@property NSPoint place;
@end
@implementation ArcDragInfo
- (NSPoint)draggingLocation { return self.place; }
- (id)forwardingTargetForSelector:(SEL)selector { return self.info; }
- (BOOL)respondsToSelector:(SEL)selector { return [super respondsToSelector:selector] || [self.info respondsToSelector:selector]; }
- (BOOL)conformsToProtocol:(Protocol *)protocol { return [super conformsToProtocol:protocol] || [(NSObject *)self.info conformsToProtocol:protocol]; }
@end

static id<NSDraggingInfo> ArcDrag(NSView *list, id<NSDraggingInfo> info) {
    if (!ArcSidebarIn(list.window) || !info) return info;
    NSCollectionView *rows = (NSCollectionView *)DPFindView(list, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTabListCollection); });
    if (![rows isKindOfClass:NSCollectionView.class] || !DPIsKind(rows.collectionViewLayout, DPDiaTabListLayout)) return info;
    NSPoint point = [rows convertPoint:info.draggingLocation fromView:nil];
    if (!NSPointInRect(point, rows.visibleRect)) return info;
    CGFloat y = [ArcSpacingFor(rows.collectionViewLayout) diaY:point.y];
    if (fabs(y - point.y) < 0.01) return info;
    ArcDragInfo *moved = [ArcDragInfo new];
    moved.info = info;
    moved.place = [rows convertPoint:NSMakePoint(point.x, y) toView:nil];
    return (id<NSDraggingInfo>)moved;
}

static NSDragOperation ArcDrag_entered(NSView *self, SEL _cmd, id<NSDraggingInfo> info) { return DPCallOriginal(ArcDrag_entered, self, ArcDrag(self, info)); }
static NSDragOperation ArcDrag_updated(NSView *self, SEL _cmd, id<NSDraggingInfo> info) { return DPCallOriginal(ArcDrag_updated, self, ArcDrag(self, info)); }
static BOOL ArcDrag_prepare(NSView *self, SEL _cmd, id<NSDraggingInfo> info) { return DPCallOriginal(ArcDrag_prepare, self, ArcDrag(self, info)); }
static BOOL ArcDrag_perform(NSView *self, SEL _cmd, id<NSDraggingInfo> info) { return DPCallOriginal(ArcDrag_perform, self, ArcDrag(self, info)); }

// Arc opens and closes a folder in 0.12 s. Dia keeps the running animation in the list: what is moving, then how long it takes.
static void ArcList_collapse(NSView *self, SEL _cmd, id link) {
    void **state = ArcSidebarIn(self.window) ? DPIvar(self, "collapseAnimationState") : NULL;
    if (state && state[0]) {
        double *length = (double *)(state + 1);
        if (*length > 0.12 && *length <= 1) *length = 0.12;
    }
    DPCallOriginal(ArcList_collapse, self, link);
}

void ArcInstallList(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:ArcSnapshotUpdated object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (ArcSidebar.on) for (NSWindow *window in NSApp.windows)
            if (ArcSwitcher(window)) ArcRefreshBlankRows(window, NO);
    }];
    DPHook(DPDiaTabList, NSSelectorFromString(@"collapseDisplayLinkFired:"), (IMP)ArcList_collapse);
    DPHook(DPDiaTabListCollection, @selector(performBatchUpdates:completionHandler:), (IMP)ArcList_batch);
    DPHook(DPDiaTabListLayout, @selector(prepareForCollectionViewUpdates:), (IMP)ArcLayout_updates);
    DPHook(DPDiaTabListLayout, @selector(prepareLayout), (IMP)ArcLayout_prepare);
    DPHook(DPDiaTabListLayout, @selector(invalidateLayout), (IMP)ArcLayout_invalidate);
    DPHook(DPDiaTabListLayout, @selector(invalidateLayoutWithContext:), (IMP)ArcLayout_invalidateWith);
    DPHook(DPDiaTabListLayout, @selector(layoutAttributesForElementsInRect:), (IMP)ArcLayout_inRect);
    DPHook(DPDiaTabListLayout, @selector(layoutAttributesForItemAtIndexPath:), (IMP)ArcLayout_item);
    DPHook(DPDiaTabListLayout, @selector(initialLayoutAttributesForAppearingItemAtIndexPath:), (IMP)ArcLayout_appearing);
    DPHook(DPDiaTabListLayout, @selector(collectionViewContentSize), (IMP)ArcLayout_size);
    DPHook(DPDiaTabList, @selector(draggingEntered:), (IMP)ArcDrag_entered);
    DPHook(DPDiaTabList, @selector(draggingUpdated:), (IMP)ArcDrag_updated);
    DPHook(DPDiaTabList, @selector(prepareForDragOperation:), (IMP)ArcDrag_prepare);
    DPHook(DPDiaTabList, @selector(performDragOperation:), (IMP)ArcDrag_perform);
}

void ArcApplyList(void) {
    for (NSView *rows in DPFindAllViews(DPDiaTabListCollection))
        if ([rows isKindOfClass:NSCollectionView.class]) [((NSCollectionView *)rows).collectionViewLayout invalidateLayout];
}
