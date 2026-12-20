#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface VirtualScreen : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (BOOL)create;
- (void)invalidate;
@end
