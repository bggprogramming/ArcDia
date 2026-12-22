// The Library only reads files saved to disk. Scanning, SQLite and image
// downsampling share a background queue, independent of tab suggestions.
#import "Library.h"
#import <ImageIO/ImageIO.h>
#import <sys/xattr.h>
#import <sys/stat.h>
#import <fcntl.h>

NSString *const ArcLibraryChanged = @"ArcLibraryChanged";
static NSCache *ArcThumbnailCache; // accessed only on ArcFilesQueue
static dispatch_queue_t ArcFilesQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("arclook.library", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static BOOL ArcImageURL(NSURL *url) {
    return [@[@"png",@"jpg",@"jpeg",@"heic",@"heif",@"webp",@"gif",@"tiff",@"tif",@"avif",@"bmp"] containsObject:url.pathExtension.lowercaseString];
}

@implementation ArcLibraryEntry
- (void)thumbnail:(void (^)(NSImage *))done {
    dispatch_async(ArcFilesQueue(), ^{
        if (!ArcThumbnailCache) { ArcThumbnailCache = [NSCache new]; ArcThumbnailCache.countLimit = 96; }
        NSArray *key = @[self.url, self.date];
        NSImage *image = [ArcThumbnailCache objectForKey:key];
        if (!image && ArcImageURL(self.url) && !self.progress) {
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)self.url, NULL);
            if (source) {
                NSDictionary *options = @{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                    (id)kCGImageSourceThumbnailMaxPixelSize:@256, (id)kCGImageSourceCreateThumbnailWithTransform:@YES,
                    (id)kCGImageSourceShouldCacheImmediately:@YES};
                CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
                if (thumb) {
                    image = [[NSImage alloc] initWithCGImage:thumb size:NSZeroSize];
                    CGImageRelease(thumb);
                }
                CFRelease(source);
            }
        }
        if (!image) image = [NSWorkspace.sharedWorkspace iconForFile:self.url.path];
        if (image && !self.progress) [ArcThumbnailCache setObject:image forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{ done(image); });
    });
}
@end

static NSString *ArcScreenshotFolder(void) {
    NSString *path = [[[NSUserDefaults alloc] initWithSuiteName:@"com.apple.screencapture"] stringForKey:@"location"].stringByExpandingTildeInPath;
    return path.isAbsolutePath ? path : [@"~/Desktop" stringByExpandingTildeInPath];
}

// Also works before Spotlight has indexed a capture, or with indexing off.
static ArcLibraryEntry *ArcScreenshot(NSURL *url, BOOL knownCapture) {
    if (!ArcImageURL(url)) return nil;
    struct stat info;
    if (lstat(url.fileSystemRepresentation, &info) || !S_ISREG(info.st_mode) || !info.st_size) return nil;
    NSString *name = url.lastPathComponent.lowercaseString;
    if (!knownCapture && ![name hasPrefix:@"screenshot"] && ![name hasPrefix:@"screen shot"] &&
        getxattr(url.fileSystemRepresentation, "com.apple.metadata:kMDItemIsScreenCapture", NULL, 0, 0, XATTR_NOFOLLOW) <= 0) return nil;
    ArcLibraryEntry *entry = [ArcLibraryEntry new];
    entry.url = url;
    entry.date = [NSDate dateWithTimeIntervalSince1970:info.st_birthtimespec.tv_sec + info.st_birthtimespec.tv_nsec / 1e9];
    return entry;
}

static NSArray *ArcRecentFiles(NSArray *groups) {
    NSMutableArray *recent = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (NSArray *group in groups) {
        NSUInteger count = 0;
        for (ArcLibraryEntry *item in [group sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]]) {
            if ([seen containsObject:item.url.path]) continue;
            [seen addObject:item.url.path];
            [recent addObject:item];
            if (++count == 48) break;
        }
    }
    return [recent sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
}

@implementation ArcLibraryFiles {
    NSMetadataQuery *_query;
    NSMutableDictionary<NSString *, dispatch_source_t> *_watches;
    NSMutableDictionary *_stamps, *_cached;
    NSUInteger _generation;
    BOOL _scheduled;
}
+ (instancetype)shared {
    static ArcLibraryFiles *files;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ files = [self new]; });
    return files;
}

- (void)stop {
    _generation++;
    _scheduled = NO;
    [_query stopQuery];
    _query = nil;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (dispatch_source_t watch in _watches.allValues) dispatch_source_cancel(watch);
    _watches = nil;
    _items = nil;
    dispatch_async(ArcFilesQueue(), ^{ self->_stamps = self->_cached = nil; [ArcThumbnailCache removeAllObjects]; });
}

- (void)watch:(NSArray<NSString *> *)paths {
    for (NSString *old in _watches.allKeys) if (![paths containsObject:old]) {
        dispatch_source_cancel(_watches[old]);
        [_watches removeObjectForKey:old];
    }
    for (NSString *path in paths) {
        if (_watches[path]) continue;
        int fd = open(path.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
        if (fd < 0) continue;
        unsigned long flags = DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE;
        dispatch_source_t watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd, flags, dispatch_get_main_queue());
        if (!watch) { close(fd); continue; }
        _watches[path] = watch;
        dispatch_source_set_cancel_handler(watch, ^{ close(fd); });
        dispatch_source_set_event_handler(watch, ^{
            dispatch_source_t current = self->_watches[path];
            if (!current) return;
            if (dispatch_source_get_data(current) & (DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE)) {
                dispatch_source_cancel(current);
                [self->_watches removeObjectForKey:path];
            }
            [self refresh];
        });
        dispatch_resume(watch);
    }
}

- (void)changed:(NSNotification *)note { [self refresh]; }
- (void)refresh {
    if (_scheduled || !ArcSidebar.on) return;
    if (!_watches) {
        _watches = [NSMutableDictionary new];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:NSApplicationDidBecomeActiveNotification object:nil];
        if (ArcShowsShots()) {
            _query = [NSMetadataQuery new];
            _query.searchScopes = @[NSMetadataQueryUserHomeScope];
            _query.predicate = [NSPredicate predicateWithFormat:@"kMDItemIsScreenCapture == 1"];
            _query.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"kMDItemFSCreationDate" ascending:NO]];
            for (NSString *name in @[NSMetadataQueryDidFinishGatheringNotification, NSMetadataQueryDidUpdateNotification])
                [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:name object:_query];
            [_query startQuery];
        }
    }
    _scheduled = YES;
    NSUInteger gen = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (gen != self->_generation) return;
        self->_scheduled = NO;
        NSMutableArray *indexed = ArcShowsShots() ? [NSMutableArray new] : nil;
        for (NSUInteger i = 0; i < MIN(64, self->_query.resultCount); i++) {
            NSString *path = [self->_query valueOfAttribute:@"kMDItemPath" forResultAtIndex:i];
            if (path.isAbsolutePath) [indexed addObject:[NSURL fileURLWithPath:path isDirectory:NO]];
        }
        dispatch_async(ArcFilesQueue(), ^{ [self collect:indexed generation:gen]; });
    });
}

- (void)collect:(NSArray *)indexed generation:(NSUInteger)gen {
    if (!_stamps) { _stamps = [NSMutableDictionary new]; _cached = [NSMutableDictionary new]; }
    NSArray *dbs = ArcDownloadDatabases();
    NSMutableArray *paths = [dbs mutableCopy];
    for (NSString *db in dbs) [paths addObject:[db stringByAppendingString:@"-wal"]];
    NSMutableArray *groups = [NSMutableArray arrayWithObject:ArcDownloadEntries(dbs)];
    NSString *folder = indexed ? ArcScreenshotFolder() : nil;
    if (folder) for (NSString *dir in @[folder, [@"~/Library/Application Support/Arc/Captures" stringByExpandingTildeInPath],
                           [@"~/Library/Application Support/Dia/Captures" stringByExpandingTildeInPath]]) {
        NSDate *stamp = [NSFileManager.defaultManager attributesOfItemAtPath:dir error:nil].fileModificationDate;
        if (!stamp) continue;
        [paths addObject:dir];
        if (![stamp isEqual:_stamps[dir]]) {
            NSMutableArray *shots = [NSMutableArray new];
            for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:dir] includingPropertiesForKeys:@[] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
                ArcLibraryEntry *shot = ArcScreenshot(url, ![dir isEqual:folder]);
                if (shot) [shots addObject:shot];
            }
            _cached[dir] = ArcRecentFiles(@[shots]);
            _stamps[dir] = stamp;
        }
        [groups addObject:_cached[dir]];
    }
    NSMutableArray *other = [NSMutableArray new];
    for (NSURL *url in indexed) {
        ArcLibraryEntry *shot = ArcScreenshot(url, YES);
        if (shot) [other addObject:shot];
    }
    [groups addObject:other];
    NSArray *items = ArcRecentFiles(groups);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != self->_generation || !ArcSidebar.on) return;
        [self watch:paths];
        NSArray *previous = self->_items;
        if (previous && [[previous valueForKey:@"url"] isEqual:[items valueForKey:@"url"]] &&
            [[previous valueForKey:@"date"] isEqual:[items valueForKey:@"date"]] &&
            [[previous valueForKey:@"progress"] isEqual:[items valueForKey:@"progress"]]) return;
        self->_items = items;
        ArcLibraryEntry *first = items.firstObject;
        // Removing the newest file must not announce an older one.
        BOOL fresh = previous && first && !first.progress && [first.date timeIntervalSinceNow] > -60;
        for (ArcLibraryEntry *old in previous) {
            if ([old.url isEqual:first.url] && !old.progress && [old.date isEqual:first.date]) fresh = NO;
        }
        [NSNotificationCenter.defaultCenter postNotificationName:ArcLibraryChanged object:self userInfo:fresh ? @{@"new":first} : nil];
    });
}
@end
