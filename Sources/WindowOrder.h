#import <AppKit/AppKit.h>

// The input is a front-to-back CGWindowListCopyWindowInfo snapshot. Group
// windows may overlap each other. Only overlapping, nontransparent, normal
// windows from other processes can block a member.
@interface WindowOrderResult : NSObject
@property (nonatomic, readonly) NSArray<NSNumber *> *missing;
@property (nonatomic, readonly) NSDictionary<NSNumber *, NSArray<NSNumber *> *> *blockers;
@property (nonatomic, readonly) BOOL clear;
@end

WindowOrderResult *WindowOrderCheck(NSArray<NSDictionary *> *snapshot,
                                    NSArray<NSNumber *> *wanted,
                                    NSSet<NSNumber *> *group,
                                    pid_t ownPID);
