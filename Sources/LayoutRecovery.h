#import <Foundation/Foundation.h>

extern NSString *const WindowLayoutUnavailable;

// Retry only when the window is missing from the app's Accessibility list.
NSString *ApplyLayoutWithRecovery(NSString *(^apply)(void), void (^activate)(void), BOOL *retried);
