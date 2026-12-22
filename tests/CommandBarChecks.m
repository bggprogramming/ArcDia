// Render the actual search list offscreen with a synthetic green site icon.
#import "CommandBar.m"
#import <assert.h>

void checkCommandRows(TweakCommandSources *source, TweakItem *history, NSImage *icon) {
    ArcCommandBar *bar = [ArcCommandBar new];
    bar.sources = source;
    bar.theme = [ArcTheme new];
    bar.theme.selection = [NSColor colorWithWhite:0.7 alpha:1];
    bar.typed = @"example";
    TweakItem *tab = [TweakItem new];
    tab.kind = TweakItemTab;
    tab.url = history.url;
    tab.title = history.title = @"Example";
    tab.symbol = history.symbol = @"globe";
    bar.results.frame = NSMakeRect(0, 0, 766, 180);
    bar.results.items = @[tab, history];
    for (int dark = 0; dark < 2; ++dark) {
        bar.theme.dark = dark;
        bar.results.selected = dark;
        [bar updateGlass];
        assert(bar.glass.image == icon && !bar.glass.contentTintColor);
        NSImage *frame = [NSImage imageWithSize:bar.results.bounds.size flipped:YES drawingHandler:^BOOL(NSRect r) {
            [ArcWhite(dark ? 0.1 : 0.97, 1) setFill];
            NSRectFill(r);
            [bar.results drawRect:r];
            return YES;
        }];
        NSBitmapImageRep *pixels = [NSBitmapImageRep imageRepWithData:frame.TIFFRepresentation];
        for (int row = 0; row < 2; ++row) {
            NSInteger y = NSMidY([bar.results rowRect:row]);
            NSColor *center = [[pixels colorAtX:32 y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            assert(center.greenComponent > 0.8 && center.redComponent < 0.2 && center.blueComponent < 0.2);
        }
    }
    puts("Search rows: selected and unselected tab and history icons rendered in light and dark modes");
}
