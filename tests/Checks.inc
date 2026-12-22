// Offscreen AppKit checks. Do not launch either browser or open a profile.
#import "Shared.m"
#import "Sidebar.m"
#import "AddressBar.m"
#import "Sources.m"
#import "Undo.m"
#import "List.m"
#import "LibraryFiles.m"
#import "Library.m"
#import "branding/ArcMenuName.m"
#import <assert.h>

DPPatch ArcBarTestHide;
DPPatch *DPPatchNamed(NSString *key) {
    assert([key isEqual:@"hidePeekURLBar"]);
    return &ArcBarTestHide;
}

static Class testView(const char *name) {
    Class c = objc_allocateClassPair(NSView.class, name, 0);
    objc_registerClassPair(c);
    return c;
}

static char testBrowserKey;
id DPBrowserOfWindow(NSWindow *window) { return DPGet(window, &testBrowserKey); }
@interface TestBrowser : NSObject
@property BOOL isIncognito;
@end
@implementation TestBrowser
- (id)context { return self; }
- (id)id { return self; }
@end

static void regular(NSWindow *window) {
    // Offscreen substitute for Dia's already registered space switcher.
    [ArcSwitchers setObject:window.contentView forKey:window];
}

static NSData *iconPNG(int channel, BOOL translucent) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    for (NSUInteger y = 0; y < 32; ++y) for (NSUInteger x = 0; x < 32; ++x) {
        unsigned char *p = rep.bitmapData + y * rep.bytesPerRow + 4 * x;
        p[3] = translucent && (x < 8 || x >= 24 || y < 8 || y >= 24) ? 0 : 255;
        for (int c = 0; c < 3; ++c) p[c] = channel == c || channel == 3 ? p[3] : 0;
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static NSColor *iconColor(NSImage *image, int x) {
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    return [[rep colorAtX:x y:rep.pixelsHigh/2] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

void checkCommandRows(TweakCommandSources *, TweakItem *, NSImage *);

static void commandIcons(void) {
    TweakCommandSources *source = [TweakCommandSources new];
    NSImage *real = ArcDecodeSiteIcon(iconPNG(1, NO));
    __block int reads = 0, redraws = 0, side = 0;
    NSString *site = @"https://example.test/";
    ArcSiteIcons *icons = [[ArcSiteIcons alloc] initWithLookup:^NSImage *(NSString *origin) {
        assert(!NSThread.isMainThread && [origin isEqual:site]);
        return ++reads == 1 ? nil : real;
    }];
    [source setValue:icons forKey:@"siteIcons"];
    TweakItem *tab = [TweakItem new], *history = [TweakItem new];
    tab.kind = TweakItemTab;
    tab.url = @"HTTPS://EXAMPLE.TEST/page?option=1#section";
    history.kind = TweakItemHistory;
    history.url = @"https://example.test/other";
    assert([ArcIconOrigin(tab.url) isEqual:site] && tab.usesSiteIcon && history.usesSiteIcon);
    assert(![source faviconFor:@"about:blank"] && ![source faviconFor:nil]);
    NSMutableArray *items = [NSMutableArray arrayWithObjects:tab,history,nil];
    for (int kind = TweakItemSearch; kind <= TweakItemScope; ++kind) {
        TweakItem *item = [TweakItem new];
        item.kind = kind;
        assert(item.usesSiteIcon == (kind == TweakItemURL || kind == TweakItemTab || kind == TweakItemHistory || kind == TweakItemBookmark));
        if (!item.usesSiteIcon) { item.url = @"https://skip.test/"; [items addObject:item]; }
    }
    NSImage *initial = [source faviconFor:tab.url];
    assert(initial.isValid && !ArcIsGlobe(initial) && initial == [source faviconFor:history.url]);
    NSView *row = [NSView new];
    [icons loadOrigin:site forOwner:row ready:^{ side++; }];
    for (int i=0; i<50; ++i) [source loadIconsFor:items ready:^{ assert(NSThread.isMainThread); redraws++; }];
    assert(!redraws && !side);
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!redraws && limit.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(reads == 1 && redraws == 1 && side == 1 && [source faviconFor:tab.url] == initial);
    [source loadIconsFor:items ready:^{ assert(NO); }];
    assert([icons entry:site].retryAfter > NSProcessInfo.processInfo.systemUptime);
    [icons entry:site].retryAfter = 0;
    [source loadIconsFor:items ready:^{ redraws++; }];
    tab.url = @"https://changed.test/";
    NSImage *changed = [source faviconFor:tab.url];
    while (redraws < 2 && limit.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(reads == 2 && redraws == 2 && side == 1 && [source faviconFor:history.url] == real);
    assert(changed && changed != real && [source faviconFor:tab.url] == changed);
    checkCommandRows(source, history, real);
    NSImage *white = ArcDecodeSiteIcon(iconPNG(3,YES)), *black = ArcDecodeSiteIcon(iconPNG(-1,YES));
    assert(iconColor(white,1).alphaComponent > 0.9 && iconColor(white,1).redComponent < 0.3);
    assert(iconColor(black,1).alphaComponent > 0.9 && iconColor(black,1).redComponent > 0.9);
    puts("Command icons: first paint, shared site lookup, coalescing, retry, reuse, contrast and action symbols passed");
}

static void sidebarIcons(void) {
    assert(!ArcIconOrigin(nil) && !ArcIconOrigin(@"about:blank") && !ArcIconOrigin(@"file:///tmp/a"));
    assert([ArcIconOrigin(@"https://example.test:443/path?p=10#part") isEqual:@"https://example.test:443/"]);
    assert([ArcIconOrigin(@"http://localhost:8000/path") isEqual:@"http://localhost:8000/"]);
    NSImage *globe = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
    NSImage *spinner = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:nil];
    NSImage *native = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
    NSImage *mark = ArcSiteLetter(@"https://www.example.test/");
    assert(ArcIsGlobe(globe) && !ArcIsGlobe(spinner) && !ArcIsGlobe(native) && !ArcIsGlobe(mark));
    assert(mark.isValid && mark.TIFFRepresentation.length && mark.size.width == 16);
    NSImageView *icon = [NSImageView imageViewWithImage:globe];
    ArcReplaceGlobe(icon, mark);
    assert(icon.image == mark);
    ArcReplaceGlobe(icon, nil);
    assert(icon.image == globe && !DPGet(icon, &ArcSiteKey));
    ArcReplaceGlobe(icon, mark);
    icon.image = native;
    ArcReplaceGlobe(icon, mark);
    assert(icon.image == native && !DPGet(icon, &ArcSiteKey));
    icon.image = spinner;
    ArcReplaceGlobe(icon, mark);
    assert(icon.image == spinner && !DPGet(icon, &ArcSiteKey));
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0,0,260,41)];
    [content addSubview:icon];
    assert(!ArcRowOrigin(content));
    icon.image = globe;
    ArcReplaceGlobe(icon, mark);
    ArcStyleSiteIcon(content);
    assert(icon.image == globe);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *file = [fm.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    sqlite3 *handle;
    assert(sqlite3_open(file.fileSystemRepresentation,&handle) == SQLITE_OK);
    const char *sql = "CREATE TABLE icon_mapping (page_url,icon_id);"
        "CREATE TABLE favicon_bitmaps (icon_id,width,image_data);"
        "INSERT INTO icon_mapping VALUES ('https://example.test/other',1),('https://example.test/',2),"
        "('http://localhost:8081/app',3),('https://www.second.test/page',4),('https://example.test.invalid/',5);"
        "INSERT INTO favicon_bitmaps VALUES (2,64,x'00');";
    assert(sqlite3_exec(handle,sql,NULL,NULL,NULL) == SQLITE_OK);
    for (int i=0; i<=5; ++i) {
        NSData *png = iconPNG(i == 2 ? 1 : 0, NO);
        sqlite3_stmt *stmt = NULL;
        assert(sqlite3_prepare_v2(handle,"INSERT INTO favicon_bitmaps VALUES (?1,?2,?3)",-1,&stmt,NULL) == SQLITE_OK);
        sqlite3_bind_int64(stmt,1,i ?: 2);
        sqlite3_bind_int64(stmt,2,i ? 32 : 16);
        sqlite3_bind_blob(stmt,3,png.bytes,(int)png.length,SQLITE_TRANSIENT);
        assert(sqlite3_step(stmt) == SQLITE_DONE);
        sqlite3_finalize(stmt);
    }
    sqlite3_close(handle);
    NSArray *db = @[file.path];
    assert(iconColor(ArcSavedIcon(@"https://example.test/",db),8).greenComponent > 0.9);
    assert(iconColor(ArcSavedIcon(@"https://example.test/other",db),8).redComponent > 0.9);
    assert(ArcSavedIcon(@"http://localhost:8081/",db).isValid);
    assert(ArcSavedIcon(@"https://second.test/",db).isValid);
    assert(!ArcSavedIcon(@"http://localhost:8080/",db) && !ArcSavedIcon(@"http://example.test/",db));
    assert(!ArcSavedIcon(@"https://test/",db) && !ArcSavedIcon(@"https://other.test/",db));
    assert([fm removeItemAtURL:file error:nil]);
    puts("Sidebar site icons: globe replacement, native icons, loading, reuse, restore, cache lookup and port isolation passed");
}

static void blankRows(void) {
    assert(ArcPlaceholderTab(@{@"title":@"New", @"URL":@""}));
    assert(ArcPlaceholderTab(@{@"title":@"New Tab", @"URL":@"chrome://newtab/"}));
    assert(!ArcPlaceholderTab(@{@"title":@"New", @"URL":@"https://example.com/"}));
    assert(!ArcPlaceholderTab(@{@"title":@"New", @"isPinned":@YES}));
    assert(!ArcPlaceholderTab(@{@"title":@"Document", @"URL":@"about:blank"}));
    assert(ArcDuplicateButton(@"TabList.ItemID.newTab"));
    assert(ArcDuplicateButton(@"TabList.ItemID.newTabButton(top)"));
    assert(!ArcDuplicateButton(@"TabList.ItemID.tab(123)"));
    NSMutableArray<NSCollectionViewLayoutAttributes *> *all = [NSMutableArray new];
    for (NSInteger i = 0; i < 5; ++i) {
        NSIndexPath *path = [NSIndexPath indexPathForItem:i inSection:1];
        NSCollectionViewLayoutAttributes *row = [NSCollectionViewLayoutAttributes layoutAttributesForItemWithIndexPath:path];
        row.frame = NSMakeRect(0, i*41, 280, 41);
        [all addObject:row];
    }
    for (NSInteger skip = 0; skip <= 2; ++skip) {
        ArcSpacing *layout = ArcMeasureRows(all, all[0].indexPath, ^BOOL(NSIndexPath *path) { return path.item <= skip; });
        NSRect header = ArcMoved(layout,all[0]).frame;
        assert(NSHeight(header) == 41 + ArcDividerHeight);
        for (NSInteger i = 1; i <= skip; ++i) {
            NSCollectionViewLayoutAttributes *hidden = ArcMoved(layout,all[i]);
            assert(hidden.hidden && !hidden.alpha && !NSHeight(hidden.frame));
            assert(!all[i].hidden && NSHeight(all[i].frame) == 41);
        }
        NSRect first = ArcMoved(layout,all[skip+1]).frame;
        assert([layout.firstTab isEqual:all[skip+1].indexPath]);
        assert(NSMinY(first) == NSMaxY(header));
        assert(NSMinY(ArcMoved(layout,all[skip+2]).frame) == NSMaxY(first));
        assert([layout diaY:NSMidY(first)] == NSMidY(all[skip+1].frame));
        assert(layout.end == ArcDividerHeight - 41 * skip);
    }
    ArcSpacing *inset = ArcMeasureRows(@[all[0],all[2]], all[0].indexPath, ^BOOL(NSIndexPath *path) { return NO; });
    assert(NSMinY(ArcMoved(inset,all[2]).frame) == NSMaxY(ArcMoved(inset,all[0]).frame));
    puts("Sidebar: duplicate button, blank tabs, real pages titled New, gap removal, drag and restoration passed");
}

@interface TestRow : NSCollectionViewItem
@end
@implementation TestRow
- (void)loadView {
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,230,41)];
    self.view.wantsLayer = YES;
}
@end

@interface TestRows : NSCollectionView <NSCollectionViewDataSource>
@property NSInteger count;
@end
@implementation TestRows
- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)rows { return 2; }
- (NSInteger)collectionView:(NSCollectionView *)rows numberOfItemsInSection:(NSInteger)section {
    return section == 0 ? 2 : self.count;
}
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)rows itemForRepresentedObjectAtIndexPath:(NSIndexPath *)path {
    return [rows makeItemWithIdentifier:@"row" forIndexPath:path];
}
@end

@interface TestRowsLayout : NSCollectionViewFlowLayout
@property (strong) NSCollectionViewLayoutAttributes *cached;
@end
@implementation TestRowsLayout
- (NSCollectionViewLayoutAttributes *)initialLayoutAttributesForAppearingItemAtIndexPath:(NSIndexPath *)path {
    return self.cached ?: [super initialLayoutAttributesForAppearingItemAtIndexPath:path];
}
@end

static void closingRows(void) {
    DPHookClass(TestRows.class, @selector(performBatchUpdates:completionHandler:), (IMP)ArcList_batch);
    DPHookClass(TestRowsLayout.class, @selector(prepareForCollectionViewUpdates:), (IMP)ArcLayout_updates);
    // Dia supplies the already adjusted frame for an existing row changing index.
    TestRowsLayout *transition = [TestRowsLayout new];
    NSIndexPath *path = [NSIndexPath indexPathForItem:3 inSection:1];
    transition.cached = [NSCollectionViewLayoutAttributes layoutAttributesForItemWithIndexPath:path];
    transition.cached.frame = NSMakeRect(0, 746, 230, 41);
    ArcSpacing *spacing = [ArcSpacing new];
    spacing.shifts = [@{path:@(-54.5)} mutableCopy];
    DPSet(transition, &ArcSpacingKey, spacing);
    ArcSidebar.on = YES;
    DPHookClass(TestRowsLayout.class, @selector(initialLayoutAttributesForAppearingItemAtIndexPath:), (IMP)ArcLayout_appearing);
    assert(NSMinY([transition initialLayoutAttributesForAppearingItemAtIndexPath:path].frame) == 746);
    ArcSidebar.on = NO;

    // Use AppKit's actual batch changes. Check before it gets another layout
    // pass, which used to cover up a bad intermediate frame.
    enum { First, Middle, Multiple, Disabled, PrivateWindow, OtherSection };
    for (int test = First; test <= OtherSection; ++test) {
        NSRect frame = NSMakeRect(0,0,275,500);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:frame styleMask:0 backing:NSBackingStoreBuffered defer:NO];
        TestRows *rows = [[TestRows alloc] initWithFrame:frame];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
        TestRowsLayout *layout = [TestRowsLayout new];
        layout.itemSize = NSMakeSize(230,41);
        layout.minimumLineSpacing = 0;
        rows.collectionViewLayout = layout;
        scroll.documentView = rows;
        w.contentView = scroll;
        if (test != PrivateWindow) regular(w);
        [rows registerClass:TestRow.class forItemWithIdentifier:@"row"];
        rows.count = 7;
        rows.dataSource = rows;
        [rows reloadData];
        [scroll layoutSubtreeIfNeeded];
        [rows layoutSubtreeIfNeeded];
        assert(rows.visibleItems.count == 9);
        ArcSidebar.on = test != Disabled;
        NSIndexPath *header = [NSIndexPath indexPathForItem:0 inSection:test == OtherSection ? 0 : 1];
        DPSet(layout, &ArcHeaderPathKey, @[header,@2]);
        DPSet(layout, &ArcSpacingKey, [ArcSpacing new]);
        NSInteger start = test == Middle ? 3 : 2, n = test == Multiple ? 2 : 1;
        NSMutableSet *paths = [NSMutableSet set];
        for (NSInteger i = 0; i < n; ++i) [paths addObject:[NSIndexPath indexPathForItem:start+i inSection:1]];
        NSCollectionViewItem *next = [rows itemAtIndexPath:[NSIndexPath indexPathForItem:start+n inSection:1]];
        CGFloat before = NSMinY(next.view.frame);
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.12;
            context.allowsImplicitAnimation = YES;
            [rows performBatchUpdates:^{
                rows.count -= n;
                [rows deleteItemsAtIndexPaths:paths];
            } completionHandler:nil];
            assert(context.duration == 0.12 && !DPGet(rows, &ArcBatchKey));
        } completionHandler:nil];
        assert([rows indexPathForItem:next].item == start && NSMinY(next.view.frame) == before - n * 41);
        BOOL animated = [next.view.layer animationForKey:@"position"] != nil;
        assert(animated == (test == Disabled || test == PrivateWindow || test == OtherSection));
        assert(!w.visible);
        ArcSidebar.on = NO;
    }
    puts("Sidebar: first, middle and multiple closes, native timing and other sections passed");
}

static void navigation(void) {
    NSView *header = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 46)];
    NSView *stack = [[NSView alloc] initWithFrame:NSMakeRect(220, 4, 60, 42)];
    NSView *download = [[testView(DPDiaDownloadsButton) alloc] initWithFrame:NSMakeRect(14, 2, 36, 36)];
    [stack addSubview:download];
    [header addSubview:stack];
    ArcNavButtons *nav = [[ArcNavButtons alloc] initWithFrame:NSZeroRect];
    DPSet(header, &ArcNavKey, nav);
    [header addSubview:nav];
    for (int w = 185; w <= 500; ++w) {
        header.frame = NSMakeRect(0, 0, w, 46);
        stack.frame = NSMakeRect(w - 60, 4, 60, 42);
        for (int hidden = 0; hidden < 2; hidden++) {
            stack.hidden = hidden;
            ArcLayoutNavigation(header);
            assert(!nav.hidden && NSMinX(nav.frame) >= 113);
            assert(NSMaxX(nav.frame) <= w - (hidden ? 6 : 48));
            assert(!nav.subviews.lastObject.hidden);
            if (w >= 261) assert(NSWidth(nav.frame) == 100);
            CGFloat last = 0;
            for (NSView *button in nav.subviews) if (!button.hidden) {
                assert(NSMinX(button.frame) >= last && NSWidth(button.frame) >= 24);
                last = NSMaxX(button.frame);
                assert(last <= NSWidth(nav.bounds));
            }
        }
    }
    stack.hidden = NO;
    download.alphaValue = 0.8;
    assert(ArcNavigationRight(header, YES) == 494 && download.alphaValue == 0);
    assert(ArcNavigationRight(header, YES) == 494 && download.alphaValue == 0);
    assert(ArcNavigationRight(header, NO) == 452 && download.alphaValue == 0.8);
    puts("Navigation: 632 sidebar widths/states passed");
}

@interface TestHover : NSObject
@property (nonatomic,strong) NSView *pane;
@property (nonatomic) BOOL inPlace;
@end
@implementation TestHover
@end

static void preview(void) {
    NSView *host = [testView(DPDiaPeekHostView160) new];
    TestHover *hover = [TestHover new];
    hover.pane = [NSView new];
    DPHookClass(TestHover.class, @selector(setInPlace:), (IMP)ArcToolbar_setInPlace);
    ArcAddressBar.on = YES;
    hover.inPlace = NO;
    assert(!hover.inPlace);
    [host addSubview:hover.pane];
    hover.inPlace = NO;
    assert(hover.inPlace);
    ArcBarTestHide.on = YES;
    hover.inPlace = NO;
    assert(!hover.inPlace);
    ArcBarTestHide.on = NO;
    ArcAddressBar.on = NO;
    hover.inPlace = NO;
    assert(!hover.inPlace);
    hover.inPlace = YES;
    assert(hover.inPlace);
    puts("Peek: ordinary pane, preview, hide override and disabled patch passed");
}

static void address(void) {
    ArcAddressPill *pill = [[ArcAddressPill alloc] initWithFrame:NSMakeRect(0,0,264,36)];
    [pill refresh];
    pill.hovering = YES;
    [pill layout];
    assert(!pill.search.hidden && pill.linkButton.hidden);
    assert(NSMinX(pill.label.frame) == 32);
    assert([pill.label.stringValue isEqual:@"Search or Enter URL…"]);
    puts("Blank address: placeholder, magnifier and hidden Copy passed");
}

static void calculations(void) {
    assert([ArcCalculate(@"3+4*2") isEqual:@"11"]);
    assert([ArcCalculate(@"(3+4)*2") isEqual:@"14"]);
    assert([ArcCalculate(@"−2.5 × 4 ÷ .5") isEqual:@"-20"]);
    assert([ArcCalculate(@"15% * 30") isEqual:@"4.5"]);
    assert([ArcCalculate(@"0.1+0.2") isEqual:@"0.3"]);
    assert([ArcCalculate(@"-0") isEqual:@"0"]);
    for (NSString *invalid in @[@"1/0", @"", @"()", @"(1", @"4)", @"2 2", @"*", @"2x", @"4..1", @"3%%", @"sqrt(4)", @"1;2", @"1/(-2+2)"])
        assert(!ArcCalculate(invalid));
    assert(!ArcCalculate([@"(" stringByPaddingToLength:300 withString:@"(" startingAtIndex:0]));
    TweakCommandSources *source = [TweakCommandSources new];
    __block int done = 0;
    [source query:@"= (24+6) * 15%" done:^(NSArray<TweakItem *> *rows) {
        assert(rows.count == 1 && rows.firstObject.kind == TweakItemCalculation && [rows.firstObject.title isEqual:@"4.5"]);
        ++done;
    }];
    [source query:@"= 3/0" done:^(NSArray *rows) { assert(!rows.count); ++done; }];
    assert(done == 2);
    puts("Offline calculator: precedence, signed decimals, percentages, division, invalid input and depth limits passed");
}

static void localScopes(void) {
    assert(!ArcLocalQuery(@"me@example.test") && !ArcLocalQuery(@"@tabs.io"));
    assert(ArcLocalQuery(@"@TABS ") && ArcLocalQuery(@"@bookmarks test") && ArcLocalQuery(@"@history x") && ArcLocalQuery(@"> "));
    TweakCommandSources *source = [TweakCommandSources new];
    NSMutableArray *tabs = [NSMutableArray array];
    for (int i = 0; i < 5000; ++i) {
        TweakItem *it = [TweakItem new];
        it.kind = TweakItemTab;
        it.tabId = @(i).stringValue;
        it.url = @"https://example.test/shared";
        it.title = i == 4999 ? @"Design" : @"New design";
        [tabs addObject:it];
    }
    [source setValue:tabs forKey:@"tabs"];
    source.activeTabID = @"0";
    __block int count = 0;
    [source query:@"@tabs Design" done:^(NSArray *rows) {
        assert([[rows valueForKey:@"tabId"] isEqual:(@[@"4999",@"1",@"2",@"3",@"4"])]);
        ++count;
    }];
    [source query:@"@tabs shared design" done:^(NSArray *rows) { assert(rows.count == 5); ++count; }];
    [source query:@"@tabs nowhere" done:^(NSArray *rows) { assert(!rows.count); ++count; }];
    assert(count == 3);
    assert(ArcLocalQuery(@"@") && ArcLocalQuery(@"@here ") && !ArcLocalQuery(@"@writer"));
    [source query:@"@" done:^(NSArray *rows) {
        assert([[rows valueForKey:@"scopePrefix"] isEqual:(@[@"@tabs ",@"@here ",@"@bookmarks ",@"@history ",@"> "])]);
        for (TweakItem *it in rows) assert(it.kind == TweakItemScope && it.url == nil);
        ++count;
    }];
    [source setValue:@"work" forKey:@"hostWindowID"];
    ((TweakItem *)tabs[1]).windowId = @"work";
    ((TweakItem *)tabs[2]).windowId = @"home";
    ((TweakItem *)tabs[2]).spaceName = @"Personal";
    [source query:@"@here design" done:^(NSArray *rows) {
        assert(rows.count == 1 && rows.firstObject == tabs[1]); ++count;
    }];
    [source query:@"@tabs personal design" done:^(NSArray *rows) {
        assert(rows.count == 1 && rows.firstObject == tabs[2]); ++count;
    }];
    assert(count == 6);
    puts("Picker: all five local modes, current-window and space name filtering passed");
    puts("Local filters: 5,000 tabs, same-URL tabs, active tab, multiword matches and no results passed");
}

static void recentTabs(void) {
    TweakCommandSources *source = [TweakCommandSources new];
    NSMutableArray *tabs = [NSMutableArray array];
    ArcRecent = [NSMutableArray new];
    for (int i = 0; i < 400; ++i) {
        TweakItem *item = [TweakItem new];
        item.tabId = @(i).stringValue;
        item.url = [NSString stringWithFormat:@"https://example.test/%d", i];
        [tabs addObject:item];
        if (i % 2) [ArcRecent insertObject:item.tabId atIndex:0];
    }
    [source setValue:tabs forKey:@"tabs"];
    source.activeTabID = @"399";
    __block BOOL returned = NO;
    [source suggestionsForNothing:^(NSArray *items) {
        assert([[items valueForKey:@"tabId"] isEqual:(@[@"397", @"395", @"393", @"391"])]);
        returned = YES;
    }];
    assert(returned);
    puts("Suggestions: 400 tabs, most recent first, skipping the active tab passed");
}

static void library(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *dir = [fm.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([fm createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nil]);
    NSURL *pic = [dir URLByAppendingPathComponent:@"Screenshot Test.png"];
    NSURL *other = [dir URLByAppendingPathComponent:@"Other.png"];
    NSURL *file = [dir URLByAppendingPathComponent:@"Saved File.txt"];
    NSURL *db = [dir URLByAppendingPathComponent:@"Test History"];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:800 pixelsHigh:400 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    for (NSURL *url in @[pic,other,file]) assert([data writeToURL:url atomically:YES]);
    assert(!ArcScreenshot(other, NO));
    assert(setxattr(other.fileSystemRepresentation, "com.apple.metadata:kMDItemIsScreenCapture", "1", 1, 0, 0) == 0);
    ArcLibraryEntry *shot = ArcScreenshot(pic, NO);
    assert(shot && ArcScreenshot(other, NO) && !ArcScreenshot(file, YES));
    sqlite3 *handle;
    assert(sqlite3_open(db.fileSystemRepresentation, &handle) == SQLITE_OK);
    NSString *sql = [NSString stringWithFormat:@"CREATE TABLE downloads (target_path, current_path, state, received_bytes, total_bytes, start_time, end_time);"
                     "INSERT INTO downloads VALUES ('%@','',1,10,10,1,2), ('%@','',2,0,5,0,2), ('/absent','',1,0,0,1,2), ('%@.new','%@',0,20,80,5,0);",file.path,file.path,file.path,file.path];
    assert(sqlite3_exec(handle, sql.UTF8String, NULL, NULL, NULL) == SQLITE_OK);
    sqlite3_close(handle);
    NSArray<ArcLibraryEntry *> *entries = ArcDownloadEntries(@[db.path]);
    assert(entries.count == 2 && entries.firstObject.progress.doubleValue == 0.25);
    assert([entries.lastObject.url isEqual:file] && !entries.lastObject.progress);
    NSArray *items = ArcRecentFiles(@[entries,@[shot,shot]]);
    assert(items.count == 3 && items.firstObject == shot);
    __block NSImage *icon = nil;
    [shot thumbnail:^(NSImage *image) { icon = image; }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!icon && limit.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
    assert(icon && icon.size.width <= 256 && icon.size.width == 2 * icon.size.height);
    puts("Library: capture names and metadata, downloads, progress, missing files, deduplication and thumbnails passed");

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,740,540) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    ArcLibraryButton *button = (id)ArcMakeLibraryButton([NSImage imageWithSystemSymbolName:@"tray" accessibilityDescription:nil]);
    button.frame = NSMakeRect(8,9,32,32);
    [window.contentView addSubview:button];
    NSMutableArray *many = [NSMutableArray array];
    for (NSUInteger i=0;i<20;i++) [many addObjectsFromArray:items];
    NSUserDefaults *testDefaults = NSUserDefaults.standardUserDefaults;
    id previous = [testDefaults objectForKey:ArcHideShots];
    [testDefaults removeObjectForKey:ArcHideShots];
    assert(!ArcShowsShots());
    [testDefaults setBool:YES forKey:ArcHideShots];
    assert(!ArcShowsShots());
    [testDefaults setBool:NO forKey:ArcHideShots];
    assert(ArcShowsShots());
    [ArcLibraryFiles.shared setValue:many forKey:@"items"];
    for (NSNumber *width in @[@740,@304,@220]) {
        [window setContentSize:NSMakeSize(width.doubleValue, 460)];
        for (int full=0;full<2;full++) {
            [button show:full];
            assert(button.shelf && NSContainsRect(window.contentView.bounds, button.shelf.frame));
            assert(!NSIntersectsRect(button.shelf.frame, button.frame));
            NSView *grid = button.scroll.documentView;
            assert(grid.subviews.count == (full ? 48 : width.intValue == 740 ? 5 : width.intValue == 304 ? 4 : 2));
            for (NSView *tile in grid.subviews) assert(NSContainsRect(grid.bounds,tile.frame));
            if (full && width.intValue == 740) {
                assert([NSClassFromString(@"QLPreviewView") class] || [[NSBundle bundleWithPath:@"/System/Library/Frameworks/Quartz.framework/Frameworks/QuickLookUI.framework"] load]);
                [button showPreview:shot];
                assert(button.preview && button.selected == shot && !window.visible);
                [button back];
                assert(!button.preview && button.scroll.documentView.subviews.count == 48);
            }
            [button dismiss];
            assert(!button.shelf && !button.monitor && !window.visible);
        }
    }
    [ArcLibraryFiles.shared stop];
    if (previous) [testDefaults setObject:previous forKey:ArcHideShots];
    else [testDefaults removeObjectForKey:ArcHideShots];
    puts("Library privacy: default off, explicitly disabled, and opted in passed");
    assert([fm removeItemAtURL:dir error:nil]);
    puts("Library: compact and expanded layouts, bounds, Quick Look and dismissal passed");
}

NSMenuItem *DPMenuItem(NSString *title, void (^action)(void)) { return [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""]; }

@interface TimingApp : NSApplication
@property (copy) NSArray *scripted;
@property NSUInteger reads;
@end
@implementation TimingApp
- (NSArray *)appleScriptWindows { self.reads++; return self.scripted; }
@end

@interface TestPageView : NSView
@end
@implementation TestPageView
- (BOOL)acceptsFirstResponder { return YES; }
@end

static void switching(TimingApp *app) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,720,480) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    w.identifier = @"switch-test";
    regular(w);
    NSRect frame = w.contentView.bounds;
    NSView *split = [[testView(DPDiaSplitPane) alloc] initWithFrame:frame];
    NSView *pane = [[testView(DPDiaContentPane) alloc] initWithFrame:frame];
    [w.contentView addSubview:pane];
    NSView *renderer = [[TestPageView alloc] initWithFrame:frame];
    [pane addSubview:renderer];
    [w makeFirstResponder:nil];
    assert(ArcCanReceivePageFocus(renderer,w));
    renderer.hidden = YES;
    assert(!ArcCanReceivePageFocus(renderer,w));
    renderer.hidden = NO;
    NSView *editor = [[TestPageView alloc] initWithFrame:frame];
    [w.contentView addSubview:editor];
    assert([w makeFirstResponder:editor]);
    assert(!ArcCanReceivePageFocus(renderer,w) && w.firstResponder == editor);
    [w makeFirstResponder:nil];
    [w.contentView addSubview:split];
    [split addSubview:pane];
    assert(!ArcCanReceivePageFocus(renderer,w));
    NSView *peek = [[NSClassFromString(@(DPDiaPeekHostView160)) alloc] initWithFrame:frame];
    [w.contentView addSubview:peek];
    [peek addSubview:pane];
    assert(!ArcCanReceivePageFocus(renderer,w));
    [w.contentView addSubview:pane];

    NSDictionary *t1 = @{@"tabId":@"first", @"URL":@"https://same.test/"};
    NSDictionary *t2 = @{@"tabId":@"second", @"URL":t1[@"URL"]};
    NSArray *tabs = @[t1,t2];
    NSMutableDictionary *a = [@{@"url":t1[@"URL"], @"nativeView":renderer, @"hasFocus":@YES} mutableCopy];
    NSMutableDictionary *b = [a mutableCopy];
    ArcVisiblePages = [NSHashTable weakObjectsHashTable];
    ArcSelections = [NSMapTable weakToStrongObjectsMapTable];
    ArcSidebar.on = YES;
    for (int i=0;i<2;++i) {
        [ArcVisiblePages removeAllObjects];
        [ArcVisiblePages addObject:i ? b : a];
        app.scripted = @[@{@"windowId":w.identifier, @"activeProfile":@{@"name":@"Main"}, @"activeTab":tabs[i], @"appleScriptTabs":tabs}];
        ArcRefreshWindows();
    }
    NSUInteger reads = app.reads;
    for (int i=0;i<500;++i) {
        assert(ArcSelectKnownPage(w,i%2 ? b : a,@"Main"));
        assert(TweakActiveTabForWindow(w) == tabs[i%2]);
        ArcAddressChanged(w,t1[@"URL"]);
    }
    assert(!ArcSnapshotPending && reads == app.reads);
    assert(!ArcSelectKnownPage(w,a,@"Other"));
    a[@"url"] = @"https://different.test/";
    assert(!ArcSelectKnownPage(w,a,@"Main"));
    app.scripted = @[];
    ArcRefreshWindows();
    assert(!TweakActiveTabForWindow(w) && !ArcSelectKnownPage(w,b,@"Main"));
    ArcSidebar.on = NO;
    [ArcVisiblePages removeAllObjects];
    puts("Switching: 500 duplicate-URL switches without a scan, stale tabs, editor, split and Peek checks passed");
}

static void snapshots(TimingApp *app) {
    NSWindow *a = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,480) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    NSWindow *b = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,480) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    a.identifier = @"window-a";
    b.identifier = @"window-b";
    regular(a); regular(b);
    NSDictionary *one = @{@"tabId":@"a", @"URL":@"https://a.test/"};
    NSDictionary *two = @{@"tabId":@"b", @"URL":@"https://b.test/"};
    app.scripted = @[@{@"windowId":a.identifier, @"activeTab":one, @"appleScriptTabs":@[one]},
                     @{@"windowId":b.identifier, @"activeTab":two, @"appleScriptTabs":@[two]}];
    ArcWindows = nil;
    app.reads = 0;
    for (NSUInteger i=0; i<100; ++i) {
        assert([ArcDisplayedURL(a) isEqual:one[@"URL"]]);
        assert(TweakActiveTabForWindow(b) == two);
        assert(ArcScriptTab(a.identifier, @"a") == one);
        assert(!ArcScriptTab(a.identifier, @"b"));
        assert(!ArcBlankIDs(a).count);
    }
    assert(app.reads == 1);
    ArcNoteActiveTab(a);
    ArcNoteActiveTab(b);
    assert(ArcRecentSurvivor(a, @"b") == one && !ArcRecentSurvivor(a, @"a"));
    assert(ArcRecentSurvivor(b, @"a") == two && !ArcRecentSurvivor(b, @"b"));
    ArcSidebar.on = YES;
    app.scripted = @[@{@"windowId":a.identifier, @"activeTab":two, @"appleScriptTabs":@[two]}];
    for (NSUInteger i=0; i<100; ++i) ArcTabsChanged();
    assert(app.reads == 1);
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
    while (ArcSnapshotPending && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(app.reads == 2 && TweakActiveTabForWindow(a) == two && !ArcScriptWindow(b));
    // An immediate undo can request a fresh list before the timer fires.
    app.scripted = @[@{@"windowId":a.identifier, @"activeTab":one, @"appleScriptTabs":@[one]}];
    ArcTabsChanged();
    assert(ArcCurrentWindows().count == 1 && TweakActiveTabForWindow(a) == one);
    assert(app.reads == 3);
    limit = [NSDate dateWithTimeIntervalSinceNow:1];
    while (ArcSnapshotPending && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(!ArcSnapshotPending && app.reads == 3);
    app.scripted = @[];
    assert(!TweakURLForWindow(a) && app.reads == 4);
    ArcSidebar.on = NO;
    puts("Tab snapshots: 500 lookups shared one read, 100 changes batched, removal and fresh action checks passed");
}

static ArcTabNote *testTab(NSString *tab, NSString *url, NSString *space) {
    ArcTabNote *note = [ArcTabNote new];
    note.tab = tab; note.url = url; note.window = @"window-a"; note.space = space;
    return note;
}

static void restoreTargets(void) {
    ArcClosed *closed = [ArcClosed new];
    closed.window = @"window-a";
    closed.space = @"work";
    NSString *url = @"https://a.test/";
    closed.tabs = [@[testTab(@"closed", url, @"work")] mutableCopy];
    ArcTabNote *restored = testTab(@"restored", url, @"work");
    ArcOpen = @{@"restored":restored, @"prior":testTab(@"prior", url, @"work"),
        @"extra":testTab(@"extra", @"https://b.test/", @"work"), @"other":testTab(@"other", url, @"home")};
    NSSet *before = [NSSet setWithObject:@"prior"];
    assert([ArcArrivals(before, closed) isEqual:@[restored]]);
    closed.tabs = [@[restored, ArcOpen[@"extra"], ArcOpen[@"other"]] mutableCopy];
    NSArray *order = @[@"extra", @"restored"];
    assert([ArcRedoTargets(closed, @"restored") isEqual:order]);
    ArcTabNote *foreign = testTab(@"other-window", url, @"work");
    foreign.window = @"window-b";
    ArcOpen = @{@"restored":testTab(@"restored", @"https://changed.test/", @"work"),
                @"extra":ArcOpen[@"extra"], @"foreign":foreign,
                @"other":testTab(@"other",url,@"home")};
    assert([ArcRedoTargets(closed, @"restored") isEqual:@[@"extra"]]);
    NSCountedSet *locations = ArcNewLocations(ArcOpen, [NSSet set]);
    assert([locations countForObject:ArcLocation(restored)] == 0);
    assert([locations countForObject:ArcLocation(foreign)] == 1);
    assert([locations countForObject:ArcLocation(ArcOpen[@"other"])] == 1);
    assert(ArcIsBlankURL(nil));
    ArcOpen = nil;
    puts("Redo: skips navigated tabs and isolates repeated URLs by window and space, active tab last");
}

// The private test window contains no page or profile. A read from its
// scripting tab list, even if the result is thrown away, fails this test.
@interface PrivateScriptWindow : NSObject
@property (copy) NSString *windowId;
@property NSUInteger reads;
@end
@implementation PrivateScriptWindow
- (NSArray *)appleScriptTabs { self.reads++; return @[]; }
- (NSArray *)appleScriptProfiles { self.reads++; return @[]; }
- (id)activeTab { self.reads++; return nil; }
@end

static void incognito(TimingApp *app) {
    NSRect frame = NSMakeRect(0,0,750,600);
    NSWindow *normal = [[NSWindow alloc] initWithContentRect:frame styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    NSWindow *incog = [[NSWindow alloc] initWithContentRect:frame styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    normal.identifier = @"ordinary";
    incog.identifier = @"private";
    NSView *spaces = [NSView new];
    [normal.contentView addSubview:spaces];
    ArcRegisterSwitcher(spaces);
    assert(!ArcSwitcher(normal));
    [spaces addSubview:[objc_getClass(DPDiaSpaceSwitcherItem) new]];
    ArcRegisterSwitcher(spaces);
    assert(ArcSwitcher(normal) == spaces);
    assert(!ArcSwitcher(incog));
    TestBrowser *context = [TestBrowser new];
    context.isIncognito = YES;
    DPSet(incog, &testBrowserKey, context);
    NSView *stale = [NSView new];
    [incog.contentView addSubview:stale];
    [stale addSubview:[objc_getClass(DPDiaSpaceSwitcherItem) new]];
    ArcRegisterSwitcher(stale);
    assert(ArcPrivateContext(incog) && !ArcSwitcher(incog));
    assert(!ArcPrivateContext(normal));
    ArcAddressBar.on = ArcSidebar.on = ArcBar.on = ArcUndo.on = YES;
    assert(ArcSidebarIn(normal) && !ArcSidebarIn(incog));
    assert(!ArcShowBar(incog,NO) && !ArcShowBar(incog,YES));
    assert(!ArcWindowYields(incog) && !ArcHasLibrary(incog));
    TestHover *hover = [TestHover new];
    hover.pane = incog.contentView;
    hover.inPlace = NO;
    assert(hover.inPlace);
    hover.pane = normal.contentView;
    hover.inPlace = NO;
    assert(!hover.inPlace);

    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0,0,354,600)];
    NSView *head = [[objc_getClass(DPDiaSidebarHeader) alloc] initWithFrame:NSMakeRect(0,0,354,46)];
    NSView *badge = [[testView("TestProfileIndicatorWrapperView") alloc] initWithFrame:NSMakeRect(118,6,80,36)];
    badge.alphaValue = 0.8;
    [head addSubview:badge];
    [container addSubview:head];
    NSView *foot = [[NSView alloc] initWithFrame:NSMakeRect(0,540,354,60)];
    [container addSubview:foot];
    NSView *section = [[NSView alloc] initWithFrame:NSMakeRect(0,59,354,49)];
    [section addSubview:[NSTextField labelWithString:@"Recents"]];
    [container addSubview:section];
    [incog.contentView addSubview:container];
    for (NSNumber *width in @[@185,@236,@354,@510]) {
        container.frame = NSMakeRect(0,0,width.doubleValue,600);
        ArcLayoutContainer(container);
        ArcStyleFooter(foot);
        ArcStyleHeader(section);
        assert(!DPGet(container,&ArcBarKey) && !DPGet(head,&ArcNavKey));
        assert(fabs(badge.alphaValue-0.8)<0.001 && !DPGet(foot,&ArcFooterKey));
        assert(!DPGet(section,&ArcNewTabKey) && !DPGet(section,&ArcDividerKey));
        assert(!ArcIsHidden(section.subviews.firstObject));
    }
    [normal.contentView addSubview:container];
    ArcLayoutContainer(container);
    assert(DPGet(container,&ArcBarKey) && DPGet(head,&ArcNavKey) && !badge.alphaValue);
    [incog.contentView addSubview:container];
    ArcLayoutContainer(container);
    assert(!DPGet(container,&ArcBarKey) && !DPGet(head,&ArcNavKey) && fabs(badge.alphaValue-0.8)<0.001);

    PrivateScriptWindow *hidden = [PrivateScriptWindow new];
    hidden.windowId = incog.identifier;
    NSDictionary *tab = @{@"title":@"Test", @"tabId":@"one", @"URL":@"https://example.test/"};
    NSDictionary *script = @{@"windowId":normal.identifier,@"activeTab":tab,@"appleScriptTabs":@[tab]};
    app.scripted = @[hidden,script];
    NSArray *filtered = ArcRefreshWindows();
    assert([filtered isEqual:@[script]]);
    assert(!ArcDisplayedURL(incog) && !ArcScriptWindow(incog) && !TweakActiveTabForWindow(incog));
    assert(!ArcBlankIDs(incog).count && !ArcScriptTab(incog.identifier,@"one"));
    ArcNoteActiveTab(incog);
    NSArray *results = [[TweakCommandSources new] loadTabs];
    assert(results.count == 1 && [[results.firstObject windowId] isEqual:normal.identifier]);
    NSDictionary *front = nil;
    NSDictionary *tabs = ArcReadTabs(app.scripted,&front);
    assert(tabs.count == 1 && front.count == 1 && !front[incog.identifier]);
    assert(hidden.reads == 0);
    ArcAddressBar.on = ArcSidebar.on = ArcBar.on = ArcUndo.on = NO;
    app.scripted = @[];
    ArcRefreshWindows();
    puts("Incognito: native toolbar, indicator, New Tab and footer, no Library, search, snapshots or undo leakage passed");
}

static void menuName(void) {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *app = [bar addItemWithTitle:@"Dia" action:nil keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Dia"];
    app.submenu = menu;
    NSMenuItem *quit = [menu addItemWithTitle:@"Quit Dia" action:nil keyEquivalent:@"q"];
    NSMenuItem *bookmark = [menu addItemWithTitle:@"Dia" action:nil keyEquivalent:@""];
    NSApp.mainMenu = bar;
    ArcMenuName.on = YES;
    ApplyArcMenuName(&ArcMenuName);
    assert([app.attributedTitle.string isEqual:@"Arc"] && [menu.title isEqual:@"Arc"]);
    assert([quit.title isEqual:@"Quit Arc"] && [bookmark.title isEqual:@"Dia"]);
    ArcMenuName.on = NO;
    ApplyArcMenuName(&ArcMenuName);
    assert([app.attributedTitle.string isEqual:@"Dia"] && [quit.title isEqual:@"Quit Dia"]);
    puts("Menu bar rename, user titles and undo passed");
}

int main(void) {
    @autoreleasepool {
        TimingApp *app = [TimingApp sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
        ArcSwitchers = [NSMapTable weakToWeakObjectsMapTable];
        testView(DPDiaSpaceSwitcherItem);
        testView(DPDiaSidebarHeader);
        snapshots(app);
        restoreTargets();
        navigation();
        blankRows();
        sidebarIcons();
        commandIcons();
        closingRows();
        preview();
        switching(app);
        address();
        calculations();
        localScopes();
        recentTabs();
        library();
        incognito(app);
        menuName();
    }
    return 0;
}

NSString *DPAppSupport(NSString *path) { return @"/dev/null/unused"; }
void DPOnLaunch(void (^work)(void)) {}
void ArcRestyleWindow(NSWindow *window) {}

// Also allow running the checks with the optional site controls installed.
BOOL ArcCanClearSite(NSWindow *window) { return NO; }
NSMenu *ArcReloadMenu(NSWindow *window) { return nil; }
NSMenu *ArcSiteControlMenu(NSWindow *window) { return nil; }
NSString *DPRowName(NSCollectionView *rows, NSIndexPath *path) { return nil; }
NSString *DPTabIn(NSString *name) { return nil; }
id DPViewModelDelegate(NSView *view) { return nil; }
