#import "BPPVideoDownloader.h"
#import "BSBAPIClient.h"
#import "BSBBvidConverter.h"

#import <Photos/Photos.h>

static NSString *const kBPPBiliReferer = @"https://www.bilibili.com/";
static NSString *const kBPPUserAgent   = @"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";

@interface BPPVideoDownloader () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *apiSession;
@property (nonatomic, strong) NSURLSession *downloadSession;
@property (nonatomic, strong, nullable) NSURLSessionDownloadTask *activeTask;
@property (nonatomic, copy, nullable) BPPDownloadProgressBlock progressHandler;
@property (nonatomic, copy, nullable) BPPDownloadCompletionBlock completionHandler;
@property (nonatomic, copy, nullable) NSString *pendingBVID;
@property (nonatomic, copy, nullable) NSString *pendingTitle;
@property (nonatomic, assign, readwrite) BOOL isDownloading;
@property (nonatomic, copy, nullable) void (^photoSaveCompletion)(BOOL, NSError * _Nullable);
@end

@implementation BPPVideoDownloader

+ (instancetype)sharedDownloader {
    static BPPVideoDownloader *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BPPVideoDownloader alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *apiCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        apiCfg.timeoutIntervalForRequest = 12.0;
        apiCfg.HTTPAdditionalHeaders = @{
            @"User-Agent": kBPPUserAgent,
            @"Referer": kBPPBiliReferer,
            @"X-BSB-Dylib-Internal": @"1"
        };
        _apiSession = [NSURLSession sessionWithConfiguration:apiCfg];

        NSURLSessionConfiguration *dlCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        dlCfg.timeoutIntervalForRequest = 30.0;
        dlCfg.timeoutIntervalForResource = 600.0;
        dlCfg.HTTPAdditionalHeaders = @{
            @"User-Agent": kBPPUserAgent,
            @"Referer": kBPPBiliReferer,
            @"X-BSB-Dylib-Internal": @"1"
        };
        _downloadSession = [NSURLSession sessionWithConfiguration:dlCfg delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    }
    return self;
}

- (void)cancelCurrentDownload {
    [self.activeTask cancel];
    self.activeTask = nil;
    self.isDownloading = NO;
    self.progressHandler = nil;
    self.completionHandler = nil;
}

- (void)finishWithPath:(nullable NSString *)path title:(nullable NSString *)title error:(nullable NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.isDownloading = NO;
        self.activeTask = nil;
        BPPDownloadCompletionBlock cb = self.completionHandler;
        self.completionHandler = nil;
        self.progressHandler = nil;
        if (cb) cb(path, title, error);
    });
}

- (void)reportProgress:(double)p text:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.progressHandler) {
            self.progressHandler(p, text);
        }
    });
}

- (void)downloadVideoForBVID:(NSString *)bvid
                         cid:(nullable NSString *)cid
                    progress:(nullable BPPDownloadProgressBlock)progress
                  completion:(BPPDownloadCompletionBlock)completion {
    if (![BSBBvidConverter isValidBVID:bvid]) {
        NSError *err = [NSError errorWithDomain:@"BPPVideoDownloader" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"无效的 BV 号"}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, err); });
        return;
    }

    if (self.isDownloading) {
        [self cancelCurrentDownload];
    }

    self.isDownloading = YES;
    self.pendingBVID = bvid;
    self.pendingTitle = bvid;
    self.progressHandler = progress;
    self.completionHandler = completion;

    [self reportProgress:0.02 text:@"正在获取视频信息..."];

    // Step 1: Fetch view metadata to guarantee valid CID and video title
    NSString *viewURLStr = [NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/view?bvid=%@", bvid];
    NSMutableURLRequest *viewReq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:viewURLStr]];
    [viewReq setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    __weak typeof(self) weakSelf = self;
    [[self.apiSession dataTaskWithRequest:viewReq completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isDownloading) return;

        NSString *resolvedCID = cid;
        NSString *resolvedTitle = bvid;

        if (!error && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"data"] isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = obj[@"data"];
                if ([d[@"title"] isKindOfClass:[NSString class]] && [d[@"title"] length] > 0) {
                    resolvedTitle = d[@"title"];
                }
                if (!resolvedCID.length && [d[@"cid"] isKindOfClass:[NSNumber class]]) {
                    resolvedCID = [d[@"cid"] stringValue];
                }
            }
        }

        if (!resolvedCID.length) {
            NSError *cidErr = [NSError errorWithDomain:@"BPPVideoDownloader" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"无法获取视频 CID，请先播放该视频再试"}];
            [strongSelf finishWithPath:nil title:resolvedTitle error:cidErr];
            return;
        }

        strongSelf.pendingTitle = resolvedTitle;
        [strongSelf fetchMP4URLForBVID:bvid cid:resolvedCID useHTML5:YES];
    }] resume];
}

- (void)fetchMP4URLForBVID:(NSString *)bvid cid:(NSString *)cid useHTML5:(BOOL)useHTML5 {
    [self reportProgress:0.06 text:@"正在解析高清 MP4 下载地址..."];

    NSString *urlStr = useHTML5
        ? [NSString stringWithFormat:@"https://api.bilibili.com/x/player/playurl?bvid=%@&cid=%@&qn=80&fnval=1&platform=html5&high_quality=1", bvid, cid]
        : [NSString stringWithFormat:@"https://api.bilibili.com/x/player/playurl?bvid=%@&cid=%@&qn=80&fnval=1", bvid, cid];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    [req setValue:kBPPBiliReferer forHTTPHeaderField:@"Referer"];
    [req setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    __weak typeof(self) weakSelf = self;
    [[self.apiSession dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isDownloading) return;

        NSString *mp4URL = nil;
        if (!error && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"data"] isKindOfClass:[NSDictionary class]]) {
                NSArray *durl = obj[@"data"][@"durl"];
                if ([durl isKindOfClass:[NSArray class]] && durl.count > 0 && [durl.firstObject isKindOfClass:[NSDictionary class]]) {
                    NSString *u = durl.firstObject[@"url"];
                    if ([u isKindOfClass:[NSString class]] && u.length > 0) {
                        mp4URL = u;
                    }
                }
            }
        }

        if (!mp4URL.length) {
            if (useHTML5) {
                [strongSelf fetchMP4URLForBVID:bvid cid:cid useHTML5:NO];
                return;
            }
            NSError *parseErr = error ?: [NSError errorWithDomain:@"BPPVideoDownloader"
                                                             code:-3
                                                         userInfo:@{NSLocalizedDescriptionKey: @"未能解析到直链 MP4（番剧/版权加密视频暂不支持直下）"}];
            [strongSelf finishWithPath:nil title:strongSelf.pendingTitle error:parseErr];
            return;
        }

        [strongSelf startDownloadingFileFromURL:mp4URL];
    }] resume];
}

- (void)startDownloadingFileFromURL:(NSString *)urlStr {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        NSError *err = [NSError errorWithDomain:@"BPPVideoDownloader" code:-4 userInfo:@{NSLocalizedDescriptionKey: @"视频地址无效"}];
        [self finishWithPath:nil title:self.pendingTitle error:err];
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:kBPPBiliReferer forHTTPHeaderField:@"Referer"];
    [req setValue:kBPPUserAgent forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    [self reportProgress:0.10 text:@"开始下载视频..."];
    self.activeTask = [self.downloadSession downloadTaskWithRequest:req];
    [self.activeTask resume];
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (totalBytesExpectedToWrite > 0) {
        double ratio = (double)totalBytesWritten / (double)totalBytesExpectedToWrite;
        double mbDone = (double)totalBytesWritten / (1024.0 * 1024.0);
        double mbTotal = (double)totalBytesExpectedToWrite / (1024.0 * 1024.0);
        NSString *txt = [NSString stringWithFormat:@"正在下载 %.0f%% (%.1f / %.1f MB)", ratio * 100.0, mbDone, mbTotal];
        [self reportProgress:(0.10 + ratio * 0.90) text:txt];
    } else {
        double mbDone = (double)totalBytesWritten / (1024.0 * 1024.0);
        [self reportProgress:0.5 text:[NSString stringWithFormat:@"已下载 %.1f MB...", mbDone]];
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    NSString *safeName = [NSString stringWithFormat:@"BiliPurePlus_%@.mp4", self.pendingBVID ?: @"video"];
    NSString *destPath = [NSTemporaryDirectory() stringByAppendingPathComponent:safeName];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:destPath error:nil];

    NSError *moveErr = nil;
    BOOL moved = [fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:destPath] error:&moveErr];
    if (!moved) {
        [self finishWithPath:nil title:self.pendingTitle error:moveErr];
        return;
    }

    [self finishWithPath:destPath title:self.pendingTitle error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(nullable NSError *)error {
    if (error && self.isDownloading) {
        [self finishWithPath:nil title:self.pendingTitle error:error];
    }
}

#pragma mark - Save to Photo Library

- (void)saveVideoAtPathToPhotos:(NSString *)filePath
                     completion:(void (^)(BOOL, NSError * _Nullable))completion {
    if (!filePath.length || ![[NSFileManager defaultManager] fileExistsAtPath:filePath]) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"BPPVideoDownloader" code:-5 userInfo:@{NSLocalizedDescriptionKey: @"视频文件不存在"}];
            completion(NO, err);
        }
        return;
    }

    NSURL *fileURL = [NSURL fileURLWithPath:filePath];
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
        [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:fileURL];
    } completionHandler:^(BOOL success, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(success, error);
        });
    }];
}

@end
