#import "Windows.h"
#import "LayoutRecovery.h"
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <math.h>
#import <sys/sysctl.h>

NSString * const WindowKeyID = @"id";
NSString * const WindowKeyPID = @"pid";
NSString * const WindowKeyApp = @"app";
NSString * const WindowKeyBundle = @"bundle";
NSString * const WindowKeyLaunch = @"launch";
NSString * const WindowKeyTitle = @"title";
NSString * const WindowKeyLayout = @"layout";

// How long after a move the Accessibility API may still not list the window.
static const NSTimeInterval AXLagAllowance = 1.0;

typedef AXError (*WindowIDFn)(AXUIElementRef, CGWindowID *);
static WindowIDFn windowIDFn;

BOOL WindowsAvailable(void) {
  if (!windowIDFn) windowIDFn = (WindowIDFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
  return windowIDFn != NULL;
}

#pragma mark - Accessibility helpers

static CGWindowID WindowIDOfElement(AXUIElementRef element) {
  CGWindowID windowID = 0;
  if (!WindowsAvailable() || windowIDFn(element, &windowID) != kAXErrorSuccess) return 0;
  return windowID;
}

// The windows the app currently exposes. A window on another Space is usually
// missing from this list.
static NSArray *AXWindowsOfProcess(pid_t pid) {
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  CFTypeRef raw = NULL;
  AXError error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &raw);
  CFRelease(app);
  if (error != kAXErrorSuccess || !raw) return @[];
  return CFBridgingRelease(raw);
}

static NSString *AXTitleOfElement(AXUIElementRef element) {
  CFTypeRef raw = NULL;
  if (AXUIElementCopyAttributeValue(element, kAXTitleAttribute, &raw) != kAXErrorSuccess || !raw) return nil;
  NSString *title = CFGetTypeID(raw) == CFStringGetTypeID() ? [(__bridge NSString *)raw copy] : nil;
  CFRelease(raw);
  return title;
}

static AXUIElementRef FindWindow(NSDictionary *record) CF_RETURNS_RETAINED;
static AXUIElementRef FindWindow(NSDictionary *record) {
  if (!WindowIsSameProcess(record)) return NULL;
  CGWindowID wanted = [record[WindowKeyID] unsignedIntValue];
  for (id element in AXWindowsOfProcess([record[WindowKeyPID] intValue])) {
    if (WindowIDOfElement((__bridge AXUIElementRef)element) == wanted) {
      return (AXUIElementRef)CFRetain((__bridge CFTypeRef)element);
    }
  }
  return NULL;
}

static AXUIElementRef FindWindowWaiting(NSDictionary *record, NSTimeInterval limit) CF_RETURNS_RETAINED;
static AXUIElementRef FindWindowWaiting(NSDictionary *record, NSTimeInterval limit) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:limit];
  while (YES) {
    AXUIElementRef window = FindWindow(record);
    if (window || [deadline timeIntervalSinceNow] <= 0) return window;
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  }
}

static BOOL ReadFrame(AXUIElementRef window, CGPoint *origin, CGSize *size) {
  CFTypeRef position = NULL, extent = NULL;
  BOOL ok = AXUIElementCopyAttributeValue(window, kAXPositionAttribute, &position) == kAXErrorSuccess
    && AXUIElementCopyAttributeValue(window, kAXSizeAttribute, &extent) == kAXErrorSuccess
    && AXValueGetValue((AXValueRef)position, kAXValueCGPointType, origin)
    && AXValueGetValue((AXValueRef)extent, kAXValueCGSizeType, size);
  if (position) CFRelease(position);
  if (extent) CFRelease(extent);
  return ok;
}

#pragma mark - Records

// When the process started. Prefers launchDate, which older saved records hold.
// Apps started by launchd, such as Finder, have none, so the kernel's start
// time stands in. A given process always takes the same branch.
static NSDate *ProcessStartDate(NSRunningApplication *app) {
  if (app.launchDate) return app.launchDate;
  int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, app.processIdentifier};
  struct kinfo_proc info;
  size_t size = sizeof(info);
  if (sysctl(mib, 4, &info, &size, NULL, 0) != 0 || size == 0) return nil;
  struct timeval started = info.kp_proc.p_starttime;
  return [NSDate dateWithTimeIntervalSince1970:started.tv_sec + started.tv_usec / 1e6];
}

static NSDictionary *MakeRecord(NSRunningApplication *app, CGWindowID windowID, NSString *title) {
  return @{
    WindowKeyID: @(windowID),
    WindowKeyPID: @(app.processIdentifier),
    WindowKeyApp: app.localizedName ?: @"Unknown",
    WindowKeyBundle: app.bundleIdentifier ?: @"",
    WindowKeyLaunch: @(ProcessStartDate(app).timeIntervalSince1970),
    WindowKeyTitle: title ?: @"",
  };
}

NSDictionary *WindowFocusedRecord(pid_t pid, NSString **failure) {
  NSRunningApplication *owner = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  NSString *appName = owner.localizedName ?: @"unknown app";
  if (pid <= 0 || !owner) {
    if (failure) *failure = [NSString stringWithFormat:@"No app to look at (pid %d).", pid];
    return nil;
  }

  AXUIElementRef app = AXUIElementCreateApplication(pid);
  CFTypeRef focused = NULL;
  AXError error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &focused);
  CFRelease(app);
  if (error != kAXErrorSuccess || !focused) {
    if (failure) *failure = [NSString stringWithFormat:@"%@ (pid %d) gave no focused window (AX error %d).", appName, pid, (int)error];
    return nil;
  }

  CGWindowID windowID = WindowIDOfElement((AXUIElementRef)focused);
  NSString *title = AXTitleOfElement((AXUIElementRef)focused);
  CFRelease(focused);

  if (!windowID) {
    if (failure) *failure = [NSString stringWithFormat:@"%@ (pid %d) has a focused window, but its window ID could not be read.", appName, pid];
    return nil;
  }
  if (!ProcessStartDate(owner)) {
    if (failure) *failure = [NSString stringWithFormat:@"%@ (pid %d): could not read the process start time.", appName, pid];
    return nil;
  }
  return MakeRecord(owner, windowID, title);
}

BOOL WindowIsSameProcess(NSDictionary *record) {
  NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:[record[WindowKeyPID] intValue]];
  NSDate *launch = app ? ProcessStartDate(app) : nil;
  if (!app || !launch || !record[WindowKeyLaunch]) return NO;
  BOOL sameLaunch = fabs(launch.timeIntervalSince1970 - [record[WindowKeyLaunch] doubleValue]) <= 0.001;
  BOOL sameBundle = [app.bundleIdentifier ?: @"" isEqualToString:record[WindowKeyBundle] ?: @""];
  return sameLaunch && sameBundle;
}

BOOL WindowIsLive(NSDictionary *record, NSArray *windowInfo) {
  if (!WindowIsSameProcess(record)) return NO;
  for (NSDictionary *info in windowInfo) {
    BOOL sameWindow = [info[(__bridge NSString *)kCGWindowNumber] isEqual:record[WindowKeyID]];
    BOOL sameOwner = [info[(__bridge NSString *)kCGWindowOwnerPID] isEqual:record[WindowKeyPID]];
    if (sameWindow && sameOwner) return YES;
  }
  return NO;
}

NSString *WindowDescription(NSDictionary *record) {
  NSString *title = [record[WindowKeyTitle] length] ? record[WindowKeyTitle] : @"Untitled window";
  return [NSString stringWithFormat:@"%@ — %@", record[WindowKeyApp], title];
}

#pragma mark - Reconnection

// A saved title is only a hint. Only reconnect when exactly one live AX window
// has the same nonempty title and bundle ID, and no group member claims it.
NSDictionary *WindowUniqueReplacement(NSDictionary *record, NSArray *members) {
  NSString *bundle = record[WindowKeyBundle], *title = record[WindowKeyTitle];
  if (!bundle.length || !title.length) return nil;

  // Two members that look the same make any candidate ambiguous.
  NSUInteger lookalikes = 0;
  for (NSDictionary *other in members) {
    if ([other[WindowKeyBundle] isEqual:bundle] && [other[WindowKeyTitle] isEqual:title]) lookalikes++;
  }
  if (lookalikes != 1) return nil;

  NSMutableArray *candidates = [NSMutableArray array];
  for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle]) {
    if (!ProcessStartDate(app)) continue;
    for (id element in AXWindowsOfProcess(app.processIdentifier)) {
      AXUIElementRef window = (__bridge AXUIElementRef)element;
      if (![AXTitleOfElement(window) isEqualToString:title]) continue;
      CGWindowID windowID = WindowIDOfElement(window);
      if (!windowID) continue;

      BOOL claimed = NO;
      for (NSDictionary *other in members) {
        BOOL sameWindow = [other[WindowKeyID] unsignedIntValue] == windowID && [other[WindowKeyPID] intValue] == app.processIdentifier;
        if (other != record && sameWindow && WindowIsSameProcess(other)) claimed = YES;
      }
      if (!claimed) [candidates addObject:MakeRecord(app, windowID, title)];
    }
  }
  if (candidates.count != 1) return nil;

  NSMutableDictionary *replacement = [candidates.firstObject mutableCopy];
  if (record[WindowKeyLayout]) replacement[WindowKeyLayout] = record[WindowKeyLayout];
  return replacement;
}

#pragma mark - Layout

NSDictionary *WindowCaptureLayout(NSDictionary *record) {
  AXUIElementRef window = FindWindow(record);
  if (!window) return nil;
  CGPoint origin; CGSize size;
  BOOL ok = ReadFrame(window, &origin, &size);
  CFRelease(window);
  if (!ok) return nil;

  CGPoint centre = CGPointMake(origin.x + size.width / 2, origin.y + size.height / 2);
  CGDirectDisplayID display = 0; uint32_t count = 0;
  if (CGGetDisplaysWithPoint(centre, 1, &display, &count) != kCGErrorSuccess || !count) return nil;

  CGRect bounds = CGDisplayBounds(display);
  if (bounds.size.width <= 0 || bounds.size.height <= 0) return nil;
  return @{
    @"x": @((origin.x - bounds.origin.x) / bounds.size.width),
    @"y": @((origin.y - bounds.origin.y) / bounds.size.height),
    @"w": @(size.width / bounds.size.width),
    @"h": @(size.height / bounds.size.height),
  };
}

NSString *WindowApplyLayout(NSDictionary *record, CGDirectDisplayID display) {
  NSDictionary *layout = record[WindowKeyLayout];
  if (!layout) return nil;

  // Right after a move, the app may not list the window yet.
  AXUIElementRef window = FindWindowWaiting(record, AXLagAllowance);
  if (!window) return WindowLayoutUnavailable;

  CGRect bounds = CGDisplayBounds(display);
  CGPoint origin = CGPointMake(bounds.origin.x + [layout[@"x"] doubleValue] * bounds.size.width,
                               bounds.origin.y + [layout[@"y"] doubleValue] * bounds.size.height);
  CGSize size = CGSizeMake([layout[@"w"] doubleValue] * bounds.size.width,
                           [layout[@"h"] doubleValue] * bounds.size.height);
  AXValueRef position = AXValueCreate(kAXValueCGPointType, &origin);
  AXValueRef extent = AXValueCreate(kAXValueCGSizeType, &size);
  AXError moveError = AXUIElementSetAttributeValue(window, kAXPositionAttribute, position);
  AXError resizeError = AXUIElementSetAttributeValue(window, kAXSizeAttribute, extent);
  CFRelease(position); CFRelease(extent); CFRelease(window);

  if (moveError != kAXErrorSuccess) return [NSString stringWithFormat:@"the app refused to move it (AX error %d)", (int)moveError];
  if (resizeError != kAXErrorSuccess) return [NSString stringWithFormat:@"the app refused to resize it (AX error %d)", (int)resizeError];
  return nil;
}

void WindowRaise(NSDictionary *record) {
  NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:[record[WindowKeyPID] intValue]];
  [app activateWithOptions:0];
  AXUIElementRef window = FindWindow(record);
  if (!window) return;
  AXUIElementPerformAction(window, kAXRaiseAction);
  CFRelease(window);
}

NSString *WindowRaiseChecked(NSDictionary *record, NSTimeInterval timeout) {
  if (!WindowIsSameProcess(record)) return @"the owning app has changed";
  pid_t pid = [record[WindowKeyPID] intValue];
  NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  [app activateWithOptions:0];
  AXUIElementRef element = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(element, (float)timeout);
  CFTypeRef raw = NULL;
  AXError error = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute, &raw);
  CFRelease(element);
  if (error != kAXErrorSuccess || !raw) return [NSString stringWithFormat:@"window lookup failed (AX error %d)", (int)error];
  AXUIElementRef window = NULL;
  for (id candidate in (__bridge NSArray *)raw) {
    if (WindowIDOfElement((__bridge AXUIElementRef)candidate) == [record[WindowKeyID] unsignedIntValue]) {
      window = (AXUIElementRef)CFRetain((__bridge CFTypeRef)candidate); break;
    }
  }
  CFRelease(raw);
  if (!window) return @"the app did not expose the window";
  AXUIElementSetMessagingTimeout(window, (float)timeout);
  error = AXUIElementPerformAction(window, kAXRaiseAction);
  CFRelease(window);
  return error == kAXErrorSuccess ? nil : [NSString stringWithFormat:@"raise failed (AX error %d)", (int)error];
}

BOOL WindowIsFocused(NSDictionary *record, NSTimeInterval timeout) {
  pid_t pid = [record[WindowKeyPID] intValue];
  if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid) return NO;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, (float)timeout);
  CFTypeRef raw = NULL;
  AXError error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &raw);
  CFRelease(app);
  if (error != kAXErrorSuccess || !raw) { if (raw) CFRelease(raw); return NO; }
  CGWindowID wid = WindowIDOfElement((AXUIElementRef)raw);
  CFRelease(raw);
  return wid == [record[WindowKeyID] unsignedIntValue];
}
