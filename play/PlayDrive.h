#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
// The folder on the external drive that was chosen in MacShack, chosen here too: iOS gives each app its own access
// (host/ShackDrive.h). Files opens at `folder` where iOS allows it, and again after another folder. done, once: 0, or ECANCELED,
// and a line for the report. Main queue.
void PlayDriveChoose(UIViewController *over, NSURL *group, NSString *_Nullable folder, void (^done)(int status, NSString *line));
NS_ASSUME_NONNULL_END
