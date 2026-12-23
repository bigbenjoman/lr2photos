#import <Photos/Photos.h>
NS_ASSUME_NONNULL_BEGIN
/// Undocumented PhotoKit calls, isolated here. Used ONLY to open a separate test library that Photos.app
/// created. The real migration uses the public shared library and none of these.
@interface LR2TestLibrary : NSObject
+ (nullable NSURL *)systemLibraryURL;
/// Opens an existing library that is not the System Photo Library. Never creates or upgrades one.
+ (nullable PHPhotoLibrary *)openTestLibraryAtURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(openTest(at:));
+ (nullable NSURL *)urlOfLibrary:(PHPhotoLibrary *)library;
/// Fetch options bound to the library. Returns nil if this macOS cannot bind them, so callers must stop.
+ (nullable PHFetchOptions *)fetchOptionsForLibrary:(PHPhotoLibrary *)library NS_SWIFT_NAME(fetchOptions(for:));
@end
NS_ASSUME_NONNULL_END
