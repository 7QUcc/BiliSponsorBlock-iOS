#import "BSBBvidConverter.h"
#import "BSBCoreC.h"
#import <CommonCrypto/CommonDigest.h>

@implementation BSBBvidConverter

+ (BOOL)isValidBVID:(nullable NSString *)bvid {
    if (![bvid isKindOfClass:[NSString class]] || bvid.length != 12) {
        return NO;
    }
    const char *cstr = [bvid UTF8String];
    return bsb_is_valid_bvid(cstr) ? YES : NO;
}

+ (nullable NSString *)bvidFromAID:(uint64_t)aid {
    char buf[13] = {0};
    if (!bsb_aid_to_bvid(aid, buf)) {
        return nil;
    }
    return [NSString stringWithUTF8String:buf];
}

+ (uint64_t)aidFromBVID:(nullable NSString *)bvid {
    if (![bvid isKindOfClass:[NSString class]] || bvid.length != 12) {
        return 0;
    }
    return bsb_bvid_to_aid([bvid UTF8String]);
}

+ (nullable NSString *)sha256PrefixForBVID:(NSString *)bvid length:(NSUInteger)prefixLength {
    if (!bvid.length || prefixLength == 0 || prefixLength > 64) {
        return nil;
    }
    NSData *data = [bvid dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return nil;

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);

    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex substringToIndex:MIN(prefixLength, hex.length)];
}

+ (nullable NSString *)extractBVIDFromString:(nullable NSString *)text {
    if (![text isKindOfClass:[NSString class]] || text.length < 12) {
        return nil;
    }
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"BV1[1-9A-HJ-NP-Za-km-z]{9}"
                                                        options:0
                                                          error:nil];
    });
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match || match.range.location == NSNotFound) {
        return nil;
    }
    NSString *candidate = [text substringWithRange:match.range];
    return [self isValidBVID:candidate] ? candidate : nil;
}

+ (uint64_t)extractNumericParam:(NSString *)paramName fromURLString:(nullable NSString *)urlString {
    if (![urlString isKindOfClass:[NSString class]] || !urlString.length || !paramName.length) {
        return 0;
    }
    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    if (components.queryItems.count > 0) {
        for (NSURLQueryItem *item in components.queryItems) {
            if ([item.name isEqualToString:paramName] && item.value.length > 0) {
                unsigned long long val = strtoull([item.value UTF8String], NULL, 10);
                if (val > 0) return (uint64_t)val;
            }
        }
    }

    // Fallback regex for non-standard URLs or JSON snippets: e.g. "aid":12345 or aid=12345
    NSString *pattern = [NSString stringWithFormat:@"(?:[?&/]|\"%@\"\\s*:\\s*)%@=?([0-9]{4,16})", paramName, paramName];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    if (match && match.numberOfRanges > 1) {
        NSString *numStr = [urlString substringWithRange:[match rangeAtIndex:1]];
        return (uint64_t)strtoull([numStr UTF8String], NULL, 10);
    }
    return 0;
}

@end
