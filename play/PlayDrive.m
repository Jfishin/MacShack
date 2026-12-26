#import "PlayDrive.h"
#import "ShackDrive.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface PlayDrivePicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic) UIViewController *over;
@property (nonatomic) NSURL *group;
@property (nonatomic, copy) NSString *library, *folder;
@property (nonatomic, copy) void (^done)(int, NSString *);
@end
static PlayDrivePicker *gPicker;   // a picker keeps no hold on its delegate

@implementation PlayDrivePicker
- (void)show {
    UIDocumentPickerViewController *files = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder]];
    if (self.folder.length) files.directoryURL = [NSURL fileURLWithPath:self.folder isDirectory:YES];
    files.delegate = self;
    files.modalInPresentation = YES;   // Cancel says no; a swipe says nothing to the delegate
    [self.over presentViewController:files animated:YES completion:nil];
}
- (void)end:(int)status line:(NSString *)line {
    void (^done)(int, NSString *) = self.done;
    self.done = nil;
    gPicker = nil;
    if (done) done(status, line);
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self end:ECANCELED line:@"no folder chosen"]; }
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSError *error = nil;
    if ([ShackDrive chooseFolder:urls.firstObject library:self.library group:self.group play:YES error:&error]) {
        [self end:0 line:[@"chosen: " stringByAppendingString:urls.firstObject.path ?: @"?"]];
        return;
    }
    NSString *words = error.code == ShackDriveErrorOtherFolder && self.folder.length
        ? [NSString stringWithFormat:@"Choose “%@”, the folder you chose in MacShack.", self.folder.lastPathComponent] : @"Try again, or cancel and start over in MacShack.";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:error.localizedDescription message:words preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        [self end:ECANCELED line:error.localizedDescription];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Choose Folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self show]; }]];
    // The picker is still on its way out: nothing can be presented before it is gone.
    [self.over dismissViewControllerAnimated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self.over presentViewController:alert animated:YES completion:nil];
    });
}
@end

void PlayDriveChoose(UIViewController *over, NSURL *group, NSString *library, NSString *folder, void (^done)(int, NSString *)) {
    gPicker = [PlayDrivePicker new];
    gPicker.over = over;
    gPicker.group = group;
    gPicker.library = library;
    gPicker.folder = folder;
    gPicker.done = done;
    [gPicker show];
}
