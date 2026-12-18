#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BSBSettingsViewController : UITableViewController

/**
 * Presents the plugin menu wrapped in a UINavigationController from the top-most
 * visible UIViewController. Safe to call from any thread.
 */
+ (void)presentMenu;

@end

NS_ASSUME_NONNULL_END
