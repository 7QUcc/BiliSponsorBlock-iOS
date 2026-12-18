#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BSBBvidConverter : NSObject

+ (BOOL)isValidBVID:(nullable NSString *)bvid;
+ (nullable NSString *)bvidFromAID:(uint64_t)aid;
+ (uint64_t)aidFromBVID:(nullable NSString *)bvid;

/**
 * Returns lowercase hex SHA-256 hash prefix (default 4 chars) for SponsorBlock privacy API.
 */
+ (nullable NSString *)sha256PrefixForBVID:(NSString *)bvid length:(NSUInteger)prefixLength;

/**
 * Extracts BV ID (e.g. BV1bY4y1v7Mb) from any URL or arbitrary string.
 */
+ (nullable NSString *)extractBVIDFromString:(nullable NSString *)text;

/**
 * Extracts numeric aid or cid query/path parameter from URL string.
 */
+ (uint64_t)extractNumericParam:(NSString *)paramName fromURLString:(nullable NSString *)urlString;

@end

NS_ASSUME_NONNULL_END
