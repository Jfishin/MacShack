#pragma once
#import <Foundation/Foundation.h>

// A .NET single-file app: CoreCLR is in the program itself and compiles as it runs (Dungeon Munchies 2). Told by the
// JIT call and the runtime's settings prefix both being named in the executable. Such a game is prepared as a JIT game
// and gets a 1 GB pool, the size CoreCLR reserves for its code in one piece (host/ShackTrapJIT.c).
static inline BOOL ShackIsDotNetApp(NSString *executable) {
    NSData *file = [NSData dataWithContentsOfFile:executable options:NSDataReadingMappedIfSafe error:NULL];
    return file && memmem(file.bytes, file.length, "pthread_jit_write_protect_np", 28) && memmem(file.bytes, file.length, "DOTNET_", 7);
}
