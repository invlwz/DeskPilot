#import "Virtual.h"
#import <AppKit/AppKit.h>

// Resolve optional CoreGraphics classes at runtime. All objects belong to this process.
@interface NSObject (DeskPilotDisplay)
- (instancetype)initWithDescriptor:(id)descriptor;
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)rate;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
- (void)setSizeInMillimeters:(CGSize)size;
- (void)setQueue:(dispatch_queue_t)queue;
@end
static id companion;
uint32_t companionID(void) { return companion ? [companion displayID] : 0; }
void releaseCompanion(void) { companion=nil; }
static uint32_t createScreen(int w,int h,int pw,int ph,double hz,BOOL main) {
    if(companion) return 0;
    @autoreleasepool {
        @try {
            id desc=[NSClassFromString(@"CGVirtualDisplayDescriptor") new];
            id mode=[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:hz];
            id settings=[NSClassFromString(@"CGVirtualDisplaySettings") new];
            if(!desc || !mode || !settings) return 0;
            [desc setValuesForKeysWithDictionary:@{@"name":(main ? @"DeskPilot HiDPI":@"DeskPilot iPad"), @"vendorID":@0xF0F1,
                @"productID":(main ? @0xD502:@0xD501), @"serialNum":(main ? @2:@1), @"maxPixelsWide":@(pw), @"maxPixelsHigh":@(ph)}];
            [desc setSizeInMillimeters:CGSizeMake(pw*25.4/220,ph*25.4/220)];
            [desc setQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0)];
            [settings setValue:@(pw==2*w) forKey:@"hiDPI"];
            [settings setValue:@[mode] forKey:@"modes"];
            id screen=[[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:desc];
            if (![screen applySettings:settings]) return 0;
            companion=screen;
            return [screen displayID];
        } @catch(NSException *e) { releaseCompanion(); return 0; }
    }
}

uint32_t attachCompanion(int w,int h,int pw,int ph,double hz) {
    return createScreen(w,h,pw,ph,hz,NO);
}
uint32_t attachHiDPI(int w,int h,double hz) {
    return createScreen(w,h,2*w,2*h,hz,YES);
}
