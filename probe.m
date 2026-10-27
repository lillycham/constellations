#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <unistd.h>

typedef int (*Connection)(void);
typedef CFArrayRef (*Displays)(int);
typedef CFArrayRef (*Membership)(int, int, CFArrayRef);

int main(int argc, const char **argv) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    if (argc > 1) {
      [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
      NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,360,160) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
      [w setTitle:@"Constellations test window"];
      [w orderFront:nil];
      printf("%ld\n", (long)w.windowNumber); fflush(stdout);
      [NSApp run];
      return 0;
    }
    void *lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    Connection connection = (Connection)dlsym(lib, "SLSMainConnectionID");
    Displays displays = (Displays)dlsym(lib, "SLSCopyManagedDisplaySpaces");
    Membership membership = (Membership)dlsym(lib, "SLSCopySpacesForWindows");
    Class cls = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
    SEL init = NSSelectorFromString(@"initWithWindows:spaceID:");
    SEL perform = NSSelectorFromString(@"performWithWMBridgeDelegate");
    if (!lib || !connection || !displays || !membership || !cls || ![cls instancesRespondToSelector:init] || ![cls instancesRespondToSelector:perform]) {
      fprintf(stderr, "Required SkyLight symbols or bridge methods unavailable.\n"); return 2;
    }
    int cid = connection();
    NSArray *all = CFBridgingRelease(displays(cid));
    NSArray *spaces = nil; NSNumber *current = nil;
    for (NSDictionary *display in all) {
      NSMutableArray *normal = [NSMutableArray array];
      for (NSDictionary *space in display[@"Spaces"]) if ([space[@"type"] intValue] == 0 && space[@"id64"]) [normal addObject:space[@"id64"]];
      if (normal.count >= 2) { spaces = normal; current = display[@"Current Space"][@"id64"]; break; }
    }
    if (!spaces || !current) { fprintf(stderr, "Need two normal Spaces on one display.\n"); return 3; }
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[0]]]; task.arguments = @[@"window"];
    NSPipe *pipe = [NSPipe pipe]; task.standardOutput = pipe;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) { fprintf(stderr, "Could not launch test window: %s\n", error.description.UTF8String); return 4; }
    NSFileHandle *handle = pipe.fileHandleForReading;
    NSData *data = [handle availableData];
    NSNumber *wid = @([[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] intValue]);
    if (wid.intValue <= 0) { [task terminate]; fprintf(stderr, "No test window ID.\n"); return 5; }
    NSArray *windows = @[wid];
    NSArray *(^readSpaces)(void) = ^{ return CFBridgingRelease(membership(cid, 7, (__bridge CFArrayRef)windows)); };
    NSArray *before = nil;
    for (int i = 0; i < 20; i++) {
      before = readSpaces();
      if (before.count == 1 && [spaces containsObject:before.firstObject]) break;
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    NSNumber *target = nil;
    for (NSNumber *s in spaces) if (![before containsObject:s]) { target = s; break; }
    if (before.count != 1 || !target || ![spaces containsObject:before.firstObject]) { [task terminate]; [task waitUntilExit]; fprintf(stderr, "Cannot establish a safe source and target for the test window (membership: %s; normal Spaces: %s).\n", before.description.UTF8String ?: "nil", spaces.description.UTF8String); return 6; }
    NSNumber *source = before.firstObject;
    BOOL (^move)(NSNumber *) = ^BOOL(NSNumber *destination) {
      id op = ((id (*)(id, SEL, id, uint64_t))objc_msgSend)([cls alloc], init, windows, destination.unsignedLongLongValue);
      if (!op) return NO;
      ((void (*)(id, SEL))objc_msgSend)(op, perform);
      for (int i = 0; i < 30; i++) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        if ([readSpaces() containsObject:destination]) return YES;
      }
      return NO;
    };
    printf("Test window %d: source %llu, target %llu\n", wid.intValue, source.unsignedLongLongValue, target.unsignedLongLongValue);
    BOOL moved = move(target);
    printf("Cross-process move verified: %s; observed %s\n", moved ? "yes" : "no", readSpaces().description.UTF8String);
    if (moved) printf("Return move verified: %s\n", move(source) ? "yes" : "no");
    [task terminate]; [task waitUntilExit];
    return moved ? 0 : 1;
  }
}
