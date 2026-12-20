#import "VirtualScreen.h"

// Minimal subset of the local MacRemote bridge. CGVirtualDisplay is private.
// This class never changes the mirror set, primary screen or physical display modes.
@interface CGVirtualDisplayMode : NSObject
@property (readonly, nonatomic) double refreshRate;
@property (readonly, nonatomic) NSUInteger width;
@property (readonly, nonatomic) NSUInteger height;
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) NSUInteger hiDPI;
@property (retain, nonatomic) NSArray<CGVirtualDisplayMode *> *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) dispatch_queue_t queue;
@property (retain, nonatomic) NSString *name;
@property (nonatomic) NSUInteger maxPixelsWide;
@property (nonatomic) NSUInteger maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) uint32_t productID;
@property (nonatomic) uint32_t vendorID;
@property (nonatomic) uint32_t serialNum;
@end

@interface CGVirtualDisplay : NSObject
@property (readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation VirtualScreen {
    CGVirtualDisplay *_display;
}
- (CGDirectDisplayID)displayID { return _display.displayID; }
- (void)invalidate { _display = nil; }
- (BOOL)create {
    @try {
        CGVirtualDisplayDescriptor *descriptor = [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
        if (!descriptor) return NO;
        descriptor.name = @"AnyScribble iPad";
        descriptor.queue = dispatch_get_main_queue();
        descriptor.maxPixelsWide = 2732;
        descriptor.maxPixelsHigh = 1572;
        descriptor.sizeInMillimeters = CGSizeMake(262, 151);
        descriptor.vendorID = 0x4153;
        descriptor.productID = 0x4950;
        descriptor.serialNum = 0x41534950;
        CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
            initWithWidth:1366 height:786 refreshRate:60.0];
        CGVirtualDisplaySettings *settings = [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
        if (!mode || !settings) return NO;
        settings.hiDPI = 1;
        settings.modes = @[mode];
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        if (!display || ![display applySettings:settings] || !display.displayID) return NO;
        _display = display;
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
@end
