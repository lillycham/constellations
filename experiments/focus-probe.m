#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <poll.h>
#import <unistd.h>
#import "WindowOrder.h"
#import "Windows.h"
#import "Spaces.h"

typedef AXError (*AXWindowID)(AXUIElementRef, CGWindowID *);
typedef int (*Connection)(void);
typedef CGError (*Order)(int, uint32_t, int, uint32_t);
typedef CFArrayRef (*Displays)(int);
static AXWindowID getID;
static BOOL changed;

static void notify(AXObserverRef observer, AXUIElementRef element, CFStringRef name, void *context) {
  changed = YES;
}
static void tick(double seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static AXUIElementRef elementFor(pid_t pid, CGWindowID wid) CF_RETURNS_RETAINED;
static AXUIElementRef elementFor(pid_t pid, CGWindowID wid) {
  AXUIElementRef app = AXUIElementCreateApplication(pid); CFTypeRef raw = NULL; AXUIElementRef found = NULL;
  AXError error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &raw);
  if (error != kAXErrorSuccess) fprintf(stderr, "AX windows query pid=%d error=%d\n", pid, (int)error);
  if (error == kAXErrorSuccess && raw) {
    for (id object in (__bridge NSArray *)raw) {
      CGWindowID idnum = 0;
      if (getID((__bridge AXUIElementRef)object, &idnum) == kAXErrorSuccess && idnum == wid) {
        found = (AXUIElementRef)CFRetain((__bridge CFTypeRef)object); break;
      }
    }
    CFRelease(raw);
  }
  CFRelease(app); return found;
}
static BOOL focused(pid_t pid, CGWindowID wid) {
  if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid) return NO;
  AXUIElementRef app = AXUIElementCreateApplication(pid); CFTypeRef window = NULL;
  AXError result = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &window); CFRelease(app);
  CGWindowID value = 0; BOOL ok = result == kAXErrorSuccess && window && getID((AXUIElementRef)window, &value) == kAXErrorSuccess && value == wid;
  if (window) CFRelease(window); return ok;
}
static NSArray *orderedIDs(void) {
  NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  NSMutableArray *ids = [NSMutableArray array];
  for (NSDictionary *window in list) if (window[(__bridge NSString *)kCGWindowNumber]) [ids addObject:window[(__bridge NSString *)kCGWindowNumber]];
  return ids;
}
static NSArray *windowSnapshot(void) {
  return CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
}
static BOOL aboveControl(NSArray *ids, NSArray *targets, NSNumber *control) {
  NSUInteger blocker = [ids indexOfObject:control]; if (blocker == NSNotFound) return NO;
  for (NSNumber *wid in targets) { NSUInteger index = [ids indexOfObject:wid]; if (index == NSNotFound || index >= blocker) return NO; }
  return YES;
}
static NSDictionary *startWindow(NSString *path, NSString *label, int offset) {
  NSTask *task = [NSTask new]; NSPipe *pipe = [NSPipe pipe];
  task.executableURL = [NSURL fileURLWithPath:path]; task.arguments = @[@"--window", label, [@(offset) stringValue]];
  task.standardOutput = pipe; NSError *error = nil;
  if (![task launchAndReturnError:&error]) { fprintf(stderr, "Child launch failed: %s\n", error.description.UTF8String); return nil; }
  struct pollfd fd = {pipe.fileHandleForReading.fileDescriptor, POLLIN, 0};
  if (poll(&fd, 1, 5000) <= 0) { [task terminate]; [task waitUntilExit]; fprintf(stderr, "Test window startup timed out.\n"); return nil; }
  NSData *data = [pipe.fileHandleForReading availableData];
  int wid = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] intValue];
  if (wid <= 0) { [task terminate]; [task waitUntilExit]; return nil; }
  return @ {@"task": task, @"pid": @(task.processIdentifier), @"id": @(wid)};
}
static BOOL raiseOne(NSDictionary *child, BOOL adaptive, BOOL *timedOut) {
  pid_t pid = [child[@"pid"] intValue]; CGWindowID wid = [child[@"id"] unsignedIntValue];
  CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
  AXUIElementRef appElement = AXUIElementCreateApplication(pid), window = elementFor(pid, wid);
  double lookupMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  if (!window) { fprintf(stderr, "AX lookup failed for pid=%d window=%u\n", pid, wid); CFRelease(appElement); return NO; }
  AXObserverRef observer = NULL; BOOL observing = NO;
  if (adaptive && AXObserverCreate(pid, notify, &observer) == kAXErrorSuccess) {
    observing = AXObserverAddNotification(observer, appElement, kAXFocusedWindowChangedNotification, NULL) == kAXErrorSuccess;
    if (observing) CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
  }
  changed = NO;
  t = CFAbsoluteTimeGetCurrent();
  [[NSRunningApplication runningApplicationWithProcessIdentifier:pid] activateWithOptions:0];
  double activationMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  t = CFAbsoluteTimeGetCurrent();
  AXError result = AXUIElementPerformAction(window, kAXRaiseAction);
  double raiseMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  if (lookupMs > 400 || activationMs > 400 || raiseMs > 400) fprintf(stderr, "AX timing pid=%d window=%u lookup=%.1fms activate=%.1fms raise=%.1fms\n", pid, wid, lookupMs, activationMs, raiseMs);
  if (result != kAXErrorSuccess) fprintf(stderr, "AXRaise pid=%d window=%u error=%d\n", pid, wid, (int)result);
  if (adaptive) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.25];
    while (!focused(pid, wid) && [deadline timeIntervalSinceNow] > 0) {
      // Notifications wake the run loop; periodic checks handle missed or unsupported events.
      changed = NO; tick(0.005);
    }
    if (!focused(pid, wid)) *timedOut = YES;
  }
  if (observing) CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
  if (observer) CFRelease(observer);
  CFRelease(window); CFRelease(appElement); return result == kAXErrorSuccess;
}

static BOOL raiseAndWaitForOrder(NSDictionary *child, NSArray<NSNumber *> *group, BOOL *timedOut) {
  pid_t pid = [child[@"pid"] intValue]; CGWindowID wid = [child[@"id"] unsignedIntValue];
  CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
  AXUIElementRef window = elementFor(pid, wid);
  double lookupMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  if (!window) { fprintf(stderr, "AX lookup failed for pid=%d window=%u\n", pid, wid); return NO; }
  t = CFAbsoluteTimeGetCurrent();
  [[NSRunningApplication runningApplicationWithProcessIdentifier:pid] activateWithOptions:0];
  double activationMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  t = CFAbsoluteTimeGetCurrent();
  AXError result = AXUIElementPerformAction(window, kAXRaiseAction);
  double raiseMs = (CFAbsoluteTimeGetCurrent() - t) * 1000;
  if (lookupMs > 400 || activationMs > 400 || raiseMs > 400) fprintf(stderr, "AX timing pid=%d window=%u lookup=%.1fms activate=%.1fms raise=%.1fms\n", pid, wid, lookupMs, activationMs, raiseMs);
  if (result != kAXErrorSuccess) fprintf(stderr, "AXRaise pid=%d window=%u error=%d\n", pid, wid, (int)result);
  CFRelease(window);
  if (result != kAXErrorSuccess) return NO;
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.25];
  while ([deadline timeIntervalSinceNow] > 0) {
    WindowOrderResult *state = WindowOrderCheck(windowSnapshot(), @[child[@"id"]], [NSSet setWithArray:group], getpid());
    if (state.clear && focused(pid, wid)) return YES;
    tick(0.005);
  }
  *timedOut = YES;
  return YES;
}
static BOOL productRaise(NSDictionary *record, NSArray<NSNumber *> *group, BOOL *timedOut) {
  NSString *failure = WindowRaiseChecked(record, 0.25);
  if (failure) { fprintf(stderr, "Product raise failed: %s\n", failure.UTF8String); return NO; }
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.25];
  while ([deadline timeIntervalSinceNow] > 0) {
    WindowOrderResult *state = WindowOrderCheck(windowSnapshot(), @[record[WindowKeyID]], [NSSet setWithArray:group], getpid());
    if (state.clear && WindowIsFocused(record, 0.25)) return YES;
    tick(0.005);
  }
  *timedOut = YES; return YES;
}

static BOOL runAppleScript(NSString *source) {
  NSDictionary *error = nil;
  NSAppleScript *script = [[NSAppleScript alloc] initWithSource:source];
  NSAppleEventDescriptor *result = [script executeAndReturnError:&error];
  if (!result) { fprintf(stderr, "Automation failed: %s\n", error.description.UTF8String); return NO; }
  return YES;
}
static NSDictionary *findNamedWindow(NSString *bundle, NSString *fragment) {
  for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle]) {
    AXUIElementRef element = AXUIElementCreateApplication(app.processIdentifier); CFTypeRef raw = NULL;
    NSDictionary *found = nil; NSUInteger count = 0;
    if (AXUIElementCopyAttributeValue(element, kAXWindowsAttribute, &raw) == kAXErrorSuccess && raw) {
      for (id obj in (__bridge NSArray *)raw) {
        AXUIElementRef window = (__bridge AXUIElementRef)obj; CFTypeRef value = NULL;
        if (AXUIElementCopyAttributeValue(window, kAXTitleAttribute, &value) != kAXErrorSuccess || !value) continue;
        BOOL matched = CFGetTypeID(value) == CFStringGetTypeID() && [(__bridge NSString *)value containsString:fragment];
        CFRelease(value); if (!matched) continue;
        CGWindowID wid = 0; if (getID(window, &wid) == kAXErrorSuccess && wid) { found = @{@"pid": @(app.processIdentifier), @"id": @(wid)}; count++; }
      }
      CFRelease(raw);
    }
    CFRelease(element);
    if (count == 1) return found;
  }
  return nil;
}
static void cleanupReal(NSString *token, NSString *directory) {
  NSString *source = [NSString stringWithFormat:
    @"with timeout of 10 seconds\n"
     "tell application \"TextEdit\"\n"
     "repeat with d in (get every document whose name contains \"%@\")\n"
     "close d saving no\nend repeat\nend tell\n"
     "tell application \"Finder\"\n"
     "repeat with w in (get every Finder window whose name is \"%@\")\n"
     "close w\nend repeat\nend tell\nend timeout", token, token];
  if (runAppleScript(source)) {
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtPath:directory error:&error]) fprintf(stderr, "Could not remove temporary data: %s\n", error.description.UTF8String);
  } else fprintf(stderr, "Cleanup could not be confirmed; temporary data remains at %s\n", directory.UTF8String);
}
static BOOL startRealWindows(NSMutableArray *children, NSString **outToken, NSString **outDirectory) {
  NSString *token = [@"Constellations-Focus-" stringByAppendingString:NSUUID.UUID.UUIDString];
  NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:token];
  *outToken = token; *outDirectory = directory;
  NSError *error = nil;
  if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:nil error:&error]) { fprintf(stderr, "Temp directory: %s\n", error.description.UTF8String); return NO; }
  NSString *first = [NSString stringWithFormat:@"%@-A.txt", token], *second = [NSString stringWithFormat:@"%@-B.txt", token];
  for (NSString *name in @[first, second]) {
    NSString *path = [directory stringByAppendingPathComponent:name];
    if (![@"Disposable focus test.\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) { fprintf(stderr, "Temp file: %s\n", error.description.UTF8String); return NO; }
  }
  // UUID-based paths do not contain AppleScript string delimiters.
  NSString *source = [NSString stringWithFormat:
    @"with timeout of 15 seconds\n"
     "tell application \"TextEdit\"\nopen POSIX file \"%@\"\nopen POSIX file \"%@\"\nend tell\n"
     "tell application \"Finder\" to make new Finder window to POSIX file \"%@\"\nend timeout",
    [directory stringByAppendingPathComponent:first], [directory stringByAppendingPathComponent:second], directory];
  if (!runAppleScript(source)) return NO;
  NSArray *names = @[first, second, token];
  NSArray *bundles = @[@"com.apple.TextEdit", @"com.apple.TextEdit", @"com.apple.finder"];
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
  while ([deadline timeIntervalSinceNow] > 0) {
    [children removeAllObjects];
    for (NSUInteger i = 0; i < names.count; i++) {
      NSDictionary *record = findNamedWindow(bundles[i], names[i]);
      if (record) [children addObject:record]; else break;
    }
    if (children.count == 3) return YES;
    tick(0.1);
  }
  fprintf(stderr, "Could not identify all uniquely named TextEdit and Finder windows.\n"); return NO;
}

int main(int argc, const char **argv) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    if (argc == 4 && strcmp(argv[1], "--window") == 0) {
      [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
      int offset = atoi(argv[3]);
      NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(180 + offset, 200 + offset, 420, 260) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
      window.title = [NSString stringWithFormat:@"Constellations focus test: %s", argv[2]];
      [window orderFront:nil]; printf("%ld\n", (long)window.windowNumber); fflush(stdout);
      [NSApp run]; return 0;
    }
    if (argc == 2 && strcmp(argv[1], "--request-access") == 0) {
      NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
      BOOL trusted = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
      printf("Accessibility access: %s\n", trusted ? "granted" : "not yet granted");
      return trusted ? 0 : 2;
    }
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    BOOL crossSpace = argc == 2 && strcmp(argv[1], "--cross-space-smoke") == 0;
    BOOL real = crossSpace || (argc == 2 && (strcmp(argv[1], "--real") == 0 || strcmp(argv[1], "--real-smoke") == 0 || strcmp(argv[1], "--hybrid") == 0 || strcmp(argv[1], "--hybrid-smoke") == 0));
    BOOL hybrid = crossSpace || (argc == 2 && (strcmp(argv[1], "--hybrid") == 0 || strcmp(argv[1], "--hybrid-smoke") == 0));
    int repetitions = argc == 2 && (strcmp(argv[1], "--real-smoke") == 0 || strcmp(argv[1], "--hybrid-smoke") == 0) ? 1 : 5;
    BOOL slsOnly = argc == 2 && strcmp(argv[1], "--sls-only") == 0;
    if (!slsOnly && !AXIsProcessTrusted()) { fprintf(stderr, "Accessibility permission is required for this probe. No test windows were opened.\n"); return 2; }
    getID = (AXWindowID)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    void *lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    Connection connection = lib ? (Connection)dlsym(lib, "SLSMainConnectionID") : NULL;
    Order order = lib ? (Order)dlsym(lib, "SLSOrderWindow") : NULL;
    Displays displays = lib ? (Displays)dlsym(lib, "SLSCopyManagedDisplaySpaces") : NULL;
    if (!getID || !connection || !order || !displays) { fprintf(stderr, "Required APIs unavailable.\n"); return 3; }
    // This call initialises the window-management bridge on systems that need it.
    CFArrayRef displayList = displays(connection()); if (displayList) CFRelease(displayList);
    if (argc == 3 && strcmp(argv[1], "--diagnose-group") == 0) {
      NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"local.constellations.prototype"];
      NSDictionary *stored = [defaults dictionaryForKey:@"ConstellationsGroupsV1"];
      NSString *name = [NSString stringWithUTF8String:argv[2]];
      NSArray *members = stored[@"groups"][name];
      if (![members isKindOfClass:NSArray.class]) { fprintf(stderr, "Saved group unavailable.\n"); return 8; }
      if (!SpacesAvailable()) { fprintf(stderr, "Spaces unavailable.\n"); return 3; }
      NSArray *screen = windowSnapshot();
      NSArray *allWindows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
      NSMutableArray *ids = [NSMutableArray array];
      for (NSDictionary *entry in members) if (entry[WindowKeyID]) [ids addObject:entry[WindowKeyID]];
      WindowOrderResult *orderState = WindowOrderCheck(screen, ids, [NSSet setWithArray:ids], getpid());
      NSNumber *current = SpacesCurrent();
      printf("group_count=%lu current_space_available=%d missing_on_screen=%lu blocked_members=%lu\n", (unsigned long)members.count, current != nil, (unsigned long)orderState.missing.count, (unsigned long)orderState.blockers.count);
      for (NSDictionary *entry in members) {
        pid_t pid = [entry[WindowKeyPID] intValue];
        NSNumber *wid = entry[WindowKeyID]; NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        AXUIElementRef element = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(element, 0.5);
        CFTypeRef raw = NULL; AXError error = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute, &raw); CFRelease(element);
        NSUInteger count = 0; BOOL found = NO;
        if (raw && CFGetTypeID(raw) == CFArrayGetTypeID()) {
          NSArray *windows = (__bridge NSArray *)raw; count = windows.count;
          for (id obj in windows) { CGWindowID axid = 0; if (getID((__bridge AXUIElementRef)obj, &axid) == kAXErrorSuccess && axid == wid.unsignedIntValue) found = YES; }
        }
        if (raw) CFRelease(raw);
        NSArray *spaces = SpacesContainingWindow(wid);
        printf("app=%s same_process=%d known_window=%d onscreen=%d hidden=%d in_current_space=%d ax_error=%d ax_window_count=%lu target_in_ax_list=%d has_layout=%d blocker_count=%lu\n",
               [entry[WindowKeyApp] UTF8String] ?: "unknown", WindowIsSameProcess(entry), WindowIsLive(entry, allWindows),
               WindowIsLive(entry, screen), app.hidden, current && [spaces containsObject:current], (int)error,
               (unsigned long)count, found, entry[WindowKeyLayout] != nil, (unsigned long)[orderState.blockers[wid] count]);
      }
      return 0;
    }
    NSMutableArray *children = [NSMutableArray array];
    NSString *realToken = nil, *realDirectory = nil;
    NSString *path = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[0]]].URLByStandardizingPath.path;
    NSString *buildDirectory = [NSBundle.mainBundle.bundlePath.pathExtension isEqualToString:@"app"] ? [NSBundle.mainBundle.bundlePath stringByDeletingLastPathComponent] : nil;
    if (real && !startRealWindows(children, &realToken, &realDirectory)) {
      if (realToken && realDirectory) cleanupReal(realToken, realDirectory);
      return 5;
    }
    for (int i = real ? 3 : 0; i < 4; i++) {
      NSString *childPath = buildDirectory ? [buildDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"FocusWindow%d.app/Contents/MacOS/FocusWindow", i]] : path;
      NSDictionary *child = startWindow(childPath, [NSString stringWithFormat:@"%d", i], i * 25);
      if (!child) { for (NSDictionary *c in children) if (c[@"task"]) [(NSTask *)c[@"task"] terminate]; for (NSDictionary *c in children) if (c[@"task"]) [(NSTask *)c[@"task"] waitUntilExit]; if (real) cleanupReal(realToken, realDirectory); return 4; }
      [children addObject:child];
    }
    tick(0.5);
    NSArray *targets = @[children[0][@"id"], children[1][@"id"], children[2][@"id"]];
    NSDictionary *control = children[3]; int cid = connection();
    NSMutableArray *productRecords = [NSMutableArray array];
    if (hybrid) {
      for (int i = 0; i < 3; i++) {
        BOOL timeout = NO; NSString *failure = nil;
        if (!raiseOne(children[i], YES, &timeout) || timeout) { fprintf(stderr, "Could not prepare product record for target %d\n", i); break; }
        NSDictionary *record = WindowFocusedRecord([children[i][@"pid"] intValue], &failure);
        if (!record || ![record[WindowKeyID] isEqual:children[i][@"id"]]) { fprintf(stderr, "Could not identify product record: %s\n", failure.UTF8String ?: "wrong window"); break; }
        [productRecords addObject:record];
      }
      if (productRecords.count != 3) {
        for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] terminate];
        for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] waitUntilExit];
        if (real) cleanupReal(realToken, realDirectory);
        return 6;
      }
    }
    if (crossSpace) {
      NSMutableArray *crossRecords = [NSMutableArray array];
      for (NSNumber *idx in @[@0, @2]) {
        NSMutableDictionary *entry = [productRecords[idx.unsignedIntegerValue] mutableCopy];
        NSDictionary *saved = WindowCaptureLayout(entry);
        if (saved) entry[WindowKeyLayout] = saved;
        [crossRecords addObject:entry];
      }
      NSMutableDictionary *record = [productRecords[0] mutableCopy];
      NSDictionary *layout = WindowCaptureLayout(record);
      NSArray *sourceSpaces = SpacesAvailable() ? SpacesContainingWindow(record[WindowKeyID]) : nil;
      NSNumber *source = sourceSpaces.count == 1 ? sourceSpaces.firstObject : nil;
      NSNumber *destination = nil;
      CFArrayRef all = displays(cid);
      for (NSDictionary *display in (__bridge NSArray *)all) {
        NSArray *spaces = display[@"Spaces"];
        BOOL containsSource = NO;
        for (NSDictionary *space in spaces) if ([space[@"id64"] isEqual:source]) containsSource = YES;
        if (!containsSource) continue;
        for (NSDictionary *space in spaces) if ([space[@"type"] intValue] == 0 && space[@"id64"] && ![space[@"id64"] isEqual:source]) { destination = space[@"id64"]; break; }
        if (destination) break;
      }
      if (all) CFRelease(all);
      BOOL movedAway = NO, returned = NO;
      NSString *before = nil, *after = nil;
      if (layout && source && destination && [crossRecords[1] objectForKey:WindowKeyLayout]) {
        movedAway = YES;
        for (NSDictionary *entry in crossRecords) {
          if (!SpacesMoveWindow(entry[WindowKeyID], destination)) { movedAway = NO; break; }
        }
        returned = YES;
        for (NSDictionary *entry in crossRecords) {
          BOOL movedBack = SpacesMoveWindow(entry[WindowKeyID], source);
          if (!movedBack) { returned = NO; continue; }
          NSString *pre = WindowApplyLayout(entry, CGMainDisplayID());
          NSArray *screen = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
          BOOL onScreen = WindowIsLive(entry, screen);
          [[NSRunningApplication runningApplicationWithProcessIdentifier:[entry[WindowKeyPID] intValue]] activateWithOptions:0];
          tick(0.1);
          NSString *post = WindowApplyLayout(entry, CGMainDisplayID());
          NSString *raise = WindowRaiseChecked(entry, 0.25);
          printf("app=%s onscreen=%d layout_before=%s layout_after=%s checked_raise=%s\n",
                 [entry[WindowKeyApp] UTF8String], onScreen, pre ? pre.UTF8String : "ok",
                 post ? post.UTF8String : "ok", raise ? raise.UTF8String : "ok");
          if ([entry[WindowKeyID] isEqual:record[WindowKeyID]]) { before = pre; after = post; }
        }
      }
      printf("layout_captured=%d source=%d destination=%d moved_away=%d returned=%d layout_before_activation=%s layout_after_activation=%s\n",
             layout != nil, source != nil, destination != nil, movedAway, returned,
             before ? before.UTF8String : returned ? "ok" : "not-run",
             after ? after.UTF8String : returned ? "ok" : "not-run");
      for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] terminate];
      for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] waitUntilExit];
      cleanupReal(realToken, realDirectory);
      return movedAway && returned ? 0 : 7;
    }
    if (slsOnly) {
      printf("trial,action_ms,control_started_above_targets,all_above_control,sls_errors,first_error\n");
      for (int trial = 1; trial <= repetitions; trial++) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:[control[@"pid"] intValue]] activateWithOptions:0];
        tick(0.25);
        NSArray *initial = orderedIDs(); NSUInteger controlIndex = [initial indexOfObject:control[@"id"]]; BOOL startAbove = controlIndex != NSNotFound;
        for (NSNumber *wid in targets) { NSUInteger index = [initial indexOfObject:wid]; if (index == NSNotFound || controlIndex >= index) startAbove = NO; }
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent(); NSUInteger errors = 0; CGError firstError = kCGErrorSuccess;
        for (NSNumber *wid in targets) { CGError result = order(cid, wid.unsignedIntValue, 1, 0); if (result != kCGErrorSuccess) { errors++; if (!firstError) firstError = result; } }
        double ms = (CFAbsoluteTimeGetCurrent() - start) * 1000; tick(0.15);
        BOOL above = aboveControl(orderedIDs(), targets, control[@"id"]);
        printf("%d,%.1f,%d,%d,%lu,%d\n", trial, ms, startAbove, above, (unsigned long)errors, firstError); fflush(stdout);
      }
      for (NSDictionary *child in children) [(NSTask *)child[@"task"] terminate];
      for (NSDictionary *child in children) [(NSTask *)child[@"task"] waitUntilExit];
      return 0;
    }
    printf("method,trial,action_ms,baseline_ok,above_immediate,focus_immediate,all_above_control,final_focused,general_immediate,general_settled,ax_errors,timeouts,sls_errors\n");
    NSArray *methods = hybrid ? @[@"ax80", @"ax80-no-final", @"ax-hybrid", @"ax-product"] : @[@"ax80", @"ax0", @"ax-observer", @"sls-order"];
    for (NSString *method in methods) {
      for (int trial = 1; trial <= repetitions; trial++) {
        BOOL ignored = NO; BOOL controlRaised = raiseOne(control, YES, &ignored); tick(0.12);
        NSArray *initial = orderedIDs(); NSUInteger controlIndex = [initial indexOfObject:control[@"id"]];
        BOOL baseline = controlRaised && !ignored && controlIndex != NSNotFound;
        for (NSNumber *wid in targets) { NSUInteger index = [initial indexOfObject:wid]; if (index == NSNotFound || controlIndex >= index) baseline = NO; }
        if (!baseline) {
          if (trial == 1) fprintf(stderr, "%s baseline: raise=%d timeout=%d front_pid=%d expected_pid=%d control_index=%ld target_indices=%ld,%ld,%ld\n", method.UTF8String, controlRaised, ignored, NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier, [control[@"pid"] intValue], (long)controlIndex, (long)[initial indexOfObject:targets[0]], (long)[initial indexOfObject:targets[1]], (long)[initial indexOfObject:targets[2]]);
          printf("%s,%d,0,0,0,0,0,0,0,0,0,0,0\n", method.UTF8String, trial); fflush(stdout);
          continue;
        }
        NSUInteger axErrors = 0, timeouts = 0, slsErrors = 0;
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        if ([method isEqualToString:@"sls-order"]) {
          for (NSNumber *wid in targets) if (order(cid, wid.unsignedIntValue, 1, 0) != kCGErrorSuccess) slsErrors++;
          BOOL timeout = NO; if (!raiseOne(children[2], YES, &timeout)) axErrors++; if (timeout) timeouts++;
        } else {
          for (int i = 0; i < 3; i++) {
            BOOL timeout = NO;
            CFAbsoluteTime itemStart = CFAbsoluteTimeGetCurrent();
            BOOL raised = [method isEqualToString:@"ax-product"] ? productRaise(productRecords[i], targets, &timeout) :
              ([method isEqualToString:@"ax-hybrid"] ? raiseAndWaitForOrder(children[i], targets, &timeout) : raiseOne(children[i], [method isEqualToString:@"ax-observer"], &timeout));
            double itemMs = (CFAbsoluteTimeGetCurrent() - itemStart) * 1000;
            if (itemMs > 400) fprintf(stderr, "%s target=%d pid=%d window=%u call_ms=%.1f\n", method.UTF8String, i, [children[i][@"pid"] intValue], [children[i][@"id"] unsignedIntValue], itemMs);
            if (!raised) axErrors++;
            if (timeout) timeouts++;
            if ([method isEqualToString:@"ax80"] || ([method isEqualToString:@"ax80-no-final"] && i < 2)) tick(0.08);
          }
        }
        double ms = (CFAbsoluteTimeGetCurrent() - start) * 1000;
        BOOL immediateAbove = aboveControl(orderedIDs(), targets, control[@"id"]);
        BOOL immediateFocus = focused([children[2][@"pid"] intValue], [children[2][@"id"] unsignedIntValue]);
        WindowOrderResult *immediateOrder = WindowOrderCheck(windowSnapshot(), targets, [NSSet setWithArray:targets], getpid());
        // Give the server a bounded settle period before evaluating the actual order.
        tick(0.15);
        BOOL above = aboveControl(orderedIDs(), targets, control[@"id"]);
        BOOL last = focused([children[2][@"pid"] intValue], [children[2][@"id"] unsignedIntValue]);
        WindowOrderResult *settledOrder = WindowOrderCheck(windowSnapshot(), targets, [NSSet setWithArray:targets], getpid());
        if (!settledOrder.clear) fprintf(stderr, "%s trial=%d missing=%s blockers=%s\n", method.UTF8String, trial, settledOrder.missing.description.UTF8String, settledOrder.blockers.description.UTF8String);
        printf("%s,%d,%.1f,1,%d,%d,%d,%d,%d,%d,%lu,%lu,%lu\n", method.UTF8String, trial, ms, immediateAbove, immediateFocus, above, last, immediateOrder.clear, settledOrder.clear, (unsigned long)axErrors, (unsigned long)timeouts, (unsigned long)slsErrors); fflush(stdout);
      }
    }
    for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] terminate];
    for (NSDictionary *child in children) if (child[@"task"]) [(NSTask *)child[@"task"] waitUntilExit];
    if (real) cleanupReal(realToken, realDirectory);
    return 0;
  }
}
