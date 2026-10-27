#import <Foundation/Foundation.h>
#import "LayoutRecovery.h"

int main(void) {
  @autoreleasepool {
    __block NSUInteger calls = 0, activations = 0; BOOL retried = NO;
    NSString *result = ApplyLayoutWithRecovery(^NSString *{ calls++; return nil; }, ^{ activations++; }, &retried);
    if (result || calls != 1 || activations || retried) return 1;
    calls = activations = 0;
    result = ApplyLayoutWithRecovery(^NSString *{ calls++; return @"resize failed"; }, ^{ activations++; }, &retried);
    if (![result isEqual:@"resize failed"] || calls != 1 || activations || retried) return 2;
    calls = activations = 0;
    result = ApplyLayoutWithRecovery(^NSString *{ calls++; return calls == 1 ? WindowLayoutUnavailable : nil; }, ^{ activations++; }, &retried);
    if (result || calls != 2 || activations != 1 || !retried) return 3;
    calls = activations = 0;
    result = ApplyLayoutWithRecovery(^NSString *{ calls++; return WindowLayoutUnavailable; }, ^{ activations++; }, &retried);
    if (![result isEqual:WindowLayoutUnavailable] || calls != 2 || activations != 1 || !retried) return 4;
    puts("Layout recovery: successful, unrelated error, retry success and retry failure passed.");
    return 0;
  }
}
