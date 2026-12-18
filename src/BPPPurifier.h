#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BPPPurifier : NSObject

+ (instancetype)sharedPurifier;

/**
 * Installs zero-dependency ObjC runtime hooks for:
 *  - Splash ad suppression (JSON + Splash ViewControllers)
 *  - Feed / detail ad card & keyword filtering (NSJSONSerialization)
 *  - Bottom TabBar cleanup (hide Publish / VIP Mall)
 *  - Share URL tracker stripping (UIPasteboard + UIActivityViewController)
 */
- (void)installHooks;

/**
 * Cleans any Bilibili URLs inside a text string (strips vd_source, spm_id_from, share_*, etc.).
 */
+ (NSString *)cleanShareString:(NSString *)input;

@property (nonatomic, copy, readonly) NSArray<NSString *> *hookedTargetSummary;

@end

NS_ASSUME_NONNULL_END
