#import <Foundation/Foundation.h>
#import "BSBSegment.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^BSBSegmentsCompletion)(NSArray<BSBSegment *> * _Nullable segments, NSError * _Nullable error);
typedef void (^BSBServerTestCompletion)(BOOL ok, NSInteger statusCode, double latencyMs, NSString * _Nullable message);

@interface BSBAPIClient : NSObject

+ (instancetype)sharedClient;

/**
 * Fetches SponsorBlock segments for the given BVID (and optional CID for multi-P filtering)
 * using the privacy-preserving SHA-256 4-char hash prefix endpoint:
 *   GET {server}/api/skipSegments/{sha256(bvid)[0:4]}
 */
- (void)fetchSegmentsForBVID:(NSString *)bvid
                         cid:(nullable NSString *)cid
                  completion:(BSBSegmentsCompletion)completion;

/**
 * Tests connectivity and latency of a BSB server node via GET /api/ready.
 */
- (void)testServerURL:(NSString *)serverURL completion:(BSBServerTestCompletion)completion;

/**
 * Fetches latest official Re:BilibiliSponsorBlock server_list JSON from GitHub.
 */
- (void)syncCommunityServerListWithCompletion:(void (^)(BOOL success, NSInteger nodeCount, NSError * _Nullable error))completion;

/**
 * Clears in-memory segment cache.
 */
- (void)clearCache;

/**
 * Checks whether a NSURLRequest was created internally by BSBAPIClient so
 * network hooks never recursively inspect BSB traffic.
 */
+ (BOOL)isInternalRequest:(nullable NSURLRequest *)request;

@end

NS_ASSUME_NONNULL_END
