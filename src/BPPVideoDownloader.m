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
@property (nonatomic, copy, nullable) NSString *pendingCID;
@property (nonatomic, copy, nullable) NSString *pendingTitle;
@property (nonatomic, strong) NSMutableArray<NSString *> *candidateDownloadURLs;
@property (nonatomic, assign) NSInteger playurlAttemptIndex;
@property (nonatomic, assign, readwrite) BOOL isDownloading;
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
        _candidateDownloadURLs = [NSMutableArray array];

        NSURLSessionConfiguration *apiCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        apiCfg.timeoutIntervalForRequest = 15.0;
        apiCfg.HTTPShouldSetCookies = YES;
        apiCfg.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        apiCfg.HTTPAdditionalHeaders = @{
            @"User-Agent": kBPPUserAgent,
            @"Referer": kBPPBiliReferer,
            @"Origin": @"https://www.bilibili.com",
            @"X-BSB-Dylib-Internal": @"1"
        };
        _apiSession = [NSURLSession sessionWithConfiguration:apiCfg];

        NSURLSessionConfiguration *dlCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        dlCfg.timeoutIntervalForRequest = 30.0;
        dlCfg.timeoutIntervalForResource = 900.0;
        dlCfg.HTTPShouldSetCookies = YES;
        dlCfg.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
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
    [self.candidateDownloadURLs removeAllObjects];
    self.progressHandler = nil;
    self.completionHandler = nil;
}

- (void)finishWithPath:(nullable NSString *)path title:(nullable NSString *)title error:(nullable NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.isDownloading = NO;
        self.activeTask = nil;
        [self.candidateDownloadURLs removeAllObjects];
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
    self.pendingCID = cid;
    self.pendingTitle = bvid;
    self.playurlAttemptIndex = 0;
    [self.candidateDownloadURLs removeAllObjects];
    self.progressHandler = progress;
    self.completionHandler = completion;

    [self reportProgress:0.02 text:@"正在获取视频信息..."];

    NSString *viewURLStr = [NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/view?bvid=%@", bvid];
    NSMutableURLRequest *viewReq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:viewURLStr]];
    [viewReq setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    __weak typeof(self) weakSelf = self;
    [[self.apiSession dataTaskWithRequest:viewReq completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isDownloading) return;

        NSString *resolvedCID = strongSelf.pendingCID;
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
                } else if (!resolvedCID.length && [d[@"pages"] isKindOfClass:[NSArray class]]) {
                    NSDictionary *firstPage = [(NSArray *)d[@"pages"] firstObject];
                    if ([firstPage isKindOfClass:[NSDictionary class]] && [firstPage[@"cid"] isKindOfClass:[NSNumber class]]) {
                        resolvedCID = [firstPage[@"cid"] stringValue];
                    }
                }
            }
        }

        if (!resolvedCID.length) {
            // Fallback to pagelist API if /view was rate-limited
            [strongSelf fetchCIDFromPagelistForBVID:bvid];
            return;
        }

        strongSelf.pendingCID = resolvedCID;
        strongSelf.pendingTitle = resolvedTitle;
        [strongSelf fetchMP4URLWithAttemptIndex:0];
    }] resume];
}

- (void)fetchCIDFromPagelistForBVID:(NSString *)bvid {
    NSString *urlStr = [NSString stringWithFormat:@"https://api.bilibili.com/x/player/pagelist?bvid=%@", bvid];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    [req setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    __weak typeof(self) weakSelf = self;
    [[self.apiSession dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isDownloading) return;

        NSString *cid = nil;
        if (!error && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"data"] isKindOfClass:[NSArray class]]) {
                NSDictionary *first = [(NSArray *)obj[@"data"] firstObject];
                if ([first isKindOfClass:[NSDictionary class]] && [first[@"cid"] isKindOfClass:[NSNumber class]]) {
                    cid = [first[@"cid"] stringValue];
                }
            }
        }

        if (!cid.length) {
            NSError *cidErr = [NSError errorWithDomain:@"BPPVideoDownloader" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"无法获取视频 CID，请检查网络后重试"}];
            [strongSelf finishWithPath:nil title:strongSelf.pendingTitle error:cidErr];
            return;
        }

        strongSelf.pendingCID = cid;
        [strongSelf fetchMP4URLWithAttemptIndex:0];
    }] resume];
}

- (NSArray<NSString *> *)playurlEndpointCandidates {
    NSString *bvid = self.pendingBVID ?: @"";
    NSString *cid = self.pendingCID ?: @"";
    uint64_t aid = [BSBBvidConverter aidFromBVID:bvid];
    return @[
        [NSString stringWithFormat:@"https://api.bilibili.com/x/player/playurl?bvid=%@&cid=%@&qn=80&fnval=1&platform=html5&high_quality=1&otype=json", bvid, cid],
        [NSString stringWithFormat:@"https://api.bilibili.com/x/player/playurl?avid=%llu&cid=%@&qn=64&fnval=1&platform=html5&high_quality=1&otype=json", aid, cid],
        [NSString stringWithFormat:@"https://api.bilibili.com/x/player/playurl?bvid=%@&cid=%@&qn=64&fnval=1&otype=json", bvid, cid]
    ];
}

- (void)fetchMP4URLWithAttemptIndex:(NSInteger)attemptIdx {
    NSArray<NSString *> *endpoints = [self playurlEndpointCandidates];
    if (attemptIdx < 0 || (NSUInteger)attemptIdx >= endpoints.count) {
        NSError *parseErr = [NSError errorWithDomain:@"BPPVideoDownloader"
                                                code:-3
                                            userInfo:@{NSLocalizedDescriptionKey: @"未能解析到直链 MP4（番剧或版权保护视频暂不支持直下）"}];
        [self finishWithPath:nil title:self.pendingTitle error:parseErr];
        return;
    }

    self.playurlAttemptIndex = attemptIdx;
    [self reportProgress:0.06 text:@"正在解析视频下载地址..."];

    NSString *urlStr = endpoints[(NSUInteger)attemptIdx];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    [req setValue:kBPPBiliReferer forHTTPHeaderField:@"Referer"];
    [req setValue:@"1" forHTTPHeaderField:@"X-BSB-Dylib-Internal"];

    __weak typeof(self) weakSelf = self;
    [[self.apiSession dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isDownloading) return;

        NSMutableArray<NSString *> *urls = [NSMutableArray array];
        if (!error && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"data"] isKindOfClass:[NSDictionary class]]) {
                NSArray *durl = obj[@"data"][@"durl"];
                if ([durl isKindOfClass:[NSArray class]] && durl.count > 0 && [durl.firstObject isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *first = durl.firstObject;
                    NSString *mainURL = first[@"url"];
                    if ([mainURL isKindOfClass:[NSString class]] && mainURL.length > 0) {
                        [urls addObject:mainURL];
                    }
                    NSArray *backups = first[@"backup_url"];
                    if ([backups isKindOfClass:[NSArray class]]) {
                        for (id bu in backups) {
                            if ([bu isKindOfClass:[NSString class]] && [(NSString *)bu length] > 0 && ![urls containsObject:bu]) {
                                [urls addObject:bu];
                            }
                        }
                    }
                }
            }
        }

        if (urls.count == 0) {
            [strongSelf fetchMP4URLWithAttemptIndex:attemptIdx + 1];
            return;
        }

        [strongSelf.candidateDownloadURLs setArray:urls];
        [strongSelf startNextCandidateDownload];
    }] resume];
}

- (void)startNextCandidateDownload {
    if (!self.isDownloading) return;
    if (self.candidateDownloadURLs.count == 0) {
        [self fetchMP4URLWithAttemptIndex:self.playurlAttemptIndex + 1];
        return;
    }

    NSString *urlStr = self.candidateDownloadURLs.firstObject;
    [self.candidateDownloadURLs removeObjectAtIndex:0];

    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        [self startNextCandidateDownload];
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
    NSInteger statusCode = 200;
    if ([downloadTask.response isKindOfClass:[NSHTTPURLResponse class]]) {
        statusCode = [(NSHTTPURLResponse *)downloadTask.response statusCode];
    }

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:location.path error:nil];
    unsigned long long fileSize = [attrs fileSize];

    // Reject HTTP 403/404 error bodies and try backup CDN mirror automatically
    if ((statusCode != 200 && statusCode != 206) || fileSize < 4096) {
        if (self.candidateDownloadURLs.count > 0 || (NSUInteger)(self.playurlAttemptIndex + 1) < [self playurlEndpointCandidates].count) {
            [self startNextCandidateDownload];
            return;
        }
        NSError *httpErr = [NSError errorWithDomain:@"BPPVideoDownloader"
                                               code:statusCode
                                           userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"视频流返回异常 (HTTP %ld)，请重试", (long)statusCode]}];
        [self finishWithPath:nil title:self.pendingTitle error:httpErr];
        return;
    }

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
    if (!error || !self.isDownloading) return;
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
        return;
    }
    if (self.candidateDownloadURLs.count > 0) {
        [self startNextCandidateDownload];
        return;
    }
    [self finishWithPath:nil title:self.pendingTitle error:error];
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

    void (^doSave)(void) = ^{
        NSURL *fileURL = [NSURL fileURLWithPath:filePath];
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:fileURL];
        } completionHandler:^(BOOL success, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(success, error);
            });
        }];
    };

    if (@available(iOS 14.0, *)) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
            if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
                doSave();
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) {
                        NSError *permErr = [NSError errorWithDomain:@"BPPVideoDownloader"
                                                               code:-6
                                                           userInfo:@{NSLocalizedDescriptionKey: @"未获得相册写入权限，请在系统设置中允许访问照片"}];
                        completion(NO, permErr);
                    }
                });
            }
        }];
    } else {
        doSave();
    }
}

@end
