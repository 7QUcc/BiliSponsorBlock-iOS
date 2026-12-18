#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^BPPDownloadProgressBlock)(double progress, NSString *statusText);
typedef void (^BPPDownloadCompletionBlock)(NSString * _Nullable localFilePath, NSString * _Nullable videoTitle, NSError * _Nullable error);

@interface BPPVideoDownloader : NSObject

+ (instancetype)sharedDownloader;

/**
 * Resolves progressive MP4 stream URL for a Bilibili BVID (and optional CID)
 * and downloads it to a temporary local .mp4 file with live progress callbacks.
 */
- (void)downloadVideoForBVID:(NSString *)bvid
                         cid:(nullable NSString *)cid
                    progress:(nullable BPPDownloadProgressBlock)progress
                  completion:(BPPDownloadCompletionBlock)completion;

/**
 * Cancels any currently active video download task.
 */
- (void)cancelCurrentDownload;

/**
 * Saves a downloaded local MP4 file to the iOS Photo Library safely.
 */
- (void)saveVideoAtPathToPhotos:(NSString *)filePath
                     completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

@property (nonatomic, assign, readonly) BOOL isDownloading;

@end

NS_ASSUME_NONNULL_END
