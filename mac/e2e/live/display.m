// A second display that is not there: 1x, 2560 by 1440 or what you say, for as long as this runs. For tests of an external monitor, or of a small screen.
// Private API (the one display tools use). Usage: display [SECONDS [WIDTH HEIGHT]]
#import <AppKit/AppKit.h>
#import <objc/message.h>

@interface CGVirtualDisplayMode : NSObject - (instancetype)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r; @end
@interface CGVirtualDisplaySettings : NSObject @property unsigned hiDPI; @property (copy) NSArray *modes; @end
@interface CGVirtualDisplayDescriptor : NSObject
@property (strong) dispatch_queue_t queue; @property (copy) NSString *name; @property unsigned maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum; @property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject @property (readonly) unsigned displayID; - (instancetype)initWithDescriptor:(id)d; - (BOOL)applySettings:(id)s; @end

int main(int argc, char **argv) { @autoreleasepool {
    unsigned wide = argc > 3 ? atoi(argv[2]) : 2560, high = argc > 3 ? atoi(argv[3]) : 1440;
    CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    d.queue = dispatch_get_main_queue(); d.name = @"iFind test display"; d.maxPixelsWide = wide; d.maxPixelsHigh = high;
    d.sizeInMillimeters = CGSizeMake(600, 340); d.productID = 0x4649; d.vendorID = 0x4e44; d.serialNum = 1;
    CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    CGVirtualDisplaySettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    s.hiDPI = 0; s.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:wide height:high refreshRate:60]];
    BOOL ok = [display applySettings:s];
    printf("display %u %s\n", display.displayID, ok ? "on" : "refused"); fflush(stdout);
    [NSApplication sharedApplication];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:argc > 1 ? atof(argv[1]) : 600]];
} }
