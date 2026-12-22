#import "ArcLook.h"

@interface ArcLibraryEntry : NSObject
@property (strong) NSURL *url;
@property (strong) NSDate *date;
@property BOOL download;
@property (strong) NSNumber *progress; // nil for finished files, negative for unknown size
- (void)thumbnail:(void (^)(NSImage *))done;
@end

NSArray<NSString *> *ArcDownloadDatabases(void);
NSArray<ArcLibraryEntry *> *ArcDownloadEntries(NSArray<NSString *> *databases);
extern NSString *const ArcLibraryChanged;
BOOL ArcShowsShots(void);

@interface ArcLibraryFiles : NSObject
@property (nonatomic, copy, readonly) NSArray<ArcLibraryEntry *> *items;
+ (instancetype)shared;
- (void)refresh;
- (void)stop;
@end

ArcButton *ArcMakeLibraryButton(NSImage *image);
BOOL ArcHasLibrary(NSWindow *window);
void ArcInstallLibrary(void);
