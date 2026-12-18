#import "BSBSegment.h"
#include <math.h>

@implementation BSBSegment

+ (nullable instancetype)segmentFromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;

    NSArray *segArr = dict[@"segment"];
    if (![segArr isKindOfClass:[NSArray class]] || segArr.count < 2) return nil;

    NSNumber *startNum = segArr[0];
    NSNumber *endNum   = segArr[1];
    if (![startNum isKindOfClass:[NSNumber class]] || ![endNum isKindOfClass:[NSNumber class]]) {
        return nil;
    }

    NSString *category = [dict[@"category"] isKindOfClass:[NSString class]] ? dict[@"category"] : @"";
    if (!category.length) return nil;

    BSBSegment *seg = [[BSBSegment alloc] init];
    seg.UUID = [dict[@"UUID"] isKindOfClass:[NSString class]] ? dict[@"UUID"] : [[NSUUID UUID] UUIDString];
    seg.category = category;
    seg.actionType = [dict[@"actionType"] isKindOfClass:[NSString class]] ? dict[@"actionType"] : @"skip";
    seg.startTime = [startNum doubleValue];
    seg.endTime   = [endNum doubleValue];

    id cidVal = dict[@"cid"];
    if ([cidVal isKindOfClass:[NSString class]] && [(NSString *)cidVal length] > 0) {
        seg.cid = cidVal;
    } else if ([cidVal isKindOfClass:[NSNumber class]] && [(NSNumber *)cidVal longLongValue] > 0) {
        seg.cid = [(NSNumber *)cidVal stringValue];
    }

    if ([dict[@"description"] isKindOfClass:[NSString class]]) {
        seg.segmentDescription = dict[@"description"];
    }
    if ([dict[@"videoDuration"] isKindOfClass:[NSNumber class]]) {
        seg.videoDuration = [dict[@"videoDuration"] doubleValue];
    }
    if ([dict[@"votes"] isKindOfClass:[NSNumber class]]) {
        seg.votes = [dict[@"votes"] integerValue];
    }
    if ([dict[@"locked"] isKindOfClass:[NSNumber class]]) {
        seg.locked = [dict[@"locked"] boolValue];
    }

    return seg;
}

static NSString *BSBFormatSeconds(double seconds) {
    if (seconds < 0) seconds = 0;
    NSInteger total = (NSInteger)llround(seconds);
    NSInteger h = total / 3600;
    NSInteger m = (total % 3600) / 60;
    NSInteger s = total % 60;
    if (h > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s];
    }
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)m, (long)s];
}

- (NSString *)formattedTimeRange {
    if ([self.actionType isEqualToString:@"poi"]) {
        return [NSString stringWithFormat:@"空降点 %@", BSBFormatSeconds(self.startTime)];
    }
    if ([self.actionType isEqualToString:@"full"]) {
        return @"整片标记";
    }
    return [NSString stringWithFormat:@"%@ - %@", BSBFormatSeconds(self.startTime), BSBFormatSeconds(self.endTime)];
}

@end
