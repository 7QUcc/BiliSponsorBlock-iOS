#import "BSBAPIClient.h"
#import "BSBConfig.h"
#import "BSBBvidConverter.h"

static NSString *const kBSBInternalHeaderKey = @"X-BSB-Dylib-Internal";
static NSString *const kBSBServerListURL     = @"https://raw.githubusercontent.com/BilibiliSponsorBlock/server_list/main/data/servers.json";
static const NSTimeInterval kBSBCacheTTL     = 600.0; // 10 minutes

@interface BSBCacheEntry : NSObject
@property (nonatomic, strong) NSDictionary<NSString *, NSArray<BSBSegment *> *> *videosByBVID;
@property (nonatomic, assign) NSTimeInterval fetchedAt;
@property (nonatomic, copy) NSString *serverURL;
@end

@implementation BSBCacheEntry
@end

@interface BSBAPIClient ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, BSBCacheEntry *> *hashBucketCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<void (^)(BSBCacheEntry * _Nullable, NSError * _Nullable)> *> *inflightRequests;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
@end

@implementation BSBAPIClient

+ (instancetype)sharedClient {
    static BSBAPIClient *client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[BSBAPIClient alloc] init];
    });
    return client;
}

+ (BOOL)isInternalRequest:(nullable NSURLRequest *)request {
    if (!request) return NO;
    return [request valueForHTTPHeaderField:kBSBInternalHeaderKey].length > 0;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 8.0;
        cfg.timeoutIntervalForResource = 12.0;
        cfg.HTTPAdditionalHeaders = @{
            @"User-Agent": @"BiliSponsorBlock-iOS-Dylib/1.0",
            kBSBInternalHeaderKey: @"1"
        };
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _hashBucketCache = [NSMutableDictionary dictionary];
        _inflightRequests = [NSMutableDictionary dictionary];
        _syncQueue = dispatch_queue_create("com.bsb.ios.apiclient.sync", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)clearCache {
    dispatch_async(self.syncQueue, ^{
        [self.hashBucketCache removeAllObjects];
    });
}

- (NSArray<BSBSegment *> *)filterSegments:(nullable NSArray<BSBSegment *> *)rawSegments forCID:(nullable NSString *)cid {
    if (!rawSegments.count) return @[];
    NSMutableArray<BSBSegment *> *result = [NSMutableArray arrayWithCapacity:rawSegments.count];
    for (BSBSegment *seg in rawSegments) {
        // Clone runtime flags for each fresh playback session
        BSBSegment *copy = [[BSBSegment alloc] init];
        copy.UUID = seg.UUID;
        copy.category = seg.category;
        copy.actionType = seg.actionType;
        copy.cid = seg.cid;
        copy.segmentDescription = seg.segmentDescription;
        copy.startTime = seg.startTime;
        copy.endTime = seg.endTime;
        copy.videoDuration = seg.videoDuration;
        copy.votes = seg.votes;
        copy.locked = seg.locked;

        if (cid.length > 0 && copy.cid.length > 0 && ![copy.cid isEqualToString:@"0"]) {
            if (![copy.cid isEqualToString:cid]) {
                continue;
            }
        }
        [result addObject:copy];
    }

    [result sortUsingComparator:^NSComparisonResult(BSBSegment *a, BSBSegment *b) {
        if (a.startTime < b.startTime) return NSOrderedAscending;
        if (a.startTime > b.startTime) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return result;
}

- (void)fetchSegmentsForBVID:(NSString *)bvid
                         cid:(nullable NSString *)cid
                  completion:(BSBSegmentsCompletion)completion {
    if (![BSBBvidConverter isValidBVID:bvid]) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(@[], nil);
            });
        }
        return;
    }

    NSString *prefix = [BSBBvidConverter sha256PrefixForBVID:bvid length:4];
    if (!prefix.length) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(@[], nil);
            });
        }
        return;
    }

    NSString *serverURL = [BSBConfig sharedConfig].serverURL;
    NSString *bucketKey = [NSString stringWithFormat:@"%@|%@", serverURL, prefix];

    dispatch_async(self.syncQueue, ^{
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        BSBCacheEntry *cached = self.hashBucketCache[bucketKey];
        if (cached && (now - cached.fetchedAt) < kBSBCacheTTL) {
            NSArray<BSBSegment *> *filtered = [self filterSegments:cached.videosByBVID[bvid] forCID:cid];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(filtered, nil);
                });
            }
            return;
        }

        void (^callback)(BSBCacheEntry * _Nullable, NSError * _Nullable) = ^(BSBCacheEntry * _Nullable entry, NSError * _Nullable error) {
            NSArray<BSBSegment *> *filtered = entry ? [self filterSegments:entry.videosByBVID[bvid] forCID:cid] : nil;
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(filtered, error);
                });
            }
        };

        NSMutableArray *waiters = self.inflightRequests[bucketKey];
        if (waiters) {
            [waiters addObject:callback];
            return;
        }
        self.inflightRequests[bucketKey] = [NSMutableArray arrayWithObject:callback];

        // Build query with all supported categories & actionTypes so user policy changes don't require refetching
        NSMutableArray<NSString *> *catKeys = [NSMutableArray array];
        for (BSBCategoryInfo *cat in [BSBConfig allCategories]) {
            [catKeys addObject:cat.key];
        }
        NSData *catJson = [NSJSONSerialization dataWithJSONObject:catKeys options:0 error:nil];
        NSString *catParam = catJson ? [[NSString alloc] initWithData:catJson encoding:NSUTF8StringEncoding] : @"[\"sponsor\"]";

        NSString *actionTypesParam = @"[\"skip\",\"mute\",\"full\",\"poi\"]";

        NSURLComponents *comps = [NSURLComponents componentsWithString:[NSString stringWithFormat:@"%@/api/skipSegments/%@", serverURL, prefix]];
        comps.queryItems = @[
            [NSURLQueryItem queryItemWithName:@"categories" value:catParam],
            [NSURLQueryItem queryItemWithName:@"actionTypes" value:actionTypesParam]
        ];

        NSURL *url = comps.URL;
        if (!url) {
            NSArray *callbacks = [self.inflightRequests[bucketKey] copy];
            [self.inflightRequests removeObjectForKey:bucketKey];
            NSError *err = [NSError errorWithDomain:@"BSBAPIClient" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid API URL"}];
            for (void (^cb)(BSBCacheEntry *, NSError *) in callbacks) {
                cb(nil, err);
            }
            return;
        }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"GET";
        [req setValue:@"1" forHTTPHeaderField:kBSBInternalHeaderKey];

        NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
            NSHTTPURLResponse *httpResp = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
            BSBCacheEntry *newEntry = nil;
            NSError *finalError = error;

            if (!error && httpResp) {
                if (httpResp.statusCode == 404) {
                    // 404 means no segments found for this hash prefix; cache empty bucket
                    newEntry = [[BSBCacheEntry alloc] init];
                    newEntry.videosByBVID = @{};
                    newEntry.fetchedAt = [[NSDate date] timeIntervalSince1970];
                    newEntry.serverURL = serverURL;
                } else if (httpResp.statusCode == 200 && data.length > 0) {
                    NSError *jsonErr = nil;
                    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
                    if (!jsonErr && [root isKindOfClass:[NSArray class]]) {
                        NSMutableDictionary<NSString *, NSArray<BSBSegment *> *> *map = [NSMutableDictionary dictionary];
                        for (id videoObj in (NSArray *)root) {
                            if (![videoObj isKindOfClass:[NSDictionary class]]) continue;
                            NSString *vid = videoObj[@"videoID"];
                            NSArray *segs = videoObj[@"segments"];
                            if (![vid isKindOfClass:[NSString class]] || ![segs isKindOfClass:[NSArray class]]) continue;

                            NSMutableArray<BSBSegment *> *parsed = [NSMutableArray array];
                            for (id segDict in segs) {
                                BSBSegment *s = [BSBSegment segmentFromDictionary:segDict];
                                if (s) [parsed addObject:s];
                            }
                            map[vid] = parsed;
                        }
                        newEntry = [[BSBCacheEntry alloc] init];
                        newEntry.videosByBVID = [map copy];
                        newEntry.fetchedAt = [[NSDate date] timeIntervalSince1970];
                        newEntry.serverURL = serverURL;
                    } else {
                        finalError = jsonErr ?: [NSError errorWithDomain:@"BSBAPIClient" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"Invalid JSON response"}];
                    }
                } else {
                    finalError = [NSError errorWithDomain:@"BSBAPIClient"
                                                     code:httpResp.statusCode
                                                 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"HTTP %ld", (long)httpResp.statusCode]}];
                }
            }

            dispatch_async(self.syncQueue, ^{
                if (newEntry) {
                    // Prevent unbounded memory growth
                    if (self.hashBucketCache.count > 128) {
                        [self.hashBucketCache removeAllObjects];
                    }
                    self.hashBucketCache[bucketKey] = newEntry;
                }
                NSArray *callbacks = [self.inflightRequests[bucketKey] copy];
                [self.inflightRequests removeObjectForKey:bucketKey];
                for (void (^cb)(BSBCacheEntry *, NSError *) in callbacks) {
                    cb(newEntry, finalError);
                }
            });
        }];
        [task resume];
    });
}

- (void)testServerURL:(NSString *)serverURL completion:(BSBServerTestCompletion)completion {
    NSString *base = [serverURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([base hasSuffix:@"/"]) {
        base = [base substringToIndex:base.length - 1];
    }
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:@"/api/ready"]];
    if (!url) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, 0, 0, @"服务器地址格式无效");
            });
        }
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    req.timeoutInterval = 6.0;
    [req setValue:@"1" forHTTPHeaderField:kBSBInternalHeaderKey];

    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        double latencyMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0;
        NSHTTPURLResponse *httpResp = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSInteger code = httpResp ? httpResp.statusCode : 0;
        BOOL ok = (!error && code >= 200 && code < 300);
        NSString *msg = ok ? [NSString stringWithFormat:@"连接成功 (%.0f ms)", latencyMs]
                           : (error ? error.localizedDescription : [NSString stringWithFormat:@"HTTP %ld", (long)code]);
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(ok, code, latencyMs, msg);
            });
        }
    }];
    [task resume];
}

- (void)syncCommunityServerListWithCompletion:(void (^)(BOOL, NSInteger, NSError * _Nullable))completion {
    NSURL *url = [NSURL URLWithString:kBSBServerListURL];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    req.timeoutInterval = 10.0;
    [req setValue:@"1" forHTTPHeaderField:kBSBInternalHeaderKey];

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *httpResp = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        if (error || !httpResp || httpResp.statusCode != 200 || !data.length) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, 0, error ?: [NSError errorWithDomain:@"BSBAPIClient" code:httpResp.statusCode userInfo:nil]);
                });
            }
            return;
        }
        [[BSBConfig sharedConfig] updateServerNodesFromJSON:data];
        NSInteger count = [BSBConfig sharedConfig].serverNodes.count;
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(count > 0, count, nil);
            });
        }
    }];
    [task resume];
}

@end
