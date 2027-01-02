// Most people have a Retina display, and GitHub's Macs don't. This adds one that isn't really there, and makes it the main
// display for as long as it runs. If the main display is one already, there's nothing to do.
//
//     clang -fobjc-arc -framework Cocoa -o retina-display Scripts/retina-display.m && ./retina-display
//
// It uses private parts of macOS. That's fine for tests, but nothing for an app.
#import <Cocoa/Cocoa.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)width height:(unsigned)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned hiDPI;
@property(nonatomic, strong) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, strong) NSString *name;
@property(nonatomic) unsigned maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

/// Prints the size of the main display, and returns how many pixels it has for each point.
static size_t describeMainDisplay(void) {
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
    size_t width = CGDisplayModeGetWidth(mode), pixels = CGDisplayModeGetPixelWidth(mode);
    printf("The main display has %zux%zu points, and is %zu pixels wide.\n", width, CGDisplayModeGetHeight(mode), pixels);
    fflush(stdout);
    CGDisplayModeRelease(mode);
    return width > 0 ? pixels / width : 0;
}

int main(void) {
    @autoreleasepool {
        if (describeMainDisplay() > 1) return 0;
        const unsigned width = 1600, height = 1000;
        CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        descriptor.queue = dispatch_get_main_queue();
        descriptor.name = @"Retina";
        descriptor.maxPixelsWide = width * 2;
        descriptor.maxPixelsHigh = height * 2;
        descriptor.sizeInMillimeters = CGSizeMake(344, 215);
        descriptor.productID = descriptor.vendorID = descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        settings.hiDPI = 1;
        settings.modes = @[ [[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:width
                                                                                      height:height
                                                                                 refreshRate:60] ];
        if (![display applySettings:settings]) return 1;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];

        CGDirectDisplayID previous = CGMainDisplayID();
        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayOrigin(change, display.displayID, 0, 0);
        CGConfigureDisplayOrigin(change, previous, width, 0);
        CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];

        describeMainDisplay();
        [NSRunLoop.mainRunLoop run];
    }
}
