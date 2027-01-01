// Only for testing updates: the workflow copies this into the app. When the app starts, it writes down whether macOS
// considers Full Disk Access allowed for it. 0 is allowed, 1 is denied, 2 is not decided yet.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

__attribute__((constructor)) static void probe(void) {
    @autoreleasepool {
        void *library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW);
        int (*preflight)(CFStringRef, CFDictionaryRef) = library ? dlsym(library, "TCCAccessPreflight") : NULL;
        int access = preflight ? preflight(CFSTR("kTCCServiceSystemPolicyAllFiles"), NULL) : -1;
        NSBundle *app = NSBundle.mainBundle;
        NSString *line = [NSString stringWithFormat:@"%@ %d\n", [app objectForInfoDictionaryKey:@"CFBundleVersion"], access];
        NSString *path = [NSString stringWithFormat:@"/tmp/probe-%@", app.bundleIdentifier];
        [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}
