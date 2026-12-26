#import "../ShackPrep.h"
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 5) { fprintf(stderr, "usage: shackprep_cli input output executable-directory main(0|1)\n"); return 2; }
        NSError *error = nil;
        BOOL ok = [ShackPrep prepareBinaryAtPath:@(argv[1]) outputPath:@(argv[2]) executableDirectory:@(argv[3])
                                mainExecutable:atoi(argv[4]) != 0 error:&error];
        if (!ok) fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
        return ok ? 0 : 1;
    }
}
