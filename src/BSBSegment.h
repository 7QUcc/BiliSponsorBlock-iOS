#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BSBSegment : NSObject

@property (nonatomic, copy) NSString *UUID;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *actionType; // @"skip", @"mute", @"full", @"poi", @"chapter"
@property (nonatomic, copy, nullable) NSString *cid;
@property (nonatomic, copy, nullable) NSString *segmentDescription;
@property (nonatomic, assign) double startTime;
@property (nonatomic, assign) double endTime;
@property (nonatomic, assign) double videoDuration;
@property (nonatomic, assign) NSInteger votes;
@property (nonatomic, assign) BOOL locked;

// Per-playback runtime state
@property (nonatomic, assign) BOOL skippedOnce;
@property (nonatomic, assign) BOOL userUndid;
@property (nonatomic, assign) BOOL manualPromptShown;

+ (nullable instancetype)segmentFromDictionary:(NSDictionary *)dict;
- (NSString *)formattedTimeRange;

@end

NS_ASSUME_NONNULL_END
