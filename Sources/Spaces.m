#import "Spaces.h"
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <dlfcn.h>

typedef int (*ConnectionFn)(void);
typedef CFArrayRef (*DisplaysFn)(int);
typedef CFArrayRef (*MembershipFn)(int, int, CFArrayRef);

static ConnectionFn connection;
static DisplaysFn copyDisplays;
static MembershipFn copyMembership;
static Class moveOperation;

static const int MembershipAllSpaces = 7;

static SEL InitSelector(void) { return NSSelectorFromString(@"initWithWindows:spaceID:"); }
static SEL PerformSelector(void) { return NSSelectorFromString(@"performWithWMBridgeDelegate"); }

BOOL SpacesAvailable(void) {
  void *lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
  if (!lib) return NO;
  connection = (ConnectionFn)dlsym(lib, "SLSMainConnectionID");
  copyDisplays = (DisplaysFn)dlsym(lib, "SLSCopyManagedDisplaySpaces");
  copyMembership = (MembershipFn)dlsym(lib, "SLSCopySpacesForWindows");
  moveOperation = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
  return connection && copyDisplays && copyMembership && moveOperation
    && [moveOperation instancesRespondToSelector:InitSelector()]
    && [moveOperation instancesRespondToSelector:PerformSelector()];
}

static NSString *UUIDStringForDisplay(CGDirectDisplayID display) {
  CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
  if (!uuid) return nil;
  NSString *string = CFBridgingRelease(CFUUIDCreateString(NULL, uuid));
  CFRelease(uuid);
  return string;
}

NSNumber *SpacesCurrent(void) {
  NSArray *displays = CFBridgingRelease(copyDisplays(connection()));
  CGDirectDisplayID main = [NSScreen.mainScreen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
  NSString *mainUUID = UUIDStringForDisplay(main);

  if (mainUUID) {
    for (NSDictionary *entry in displays) {
      NSString *identifier = entry[@"Display Identifier"];
      if (identifier && [identifier caseInsensitiveCompare:mainUUID] == NSOrderedSame) {
        return entry[@"Current Space"][@"id64"];
      }
    }
  }
  // With one display there is no ambiguity, whatever the identifier looks like.
  if (displays.count == 1) return displays.firstObject[@"Current Space"][@"id64"];
  return nil;
}

NSArray<NSNumber *> *SpacesContainingWindow(NSNumber *windowID) {
  return CFBridgingRelease(copyMembership(connection(), MembershipAllSpaces, (__bridge CFArrayRef)@[windowID]));
}

BOOL SpacesMoveWindow(NSNumber *windowID, NSNumber *space) {
  id (*create)(id, SEL, id, uint64_t) = (id (*)(id, SEL, id, uint64_t))objc_msgSend;
  void (*perform)(id, SEL) = (void (*)(id, SEL))objc_msgSend;

  id operation = create([moveOperation alloc], InitSelector(), @[windowID], space.unsignedLongLongValue);
  if (!operation) return NO;
  perform(operation, PerformSelector());

  for (int attempt = 0; attempt < 20; attempt++) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    if ([SpacesContainingWindow(windowID) containsObject:space]) return YES;
  }
  return NO;
}
