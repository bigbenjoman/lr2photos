#import "PhotosBridge.h"

@interface PHPhotoLibrary (LR2Undocumented)
+ (void)enableMultiLibraryMode;
+ (NSURL *)systemPhotoLibraryURL;
- (instancetype)initWithPhotoLibraryURL:(NSURL *)url;
- (NSURL *)photoLibraryURL;
- (BOOL)openAndWaitWithUpgrade:(BOOL)upgrade error:(NSError **)error;
@end
@interface PHFetchOptions (LR2Undocumented)
@property (nonatomic, strong) PHPhotoLibrary *photoLibrary;
@end

static NSString *Real(NSURL *u) { return u.URLByResolvingSymlinksInPath.URLByStandardizingPath.path; }
static NSError *Fail(NSString *m) {
    return [NSError errorWithDomain:@"lr2photos" code:1 userInfo:@{NSLocalizedDescriptionKey: m}];
}

@implementation LR2TestLibrary
+ (NSURL *)systemLibraryURL {
    return [PHPhotoLibrary respondsToSelector:@selector(systemPhotoLibraryURL)] ? [PHPhotoLibrary systemPhotoLibraryURL] : nil;
}
+ (PHPhotoLibrary *)openTestLibraryAtURL:(NSURL *)url error:(NSError **)error {
    NSError *e = nil;
    @try {
        NSURL *system = [self systemLibraryURL];
        if (!system) e = Fail(@"cannot tell which library is the System Photo Library; refusing");
        else if ([Real(system) isEqualToString:Real(url)]) e = Fail(@"that is the System Photo Library; refusing to use it as a test library");
        else if (![NSFileManager.defaultManager fileExistsAtPath:[url.path stringByAppendingPathComponent:@"database/Photos.sqlite"]])
            e = Fail(@"no Photos library there; create it in Photos.app (hold Option while opening Photos)");
        else if (![PHPhotoLibrary respondsToSelector:@selector(enableMultiLibraryMode)] ||
                 ![PHPhotoLibrary instancesRespondToSelector:@selector(initWithPhotoLibraryURL:)] ||
                 ![PHPhotoLibrary instancesRespondToSelector:@selector(openAndWaitWithUpgrade:error:)] ||
                 ![PHPhotoLibrary instancesRespondToSelector:@selector(photoLibraryURL)])
            e = Fail(@"this macOS cannot open a separate library");
        else {
            [PHPhotoLibrary enableMultiLibraryMode];
            PHPhotoLibrary *lib = [[PHPhotoLibrary alloc] initWithPhotoLibraryURL:url];
            if ([lib openAndWaitWithUpgrade:NO error:&e]) {
                if ([Real(lib.photoLibraryURL) isEqualToString:Real(url)]) return lib;
                e = Fail(@"PhotoKit opened a different library; refusing");
            }
        }
    } @catch (NSException *x) { e = Fail(x.reason ?: x.name); }
    if (error) *error = e ?: Fail(@"could not open library");
    return nil;
}
+ (NSURL *)urlOfLibrary:(PHPhotoLibrary *)library {
    return [library respondsToSelector:@selector(photoLibraryURL)] ? library.photoLibraryURL : nil;
}
+ (PHFetchOptions *)fetchOptionsForLibrary:(PHPhotoLibrary *)library {
    PHFetchOptions *o = [PHFetchOptions new];
    if (![o respondsToSelector:@selector(setPhotoLibrary:)]) return nil;
    o.photoLibrary = library;
    return o;
}
@end
