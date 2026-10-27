#import "LayoutRecovery.h"

NSString *const WindowLayoutUnavailable = @"not visible to Accessibility after the move";

NSString *ApplyLayoutWithRecovery(NSString *(^apply)(void), void (^activate)(void), BOOL *retried) {
  if (retried) *retried = NO;
  NSString *problem = apply();
  if (![problem isEqualToString:WindowLayoutUnavailable]) return problem;
  if (retried) *retried = YES;
  activate();
  return apply();
}
