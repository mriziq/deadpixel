#import "VirtualDisplay.h"

@interface DPDescriptor : NSObject
@property (copy) NSString *name;
@property (strong) dispatch_queue_t queue;
@property unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property unsigned int serialNumber;
@property CGSize sizeInMillimeters;
@end

@interface DPMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface DPSettings : NSObject
@property unsigned int hiDPI;
@property (copy) NSArray *modes;
@end

@interface DPDisplay : NSObject
- (instancetype)initWithDescriptor:(DPDescriptor *)descriptor;
- (BOOL)applySettings:(DPSettings *)settings;
@property (readonly) CGDirectDisplayID displayID;
@end

NSObject *DPCreateDisplay(unsigned int width, unsigned int height, unsigned int scale, CGDirectDisplayID *displayID) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    if (!descriptorClass || !modeClass || !settingsClass || !displayClass) return nil;

    @try {
        DPDescriptor *descriptor = [descriptorClass new];
        descriptor.name = @"DeadPixel Working Area";
        descriptor.queue = dispatch_get_main_queue();
        descriptor.maxPixelsWide = width * scale;
        descriptor.maxPixelsHigh = height * scale;
        descriptor.vendorID = 0x4450;
        descriptor.productID = 1;
        // macOS remembers display modes by identity. A new rectangle needs its own mode.
        unsigned int serial = (width * 65537u) ^ (height * 257u) ^ scale;
        descriptor.serialNum = serial;
        descriptor.serialNumber = serial;
        descriptor.sizeInMillimeters = CGSizeMake(width * 0.23, height * 0.23);

        DPDisplay *display = [[displayClass alloc] initWithDescriptor:descriptor];
        if (!display) return nil;
        DPMode *mode = [[modeClass alloc] initWithWidth:width height:height refreshRate:60];
        if (!mode) return nil;
        DPSettings *settings = [settingsClass new];
        settings.hiDPI = scale == 2;
        settings.modes = @[mode];
        if (![display applySettings:settings]) return nil;
        *displayID = display.displayID;
        return display;
    } @catch (NSException *exception) {
        NSLog(@"DeadPixel virtual display: %@", exception.reason);
        return nil;
    }
}
