#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>

typedef int (*Connection)(void);
typedef CFArrayRef (*Displays)(int);
typedef CFArrayRef (*Membership)(int, int, CFArrayRef);
typedef AXError (*WindowID)(AXUIElementRef, CGWindowID *);
static Connection connection;
static Displays displays;
static Membership membership;
static WindowID windowID;
static Class operationClass;
static NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *groups;
static NSMutableArray<NSString *> *recentGroups;
static NSStatusItem *status;
static pid_t lastExternalPID;
static NSString * const storageKey = @"ConstellationsGroupsV1";
static void showConfirmation(NSString *message) {
  status.button.title = [@"✦ " stringByAppendingString:message];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ status.button.title = @"✦"; });
}

static void saveGroups(void) {
  [NSUserDefaults.standardUserDefaults setObject:@{@"groups": groups, @"recent": recentGroups} forKey:storageKey];
}

static CGDirectDisplayID activeDisplay(void) {
  return [NSScreen.mainScreen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
}

static BOOL sameProcess(NSDictionary *item) {
  NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:[item[@"pid"] intValue]];
  NSDate *launch = app.launchDate;
  return app && launch && item[@"launch"] && fabs(launch.timeIntervalSince1970 - [item[@"launch"] doubleValue]) <= 0.001 && [app.bundleIdentifier ?: @"" isEqualToString:item[@"bundle"] ?: @""];
}

static AXUIElementRef findWindow(NSDictionary *item) CF_RETURNS_RETAINED;
static AXUIElementRef findWindow(NSDictionary *item) {
  pid_t pid = [item[@"pid"] intValue];
  if (!sameProcess(item)) return NULL;
  AXUIElementRef axApp = AXUIElementCreateApplication(pid); CFTypeRef raw = NULL; AXUIElementRef found = NULL;
  if (AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute, &raw) == kAXErrorSuccess && raw) {
    for (id window in (__bridge NSArray *)raw) {
      CGWindowID wid = 0;
      if (windowID((__bridge AXUIElementRef)window, &wid) == kAXErrorSuccess && wid == [item[@"id"] unsignedIntValue]) { found = (AXUIElementRef)CFRetain((__bridge CFTypeRef)window); break; }
    }
    CFRelease(raw);
  }
  CFRelease(axApp); return found;
}

static NSDictionary *captureLayout(NSDictionary *item) {
  AXUIElementRef window = findWindow(item); if (!window) return nil;
  CFTypeRef position = NULL, size = NULL; CGPoint p; CGSize s;
  BOOL ok = AXUIElementCopyAttributeValue(window, kAXPositionAttribute, &position) == kAXErrorSuccess && AXUIElementCopyAttributeValue(window, kAXSizeAttribute, &size) == kAXErrorSuccess && AXValueGetValue((AXValueRef)position, kAXValueCGPointType, &p) && AXValueGetValue((AXValueRef)size, kAXValueCGSizeType, &s);
  if (position) CFRelease(position); if (size) CFRelease(size); CFRelease(window);
  if (!ok) return nil;
  CGDirectDisplayID display = 0; uint32_t count = 0;
  CGPoint centre = CGPointMake(p.x + s.width / 2, p.y + s.height / 2);
  if (CGGetDisplaysWithPoint(centre, 1, &display, &count) != kCGErrorSuccess || !count) return nil;
  CGRect bounds = CGDisplayBounds(display); if (bounds.size.width <= 0 || bounds.size.height <= 0) return nil;
  return @{@"x": @((p.x-bounds.origin.x)/bounds.size.width), @"y": @((p.y-bounds.origin.y)/bounds.size.height), @"w": @(s.width/bounds.size.width), @"h": @(s.height/bounds.size.height)};
}

static BOOL applyLayout(NSDictionary *item, CGDirectDisplayID display) {
  NSDictionary *layout = item[@"layout"]; if (!layout) return YES;
  AXUIElementRef window = findWindow(item); if (!window) return NO;
  CGRect bounds = CGDisplayBounds(display);
  CGPoint p = CGPointMake(bounds.origin.x + [layout[@"x"] doubleValue] * bounds.size.width, bounds.origin.y + [layout[@"y"] doubleValue] * bounds.size.height);
  CGSize s = CGSizeMake([layout[@"w"] doubleValue] * bounds.size.width, [layout[@"h"] doubleValue] * bounds.size.height);
  AXValueRef position = AXValueCreate(kAXValueCGPointType, &p), size = AXValueCreate(kAXValueCGSizeType, &s);
  AXError a = AXUIElementSetAttributeValue(window, kAXPositionAttribute, position);
  AXError b = AXUIElementSetAttributeValue(window, kAXSizeAttribute, size);
  CFRelease(position); CFRelease(size); CFRelease(window); return a == kAXErrorSuccess && b == kAXErrorSuccess;
}

static void alert(NSString *title, NSString *message) {
  NSAlert *a = [NSAlert new]; a.messageText = title; a.informativeText = message; [a runModal];
}

static NSNumber *currentSpace(void) {
  NSArray *all = CFBridgingRelease(displays(connection()));
  NSScreen *screen = [NSScreen mainScreen];
  CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
  CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
  NSString *identifier = uuid ? CFBridgingRelease(CFUUIDCreateString(NULL, uuid)) : nil;
  if (uuid) CFRelease(uuid);
  for (NSDictionary *entry in all) {
    if ([entry[@"Display Identifier"] caseInsensitiveCompare:identifier ?: @""] == NSOrderedSame)
      return entry[@"Current Space"][@"id64"];
  }
  if (all.count == 1) return all.firstObject[@"Current Space"][@"id64"];
  return nil;
}

static NSArray *spacesFor(NSNumber *wid) {
  return CFBridgingRelease(membership(connection(), 7, (__bridge CFArrayRef)@[wid]));
}

static BOOL moveWindow(NSNumber *wid, NSNumber *space) {
  SEL init = NSSelectorFromString(@"initWithWindows:spaceID:");
  SEL perform = NSSelectorFromString(@"performWithWMBridgeDelegate");
  id op = ((id (*)(id, SEL, id, uint64_t))objc_msgSend)([operationClass alloc], init, @[wid], space.unsignedLongLongValue);
  if (!op) return NO;
  ((void (*)(id, SEL))objc_msgSend)(op, perform);
  for (int i = 0; i < 20; i++) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    if ([spacesFor(wid) containsObject:space]) return YES;
  }
  return NO;
}

@interface PalettePanel : NSPanel
@end
@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface GroupPalette : NSWindowController <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate>
@property NSTextField *search;
@property NSTableView *table;
@property NSArray<NSString *> *matches;
@property NSString *choice;
@property NSString *suggestion;
@property NSString *createName;
@property NSInteger createRow;
@property BOOL adding;
@property BOOL closing;
- (instancetype)initForAdding:(BOOL)adding suggestion:(NSString *)suggestion;
- (void)refresh;
- (void)confirm;
- (void)dismiss;
@end

@implementation GroupPalette
- (instancetype)init {
  return [self initForAdding:NO suggestion:nil];
}
- (instancetype)initForAdding:(BOOL)adding suggestion:(NSString *)suggestion {
  NSPanel *window = [[PalettePanel alloc] initWithContentRect:NSMakeRect(0, 0, 520, 318) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
  self = [super initWithWindow:window];
  if (!self) return nil;
  _adding = adding; _suggestion = suggestion;
  window.title = adding ? @"Add window to a group" : @"Summon a group";
  window.delegate = self;
  window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  window.opaque = NO; window.backgroundColor = NSColor.clearColor;
  window.hasShadow = YES; window.level = NSFloatingWindowLevel;
  NSVisualEffectView *content = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 520, 318)];
  content.material = NSVisualEffectMaterialHUDWindow;
  content.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  content.state = NSVisualEffectStateActive;
  content.wantsLayer = YES; content.layer.cornerRadius = 16;
  content.layer.masksToBounds = YES; content.layer.borderWidth = 0.5;
  content.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.75].CGColor;
  window.contentView = content;
  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 267, 24, 24)];
  icon.image = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Search"];
  icon.contentTintColor = [NSColor colorWithWhite:1 alpha:0.65]; [content addSubview:icon];
  _search = [[NSTextField alloc] initWithFrame:NSMakeRect(54, 262, 444, 34)];
  NSString *placeholder = adding ? @"Search groups or type a new name…" : @"Search groups…";
  _search.placeholderAttributedString = [[NSAttributedString alloc] initWithString:placeholder attributes:@{NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.55]}];
  _search.delegate = self;
  _search.bezeled = NO; _search.bordered = NO; _search.drawsBackground = NO;
  _search.font = [NSFont systemFontOfSize:22]; _search.textColor = NSColor.whiteColor;
  [content addSubview:_search];
  NSView *divider = [[NSView alloc] initWithFrame:NSMakeRect(18, 248, 484, 0.5)];
  divider.wantsLayer = YES; divider.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.18].CGColor; [content addSubview:divider];
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 12, 496, 226)];
  scroll.hasVerticalScroller = YES; scroll.borderType = NSNoBorder; scroll.drawsBackground = NO;
  _table = [[NSTableView alloc] initWithFrame:scroll.bounds];
  _table.backgroundColor = NSColor.clearColor;
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"group"];
  column.width = 490; [_table addTableColumn:column]; _table.headerView = nil;
  _table.delegate = self; _table.dataSource = self; _table.rowHeight = 36;
  _table.intercellSpacing = NSMakeSize(0, 2);
  _table.target = self; _table.doubleAction = @selector(confirm);
  scroll.documentView = _table; [content addSubview:scroll];
  [self refresh];
  return self;
}
- (void)refresh {
  NSString *query = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSMutableArray *matches = [NSMutableArray array];
  self.createName = nil;
  self.createRow = -1;
  if (self.adding) {
    NSString *candidate = query.length ? query : self.suggestion;
    BOOL exists = NO;
    for (NSString *name in groups) if ([name caseInsensitiveCompare:candidate ?: @""] == NSOrderedSame) { exists = YES; break; }
    if (candidate.length && !exists) self.createName = candidate;
  }
  if (self.createName && !query.length) { self.createRow = matches.count; [matches addObject:self.createName]; }
  for (NSString *name in recentGroups) if (groups[name] && (!query.length || [name localizedCaseInsensitiveContainsString:query])) [matches addObject:name];
  if (self.createName && query.length) { self.createRow = matches.count; [matches addObject:self.createName]; }
  self.matches = matches;
  [self.table reloadData];
  if (matches.count) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.matches.count; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  NSString *name = self.matches[(NSUInteger)row];
  if (self.createName && row == self.createRow) return [NSString stringWithFormat:@"Create “%@”", name];
  NSUInteger count = groups[name].count;
  return [NSString stringWithFormat:@"%@   ·   %lu %@", name, (unsigned long)count, count == 1 ? @"window" : @"windows"];
}
- (void)controlTextDidChange:(NSNotification *)notification { [self refresh]; }
- (void)windowDidResignKey:(NSNotification *)notification { [self dismiss]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { [self dismiss]; return NO; }
- (void)dismiss {
  if (self.closing) return;
  self.closing = YES;
  if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [NSApp stopModal]; [self.window orderOut:nil]; return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.1;
    self.window.animator.alphaValue = 0;
  } completionHandler:^{
    [NSApp stopModal]; [self.window orderOut:nil];
  }];
}
- (void)confirm {
  NSInteger row = self.table.selectedRow;
  if (row < 0 || row >= (NSInteger)self.matches.count) return;
  self.choice = self.matches[(NSUInteger)row]; [self dismiss];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
  if (command == @selector(insertNewline:)) { [self confirm]; return YES; }
  if (command == @selector(cancelOperation:)) { [self dismiss]; return YES; }
  if (command == @selector(moveDown:) || command == @selector(moveUp:)) {
    if (!self.matches.count) return YES;
    NSInteger row = self.table.selectedRow;
    row = command == @selector(moveDown:) ? MIN(row + 1, (NSInteger)self.matches.count - 1) : MAX(row - 1, 0);
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [self.table scrollRowToVisible:row]; return YES;
  }
  return NO;
}
@end

static NSString *pickGroupForAdding(BOOL adding, NSString *suggestion) {
  GroupPalette *palette = [[GroupPalette alloc] initForAdding:adding suggestion:suggestion];
  [palette.window center];
  [palette.window makeKeyAndOrderFront:nil]; [palette.window makeFirstResponder:palette.search];
  [NSApp runModalForWindow:palette.window];
  [palette.window orderOut:nil];
  return palette.choice;
}
static NSString *pickGroup(void) { return pickGroupForAdding(NO, nil); }

static NSDictionary *focusedWindow(pid_t pid) {
  if (pid <= 0) return nil;
  AXUIElementRef app = AXUIElementCreateApplication(pid); CFTypeRef value = NULL;
  AXError result = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &value);
  CFRelease(app);
  if (result != kAXErrorSuccess || !value) return nil;
  CGWindowID wid = 0; AXError idError = windowID((AXUIElementRef)value, &wid);
  CFTypeRef rawTitle = NULL;
  AXUIElementCopyAttributeValue((AXUIElementRef)value, kAXTitleAttribute, &rawTitle);
  NSString *title = rawTitle && CFGetTypeID(rawTitle) == CFStringGetTypeID() ? [(__bridge NSString *)rawTitle copy] : @"";
  if (rawTitle) CFRelease(rawTitle);
  CFRelease(value);
  if (idError != kAXErrorSuccess || !wid) return nil;
  NSRunningApplication *owner = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (!owner.launchDate) return nil;
  return @{@"id": @(wid), @"pid": @(pid), @"app": owner.localizedName ?: @"Unknown", @"bundle": owner.bundleIdentifier ?: @"", @"launch": @(owner.launchDate.timeIntervalSince1970), @"title": title};
}

static NSString *suggestGroup(NSDictionary *window) {
  NSString *app = window[@"app"], *title = [window[@"title"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (title.length > 0 && title.length <= 80 && ![title isEqualToString:app]) {
    NSString *suffix = [@" — " stringByAppendingString:app];
    if ([title hasSuffix:suffix]) title = [title substringToIndex:title.length - suffix.length];
    if (title.length && title.length <= 40) return title;
  }
  return app.length ? app : @"New group";
}

static BOOL liveWindow(NSDictionary *item, NSArray *windowInfo) {
  if (!sameProcess(item)) return NO;
  for (NSDictionary *info in windowInfo)
    if ([info[(__bridge NSString *)kCGWindowNumber] isEqual:item[@"id"]] && [info[(__bridge NSString *)kCGWindowOwnerPID] isEqual:item[@"pid"]]) return YES;
  return NO;
}

// A saved title is only a hint. Only reconnect when exactly one live AX window
// has the same nonempty title and bundle ID, and no group member claims it.
static NSDictionary *uniqueReplacement(NSDictionary *item, NSArray *members) {
  NSString *bundle = item[@"bundle"], *title = item[@"title"];
  if (!bundle.length || !title.length) return nil;
  NSUInteger sameDescriptions = 0;
  for (NSDictionary *other in members)
    if ([other[@"bundle"] isEqual:bundle] && [other[@"title"] isEqual:title]) sameDescriptions++;
  if (sameDescriptions != 1) return nil;
  NSMutableArray *matches = [NSMutableArray array];
  for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle]) {
    if (!app.launchDate) continue;
    AXUIElementRef axApp = AXUIElementCreateApplication(app.processIdentifier); CFTypeRef raw = NULL;
    if (AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute, &raw) == kAXErrorSuccess && raw) {
      for (id object in (__bridge NSArray *)raw) {
        AXUIElementRef window = (__bridge AXUIElementRef)object; CFTypeRef value = NULL;
        if (AXUIElementCopyAttributeValue(window, kAXTitleAttribute, &value) != kAXErrorSuccess || !value) continue;
        BOOL match = CFGetTypeID(value) == CFStringGetTypeID() && [(__bridge NSString *)value isEqualToString:title]; CFRelease(value);
        if (!match) continue;
        CGWindowID wid = 0; if (windowID(window, &wid) != kAXErrorSuccess || !wid) continue;
        BOOL claimed = NO;
        for (NSDictionary *other in members) if (other != item && [other[@"id"] unsignedIntValue] == wid && [other[@"pid"] intValue] == app.processIdentifier && sameProcess(other)) { claimed = YES; break; }
        if (!claimed) [matches addObject:@{@"id": @(wid), @"pid": @(app.processIdentifier), @"app": app.localizedName ?: @"Unknown", @"bundle": bundle, @"launch": @(app.launchDate.timeIntervalSince1970), @"title": title}];
      }
      CFRelease(raw);
    }
    CFRelease(axApp);
  }
  if (matches.count != 1) return nil;
  NSMutableDictionary *result = [matches.firstObject mutableCopy];
  if (item[@"layout"]) result[@"layout"] = item[@"layout"];
  return result;
}

static void manageGroups(void) {
  if (!groups.count) { alert(@"No groups yet", @"Add a window to a group first."); return; }
  NSString *name = pickGroup(); if (!name) return;
  while (groups[name]) {
    NSArray *items = groups[name];
    NSArray *info = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:@"Manage %@", name];
    a.informativeText = @"Select a window to remove it. Missing windows can be added again.";
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,360,28) pullsDown:NO];
    for (NSDictionary *item in items) {
      NSString *title = [item[@"title"] length] ? item[@"title"] : @"Untitled window";
      [popup addItemWithTitle:[NSString stringWithFormat:@"%@ — %@%@", item[@"app"], title, liveWindow(item, info) ? @"" : @" (missing)"]];
    }
    a.accessoryView = popup;
    [a addButtonWithTitle:@"Done"]; [a addButtonWithTitle:@"Remove window"]; [a addButtonWithTitle:@"Rename"]; [a addButtonWithTitle:@"Delete group"];
    [NSApp activateIgnoringOtherApps:YES]; NSModalResponse result = [a runModal];
    if (result == NSAlertFirstButtonReturn) return;
    if (result == NSAlertSecondButtonReturn) {
      NSInteger index = popup.indexOfSelectedItem;
      if (index >= 0 && index < (NSInteger)items.count) { [groups[name] removeObjectAtIndex:(NSUInteger)index]; saveGroups(); }
    } else if (result == NSAlertThirdButtonReturn) {
      NSAlert *rename = [NSAlert new]; rename.messageText = @"Rename group";
      NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0,0,260,24)]; field.stringValue = name; rename.accessoryView = field;
      [rename addButtonWithTitle:@"Rename"]; [rename addButtonWithTitle:@"Cancel"]; [rename.window setInitialFirstResponder:field];
      if ([rename runModal] == NSAlertFirstButtonReturn) {
        NSString *newName = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL duplicate = NO; for (NSString *other in groups) if (![other isEqual:name] && [other caseInsensitiveCompare:newName] == NSOrderedSame) duplicate = YES;
        if (!newName.length || duplicate) { alert(@"Name unavailable", @"Choose a nonempty name that is not already in use."); continue; }
        NSMutableArray *members = groups[name]; [groups removeObjectForKey:name]; groups[newName] = members;
        NSUInteger index = [recentGroups indexOfObject:name]; if (index != NSNotFound) recentGroups[index] = newName;
        name = newName; saveGroups();
      }
    } else if (result == NSAlertThirdButtonReturn + 1) {
      NSAlert *confirm = [NSAlert new]; confirm.messageText = [NSString stringWithFormat:@"Delete %@?", name]; confirm.informativeText = @"This removes the group and its saved layout.";
      [confirm addButtonWithTitle:@"Delete"]; [confirm addButtonWithTitle:@"Cancel"];
      if ([confirm runModal] == NSAlertFirstButtonReturn) { [groups removeObjectForKey:name]; [recentGroups removeObject:name]; saveGroups(); return; }
    } else return;
  }
}

static void addFocused(void) {
  if (!AXIsProcessTrusted()) { NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES}; AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options); alert(@"Accessibility permission needed", @"Allow Constellations to control windows in System Settings, then try again."); return; }
  NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
  pid_t pid = front.processIdentifier == getpid() ? lastExternalPID : front.processIdentifier;
  NSDictionary *window = focusedWindow(pid);
  if (!window) { alert(@"No focused window", @"Focus a normal app window, then use the shortcut again."); return; }
  NSString *name = pickGroupForAdding(YES, suggestGroup(window)); if (!name) return;
  if (!groups[name]) { groups[name] = [NSMutableArray array]; [recentGroups insertObject:name atIndex:0]; }
  NSMutableArray *items = groups[name];
  for (NSDictionary *item in [items copy]) if ([item[@"id"] isEqual:window[@"id"]]) { if (item[@"layout"]) { NSMutableDictionary *replacement = [window mutableCopy]; replacement[@"layout"] = item[@"layout"]; window = replacement; } [items removeObject:item]; }
  [items addObject:window];
  saveGroups();
  showConfirmation([NSString stringWithFormat:@"Added to %@", name]);
}

static void updateLayout(void) {
  if (!AXIsProcessTrusted()) { alert(@"Accessibility permission needed", @"Allow Constellations to control windows in System Settings."); return; }
  if (!groups.count) { alert(@"No groups yet", @"Add a window to a group first."); return; }
  NSString *name = pickGroup(); if (!name) return;
  NSMutableArray *updated = [NSMutableArray array]; NSUInteger missing = 0;
  for (NSDictionary *item in groups[name]) {
    NSDictionary *layout = captureLayout(item);
    NSMutableDictionary *entry = [item mutableCopy];
    if (layout) entry[@"layout"] = layout; else missing++;
    [updated addObject:entry];
  }
  if (missing) { alert(@"Layout not updated", [NSString stringWithFormat:@"Could not read %lu window(s). The previous layout was kept.", (unsigned long)missing]); return; }
  groups[name] = updated; saveGroups();
  alert(@"Layout saved", [NSString stringWithFormat:@"Saved the layout for %@.", name]);
}

static void summon(void) {
  if (!groups.count) { alert(@"No groups yet", @"Focus a window and press Control-Option-Command-G to add it."); return; }
  NSString *name = pickGroup(); if (!name) return;
  NSMutableArray *items = [groups[name] mutableCopy];
  if (!items) { alert(@"Group not found", @"Enter the exact group name."); return; }
  [recentGroups removeObject:name]; [recentGroups insertObject:name atIndex:0];
  saveGroups();
  NSNumber *target = currentSpace();
  if (!target) { alert(@"Could not find current Space", @"No windows were moved."); return; }
  NSArray *windowInfo = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
  NSUInteger moved = 0, gone = 0, failed = 0, layoutFailed = 0;
  CGDirectDisplayID display = activeDisplay();
  NSDictionary *last = nil;
  for (NSUInteger index = 0; index < items.count; index++) {
    NSDictionary *item = items[index];
    if (!liveWindow(item, windowInfo)) {
      NSDictionary *replacement = uniqueReplacement(item, items);
      if (replacement) {
        NSAlert *confirm = [NSAlert new]; confirm.messageText = @"Reconnect this window?";
        confirm.informativeText = [NSString stringWithFormat:@"Found one accessible window titled “%@” in %@. Use it for this group?", item[@"title"], item[@"app"]];
        [confirm addButtonWithTitle:@"Reconnect"]; [confirm addButtonWithTitle:@"Skip"];
        [NSApp activateIgnoringOtherApps:YES];
        if ([confirm runModal] == NSAlertFirstButtonReturn) {
          item = replacement; items[index] = replacement;
          groups[name] = [items mutableCopy]; saveGroups();
        } else { gone++; continue; }
      } else { gone++; continue; }
    }
    if ([spacesFor(item[@"id"]) containsObject:target] || moveWindow(item[@"id"], target)) { moved++; last = item; if (!applyLayout(item, display)) layoutFailed++; } else failed++;
  }
  if (last) {
    pid_t pid = [last[@"pid"] intValue];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    [app activateWithOptions:0];
    AXUIElementRef window = findWindow(last);
    if (window) { AXUIElementPerformAction(window, kAXRaiseAction); CFRelease(window); }
  }
  if (failed || gone || layoutFailed) alert(@"Some windows need attention", [NSString stringWithFormat:@"%lu available, %lu closed or unavailable, %lu did not move, %lu layouts could not be applied.", (unsigned long)moved, (unsigned long)gone, (unsigned long)failed, (unsigned long)layoutFailed]);
}

static OSStatus hotkey(EventHandlerCallRef next, EventRef event, void *context) {
  EventHotKeyID key; if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) == noErr) {
    if (key.id == 1) addFocused(); else if (key.id == 2) summon(); else if (key.id == 3) updateLayout();
  }
  return noErr;
}

@interface Delegate : NSObject <NSApplicationDelegate>
@end
@implementation Delegate
- (void)add:(id)sender { addFocused(); }
- (void)summon:(id)sender { summon(); }
- (void)updateLayout:(id)sender { updateLayout(); }
- (void)manage:(id)sender { manageGroups(); }
- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:storageKey];
  groups = [NSMutableDictionary dictionary]; recentGroups = [NSMutableArray array];
  if ([stored[@"groups"] isKindOfClass:NSDictionary.class]) for (NSString *name in stored[@"groups"]) if ([name isKindOfClass:NSString.class] && [stored[@"groups"][name] isKindOfClass:NSArray.class]) groups[name] = [stored[@"groups"][name] mutableCopy];
  if ([stored[@"recent"] isKindOfClass:NSArray.class]) for (id name in stored[@"recent"]) if ([name isKindOfClass:NSString.class] && groups[name] && ![recentGroups containsObject:name]) [recentGroups addObject:name];
  for (NSString *name in groups) if (![recentGroups containsObject:name]) [recentGroups addObject:name];
  [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
    NSRunningApplication *app = n.userInfo[NSWorkspaceApplicationKey]; if (app.processIdentifier != getpid()) lastExternalPID = app.processIdentifier;
  }];
  lastExternalPID = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength]; status.button.title = @"✦";
  NSMenu *menu = [NSMenu new];
  NSMenuItem *add = [menu addItemWithTitle:@"Add focused window  ⌃⌥⌘G" action:@selector(add:) keyEquivalent:@""]; add.target = self;
  NSMenuItem *pick = [menu addItemWithTitle:@"Summon group  ⌃⌥⌘P" action:@selector(summon:) keyEquivalent:@""]; pick.target = self;
  NSMenuItem *saveLayout = [menu addItemWithTitle:@"Update saved layout  ⌃⌥⌘L" action:@selector(updateLayout:) keyEquivalent:@""]; saveLayout.target = self;
  NSMenuItem *manage = [menu addItemWithTitle:@"Manage groups…" action:@selector(manage:) keyEquivalent:@""]; manage.target = self;
  [menu addItem:NSMenuItem.separatorItem]; NSMenuItem *quit = [menu addItemWithTitle:@"Quit" action:@selector(quit:) keyEquivalent:@""]; quit.target = self; status.menu = menu;
  EventTypeSpec spec = {kEventClassKeyboard, kEventHotKeyPressed}; InstallApplicationEventHandler(&hotkey, 1, &spec, NULL, NULL);
  EventHotKeyRef a = NULL, b = NULL, c = NULL; UInt32 mods = controlKey | optionKey | cmdKey;
  OSStatus ea = RegisterEventHotKey(kVK_ANSI_G, mods, (EventHotKeyID){'Cnst', 1}, GetApplicationEventTarget(), 0, &a);
  OSStatus eb = RegisterEventHotKey(kVK_ANSI_P, mods, (EventHotKeyID){'Cnst', 2}, GetApplicationEventTarget(), 0, &b);
  OSStatus ec = RegisterEventHotKey(kVK_ANSI_L, mods, (EventHotKeyID){'Cnst', 3}, GetApplicationEventTarget(), 0, &c);
  if (ea || eb || ec) alert(@"Shortcut unavailable", @"A shortcut could not be registered. Use the menu bar icon instead.");
}
@end

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc == 2 && strcmp(argv[1], "--test-panel") == 0) {
      [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
      groups = [@{@"Writing": [NSMutableArray array]} mutableCopy]; recentGroups = [@[@"Writing"] mutableCopy];
      GroupPalette *palette = [GroupPalette new];
      [palette.window center]; [palette.window makeKeyAndOrderFront:nil]; [palette.window makeFirstResponder:palette.search];
      __block BOOL key = NO;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        key = palette.window.isKeyWindow;
        [palette control:palette.search textView:[NSTextView new] doCommandBySelector:@selector(insertNewline:)];
      });
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!palette.closing) [palette dismiss]; });
      [NSApp runModalForWindow:palette.window];
      if (!key || ![palette.choice isEqualToString:@"Writing"]) { fprintf(stderr, "Panel failed to become key or confirm its selection.\n"); return 1; }
      puts("Non-activating panel became key and confirmed a selection."); return 0;
    }
    if (argc == 3 && strcmp(argv[1], "--render-palette") == 0) {
      [NSApplication sharedApplication];
      groups = [@{@"Writing": [@[@{}, @{}] mutableCopy], @"Research": [@[@{}, @{}, @{}] mutableCopy], @"Music": [@[@{}] mutableCopy]} mutableCopy];
      recentGroups = [@[@"Writing", @"Research", @"Music"] mutableCopy];
      GroupPalette *palette = [GroupPalette new];
      NSView *view = palette.window.contentView;
      NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
      [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
      NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
      return [png writeToFile:[NSString stringWithUTF8String:argv[2]] atomically:YES] ? 0 : 1;
    }
    if (argc == 2 && strcmp(argv[1], "--test-palette") == 0) {
      [NSApplication sharedApplication];
      groups = [@{@"Akyuu": [NSMutableArray array], @"Research": [NSMutableArray array], @"Archive": [NSMutableArray array]} mutableCopy];
      recentGroups = [@[@"Research", @"Akyuu", @"Archive"] mutableCopy];
      GroupPalette *palette = [GroupPalette new];
      if (![palette.matches isEqualToArray:recentGroups] || palette.table.selectedRow != 0) return 10;
      palette.search.stringValue = @"ak"; [palette refresh];
      if (![palette.matches isEqualToArray:@[@"Akyuu"]]) return 11;
      palette.search.stringValue = @"a"; [palette refresh];
      NSTextView *editor = [NSTextView new];
      [palette control:palette.search textView:editor doCommandBySelector:@selector(moveDown:)];
      if (palette.table.selectedRow != 1 || ![palette.matches[1] isEqualToString:@"Akyuu"]) return 12;
      [palette control:palette.search textView:editor doCommandBySelector:@selector(moveUp:)];
      if (palette.table.selectedRow != 0) return 13;
      palette.search.stringValue = @"nothing matches"; [palette refresh];
      [palette control:palette.search textView:editor doCommandBySelector:@selector(moveDown:)];
      if (palette.matches.count || palette.table.selectedRow != -1) return 14;
      GroupPalette *adding = [[GroupPalette alloc] initForAdding:YES suggestion:@"New project"];
      if (adding.createRow != 0 || ![adding.matches.firstObject isEqualToString:@"New project"]) return 15;
      adding.search.stringValue = @"ak"; [adding refresh];
      if (![adding.matches.firstObject isEqualToString:@"Akyuu"] || adding.createRow != 1) return 16;
      adding.search.stringValue = @"AKYUU"; [adding refresh];
      if (adding.createRow != -1 || adding.matches.count != 1) return 17;
      puts("Palette ordering, filtering and arrow navigation passed."); return 0;
    }
    void *lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    connection = (Connection)dlsym(lib, "SLSMainConnectionID"); displays = (Displays)dlsym(lib, "SLSCopyManagedDisplaySpaces"); membership = (Membership)dlsym(lib, "SLSCopySpacesForWindows");
    windowID = (WindowID)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow"); operationClass = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
    if (!lib || !connection || !displays || !membership || !windowID || !operationClass || ![operationClass instancesRespondToSelector:NSSelectorFromString(@"initWithWindows:spaceID:")] || ![operationClass instancesRespondToSelector:NSSelectorFromString(@"performWithWMBridgeDelegate")]) { fprintf(stderr, "Required macOS window APIs unavailable.\n"); return 1; }
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]; Delegate *delegate = [Delegate new]; NSApp.delegate = delegate; [NSApp run];
  }
}
