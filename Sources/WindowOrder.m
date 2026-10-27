#import "WindowOrder.h"

@interface WindowOrderResult ()
@property (nonatomic, readwrite) NSArray<NSNumber *> *missing;
@property (nonatomic, readwrite) NSDictionary<NSNumber *, NSArray<NSNumber *> *> *blockers;
@end
@implementation WindowOrderResult
- (BOOL)clear { return self.missing.count == 0 && self.blockers.count == 0; }
@end

#define NumberKey ((__bridge NSString *)kCGWindowNumber)
#define PIDKey ((__bridge NSString *)kCGWindowOwnerPID)
#define LayerKey ((__bridge NSString *)kCGWindowLayer)
#define BoundsKey ((__bridge NSString *)kCGWindowBounds)
#define AlphaKey ((__bridge NSString *)kCGWindowAlpha)

static BOOL Bounds(NSDictionary *info, CGRect *bounds) {
  NSDictionary *value = info[BoundsKey];
  return [value isKindOfClass:NSDictionary.class]
    && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, bounds)
    && !CGRectIsNull(*bounds) && !CGRectIsEmpty(*bounds);
}

WindowOrderResult *WindowOrderCheck(NSArray<NSDictionary *> *snapshot,
                                    NSArray<NSNumber *> *wanted,
                                    NSSet<NSNumber *> *group,
                                    pid_t ownPID) {
  NSMutableArray *missing = [NSMutableArray array];
  NSMutableDictionary *blocked = [NSMutableDictionary dictionary];
  for (NSNumber *wid in wanted) {
    NSUInteger index = [snapshot indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
      return [entry[NumberKey] isEqual:wid];
    }];
    CGRect target;
    if (index == NSNotFound || !Bounds(snapshot[index], &target)
        || ![snapshot[index][LayerKey] isKindOfClass:NSNumber.class]
        || [snapshot[index][LayerKey] intValue] != 0) {
      [missing addObject:wid]; continue;
    }
    NSMutableArray *above = [NSMutableArray array];
    for (NSUInteger j = 0; j < index; j++) {
      NSDictionary *other = snapshot[j];
      NSNumber *otherID = other[NumberKey], *pid = other[PIDKey], *layer = other[LayerKey];
      if (![otherID isKindOfClass:NSNumber.class] || ![pid isKindOfClass:NSNumber.class] || ![layer isKindOfClass:NSNumber.class]) {
        // Unknown metadata cannot establish that the target is unobstructed.
        [missing addObject:wid]; break;
      }
      if ([group containsObject:otherID] || pid.intValue == ownPID || layer.intValue != 0) continue;
      NSNumber *alpha = other[AlphaKey]; if ([alpha isKindOfClass:NSNumber.class] && alpha.doubleValue <= 0) continue;
      CGRect frame;
      if (!Bounds(other, &frame)) { [missing addObject:wid]; break; }
      if (CGRectIntersectsRect(target, frame)) [above addObject:otherID];
    }
    if (above.count) blocked[wid] = above;
  }
  WindowOrderResult *result = [WindowOrderResult new];
  result.missing = missing; result.blockers = blocked; return result;
}
