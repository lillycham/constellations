#import <AppKit/AppKit.h>
#import "WindowOrder.h"

static NSDictionary *window(int wid, int pid, int level, CGRect r, double alpha) {
  CFDictionaryRef bounds = CGRectCreateDictionaryRepresentation(r);
  NSDictionary *item = @{(__bridge NSString *)kCGWindowNumber: @(wid), (__bridge NSString *)kCGWindowOwnerPID: @(pid),
    (__bridge NSString *)kCGWindowLayer: @(level), (__bridge NSString *)kCGWindowAlpha: @(alpha),
    (__bridge NSString *)kCGWindowBounds: CFBridgingRelease(bounds)};
  return item;
}
int main(void) {
  @autoreleasepool {
    NSDictionary *target = window(1, 11, 0, CGRectMake(0,0,100,100), 1);
    NSDictionary *other = window(2, 22, 0, CGRectMake(50,50,100,100), 1);
    NSDictionary *group = window(3, 33, 0, CGRectMake(0,0,100,100), 1);
    NSSet *groupIDs = [NSSet setWithArray:@[@1,@3]];
    if (WindowOrderCheck(@[other,target], @[@1], groupIDs, 99).clear) return 1;
    if (!WindowOrderCheck(@[target,other], @[@1], groupIDs, 99).clear) return 2;
    if (!WindowOrderCheck(@[group,target], @[@1], groupIDs, 99).clear) return 3;
    if (!WindowOrderCheck(@[window(4, 22, 0, CGRectMake(100,0,10,10), 1),target], @[@1], groupIDs, 99).clear) return 4;
    if (!WindowOrderCheck(@[window(5, 22, 25, CGRectMake(0,0,100,100), 1),target], @[@1], groupIDs, 99).clear) return 5;
    if (!WindowOrderCheck(@[window(6, 22, 0, CGRectMake(0,0,100,100), 0),target], @[@1], groupIDs, 99).clear) return 6;
    if (!WindowOrderCheck(@[window(7, 99, 0, CGRectMake(0,0,100,100), 1),target], @[@1], groupIDs, 99).clear) return 7;
    if (WindowOrderCheck(@[other], @[@1], groupIDs, 99).clear) return 8;
    if (WindowOrderCheck(@[@{(__bridge NSString *)kCGWindowNumber: @9},target], @[@1], groupIDs, 99).clear) return 9;
    if (WindowOrderCheck(@[other,target], @[@1], groupIDs, 99).blockers[@1].count != 1) return 10;
    puts("Window ordering: overlap, group, layers, transparency, missing metadata passed.");
    return 0;
  }
}
