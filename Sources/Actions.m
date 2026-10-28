#import "Actions.h"
#import <ApplicationServices/ApplicationServices.h>
#import "GroupStore.h"
#import "Palette.h"
#import "Spaces.h"
#import "Windows.h"
#import "WindowOrder.h"
#import "LayoutRecovery.h"

void (^ActionsShowConfirmation)(NSString *message);
static pid_t lastExternalPID;
static BOOL summonInProgress;

void ActionsNoteExternalApp(pid_t pid) { lastExternalPID = pid; }

void ActionsShowAlert(NSString *title, NSString *message) {
  NSAlert *alert = [NSAlert new];
  alert.messageText = title;
  alert.informativeText = message;
  [alert runModal];
}

static CGDirectDisplayID ActiveDisplay(void) {
  return [NSScreen.mainScreen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
}

static NSString *TrimmedString(NSString *string) {
  return [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// Asks for Accessibility permission the first time. Returns whether we have it.
static BOOL RequireAccessibility(NSString *explanation) {
  if (AXIsProcessTrusted()) return YES;
  NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
  AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
  ActionsShowAlert(@"Accessibility permission needed", explanation);
  return NO;
}

#pragma mark - Add

// Suggests a group name: the window title without " — App", else the app name.
static NSString *SuggestGroupName(NSDictionary *window) {
  NSString *app = window[WindowKeyApp];
  NSString *title = TrimmedString(window[WindowKeyTitle]);
  if (title.length > 0 && title.length <= 80 && ![title isEqualToString:app]) {
    NSString *suffix = [@" — " stringByAppendingString:app];
    if ([title hasSuffix:suffix]) title = [title substringToIndex:title.length - suffix.length];
    if (title.length && title.length <= 40) return title;
  }
  return app.length ? app : @"New constellation";
}

void ActionAddFocusedWindow(void) {
  if (summonInProgress) return;
  if (!RequireAccessibility(@"Allow Constellations to control windows in System Settings, then try again.")) return;

  NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
  pid_t pid = front.processIdentifier == getpid() ? lastExternalPID : front.processIdentifier;
  NSString *failure = nil;
  NSDictionary *window = WindowFocusedRecord(pid, &failure);
  if (!window) {
    ActionsShowAlert(@"No focused window", [NSString stringWithFormat:@"Focus a normal app window, then use the shortcut again.\n\n%@", failure]);
    return;
  }

  GroupStore *store = GroupStore.shared;
  NSString *name = PickGroup(store, PaletteModeAdd, SuggestGroupName(window));
  if (!name) return;

  if (!store.groups[name]) {
    store.groups[name] = [NSMutableArray array];
    [store.recent insertObject:name atIndex:0];
  }

  // Adding a window again replaces its record but keeps its saved layout.
  NSMutableArray *members = store.groups[name];
  for (NSDictionary *existing in [members copy]) {
    if (![existing[WindowKeyID] isEqual:window[WindowKeyID]]) continue;
    if (existing[WindowKeyLayout]) {
      NSMutableDictionary *merged = [window mutableCopy];
      merged[WindowKeyLayout] = existing[WindowKeyLayout];
      window = merged;
    }
    [members removeObject:existing];
  }
  [members addObject:window];
  [store save];

  if (ActionsShowConfirmation) ActionsShowConfirmation([NSString stringWithFormat:@"Added to %@", name]);
}

#pragma mark - Layout

void ActionUpdateLayout(void) {
  if (summonInProgress) return;
  if (!RequireAccessibility(@"Allow Constellations to control windows in System Settings.")) return;
  GroupStore *store = GroupStore.shared;
  if (!store.groups.count) { ActionsShowAlert(@"No constellations yet", @"Add a window to a constellation first."); return; }

  NSString *name = PickGroup(store, PaletteModeUpdateLayout, nil);
  if (!name) return;

  NSMutableArray *updated = [NSMutableArray array];
  NSMutableArray<NSString *> *unreadable = [NSMutableArray array];
  for (NSDictionary *record in store.groups[name]) {
    NSMutableDictionary *entry = [record mutableCopy];
    NSDictionary *layout = WindowCaptureLayout(record);
    if (layout) entry[WindowKeyLayout] = layout;
    else [unreadable addObject:WindowDescription(record)];
    [updated addObject:entry];
  }

  if (unreadable.count) {
    NSString *list = [@"• " stringByAppendingString:[unreadable componentsJoinedByString:@"\n• "]];
    ActionsShowAlert(@"Layout not updated", [NSString stringWithFormat:@"Could not read these windows, so the previous layout was kept. Windows on another Space can be unreadable: recall the constellation first.\n\n%@", list]);
    return;
  }
  store.groups[name] = updated;
  [store save];
  ActionsShowAlert(@"Layout saved", [NSString stringWithFormat:@"Saved the layout for %@.", name]);
}

#pragma mark - Summon

static BOOL ConfirmReconnect(NSDictionary *missing) {
  NSAlert *confirm = [NSAlert new];
  confirm.messageText = @"Reconnect this window?";
  confirm.informativeText = [NSString stringWithFormat:@"Found one accessible window titled “%@” in %@. Use it for this constellation?", missing[WindowKeyTitle], missing[WindowKeyApp]];
  [confirm addButtonWithTitle:@"Reconnect"];
  [confirm addButtonWithTitle:@"Skip"];
  [NSApp activateIgnoringOtherApps:YES];
  return [confirm runModal] == NSAlertFirstButtonReturn;
}

// What to do with a record whose window is gone: offer the one lookalike, if any.
// Returns the replacement the user accepted, else nil.
static NSDictionary *ReconnectedRecord(NSString *groupName, NSMutableArray *members, NSUInteger index) {
  NSDictionary *missing = members[index];
  NSDictionary *replacement = WindowUniqueReplacement(missing, members);
  if (!replacement || !ConfirmReconnect(missing)) return nil;
  members[index] = replacement;
  GroupStore.shared.groups[groupName] = [members mutableCopy];
  [GroupStore.shared save];
  return replacement;
}

static void ReportSummon(NSString *groupName, NSUInteger moved, NSUInteger total, NSArray<NSString *> *problems) {
  if (!problems.count) return;
  NSString *list = [@"• " stringByAppendingString:[problems componentsJoinedByString:@"\n• "]];
  NSString *message = [NSString stringWithFormat:@"%lu of %lu windows in %@ were brought here.\n\n%@", (unsigned long)moved, (unsigned long)total, groupName, list];
  ActionsShowAlert(@"Some windows need attention", message);
}

// Brings every window to the front, so none stays hidden behind windows that
// were already on this Space. The last window added ends up focused, not the
// last one used. Each app needs a moment to take focus before the next one.
static void RaiseAll(NSArray<NSDictionary *> *records) {
  for (NSDictionary *record in records) {
    WindowRaise(record);
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
  }
}

static NSArray *OnScreenSnapshot(void) {
  CFArrayRef info = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
  return info ? CFBridgingRelease(info) : @[];
}

static BOOL OrderDiagnosticsEnabled(void) {
  return [NSUserDefaults.standardUserDefaults boolForKey:@"OrderDiagnostics"];
}

static BOOL WaitForOrder(NSArray<NSNumber *> *wanted, NSSet<NSNumber *> *group, NSDictionary *focus, NSTimeInterval timeout) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
  WindowOrderResult *state = nil;
  do {
    state = WindowOrderCheck(OnScreenSnapshot(), wanted, group, getpid());
    if (state.clear && (!focus || WindowIsFocused(focus, 0.25))) return YES;
    if ([deadline timeIntervalSinceNow] <= 0) break;
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
  } while (YES);
  if (OrderDiagnosticsEnabled()) NSLog(@"Order check timed out: missing=%@ blockers=%@", state.missing, state.blockers);
  return NO;
}

// Experimental mode. If a request or readiness check fails, try the existing
// path, then verify the whole group instead of claiming success unconditionally.
static void RaiseAllOrderAware(NSArray<NSDictionary *> *records, NSMutableArray<NSString *> *problems) {
  if (!records.count) return;
  NSMutableArray<NSNumber *> *ids = [NSMutableArray arrayWithCapacity:records.count];
  for (NSDictionary *record in records) [ids addObject:record[WindowKeyID]];
  NSSet<NSNumber *> *group = [NSSet setWithArray:ids];
  BOOL fallback = NO;
  for (NSDictionary *record in records) {
    NSDate *start = [NSDate date];
    NSString *failure = WindowRaiseChecked(record, 0.25);
    BOOL ready = !failure && WaitForOrder(@[record[WindowKeyID]], group, record, 0.25);
    if (OrderDiagnosticsEnabled()) NSLog(@"Raise window %@: %.1f ms, ready=%d, error=%@", record[WindowKeyID], -start.timeIntervalSinceNow * 1000, ready, failure ?: @"none");
    if (!ready) { fallback = YES; break; }
  }
  if (!fallback && !WaitForOrder(ids, group, records.lastObject, 0.25)) fallback = YES;
  if (fallback) {
    if (OrderDiagnosticsEnabled()) NSLog(@"Order-aware raise: using fixed-delay fallback");
    RaiseAll(records);
    if (!WaitForOrder(ids, group, records.lastObject, 0.25)) {
      [problems addObject:@"Could not confirm that all windows of the constellation are visible in front."];
    }
  }
}

static void Summon(void) {
  GroupStore *store = GroupStore.shared;
  if (!store.groups.count) { ActionsShowAlert(@"No constellations yet", @"Focus a window and press Control-Option-Command-G to add it."); return; }

  NSString *name = PickGroup(store, PaletteModeRecall, nil);
  if (!name) return;
  NSMutableArray *members = [store.groups[name] mutableCopy];
  if (!members) { ActionsShowAlert(@"Constellation not found", @"Enter the exact constellation name."); return; }

  [store markRecent:name];
  [store save];

  NSNumber *target = SpacesCurrent();
  if (!target) { ActionsShowAlert(@"Could not find current Space", @"No windows were moved."); return; }

  NSArray *windowInfo = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
  CGDirectDisplayID display = ActiveDisplay();
  NSMutableArray<NSString *> *problems = [NSMutableArray array];
  NSMutableArray<NSDictionary *> *arrived = [NSMutableArray array];

  for (NSUInteger index = 0; index < members.count; index++) {
    NSDictionary *record = members[index];

    if (!WindowIsLive(record, windowInfo)) {
      record = ReconnectedRecord(name, members, index);
      if (!record) {
        NSString *reason = WindowIsSameProcess(members[index]) ? @"window closed or not accessible" : @"app was quit or restarted";
        [problems addObject:[NSString stringWithFormat:@"%@: %@", WindowDescription(members[index]), reason]];
        continue;
      }
    }

    NSNumber *windowID = record[WindowKeyID];
    BOOL here = [SpacesContainingWindow(windowID) containsObject:target] || SpacesMoveWindow(windowID, target);
    if (!here) {
      [problems addObject:[NSString stringWithFormat:@"%@: could not be moved to this Space", WindowDescription(record)]];
      continue;
    }

    [arrived addObject:record];
    BOOL retried = NO;
    NSString *layoutProblem = ApplyLayoutWithRecovery(^NSString *{
      return WindowApplyLayout(record, display);
    }, ^{
      // Activating an app can switch to a Space where it has windows. Only do it while
      // this window is still on the target Space, so the retry cannot take the user away.
      if (![SpacesContainingWindow(windowID) containsObject:target]) return;
      NSRunningApplication *owner = [NSRunningApplication runningApplicationWithProcessIdentifier:[record[WindowKeyPID] intValue]];
      [owner activateWithOptions:0];
    }, &retried);
    if (retried && OrderDiagnosticsEnabled()) NSLog(@"Layout retry for window %@: %@", record[WindowKeyID], layoutProblem ?: @"ok");
    if (layoutProblem) {
      [problems addObject:[NSString stringWithFormat:@"%@: moved here, but %@", WindowDescription(record), layoutProblem]];
    }
  }

  if ([NSUserDefaults.standardUserDefaults boolForKey:@"ExperimentalOrderAwareRaise"]) RaiseAllOrderAware(arrived, problems);
  else RaiseAll(arrived);
  ReportSummon(name, arrived.count, members.count, problems);
}

// Other actions wait while a summon runs, so they cannot move windows underneath it.
void ActionSummonGroup(void) {
  if (summonInProgress) return;
  if (!RequireAccessibility(@"Allow Constellations to control windows in System Settings, then try again.")) return;
  summonInProgress = YES;
  Summon();
  summonInProgress = NO;
}

#pragma mark - Manage

typedef NS_ENUM(NSModalResponse, ManageButton) {
  ManageDone = NSAlertFirstButtonReturn,
  ManageRemoveWindow,
  ManageRename,
  ManageDelete,
};

static NSPopUpButton *MemberPopup(NSArray *members) {
  NSArray *windowInfo = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 360, 28) pullsDown:NO];
  for (NSDictionary *record in members) {
    NSString *suffix = WindowIsLive(record, windowInfo) ? @"" : @" (missing)";
    [popup addItemWithTitle:[WindowDescription(record) stringByAppendingString:suffix]];
  }
  return popup;
}

// Asks for a new name. Returns the name, or nil if cancelled or unusable
// (an alert explains the unusable case).
static NSString *PromptRename(GroupStore *store, NSString *current) {
  NSAlert *rename = [NSAlert new];
  rename.messageText = @"Rename constellation";
  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  field.stringValue = current;
  rename.accessoryView = field;
  [rename addButtonWithTitle:@"Rename"];
  [rename addButtonWithTitle:@"Cancel"];
  [rename.window setInitialFirstResponder:field];
  if ([rename runModal] != NSAlertFirstButtonReturn) return nil;

  NSString *newName = TrimmedString(field.stringValue);
  if (!newName.length || [store hasGroupNamed:newName ignoring:current]) {
    ActionsShowAlert(@"Name unavailable", @"Choose a nonempty name that is not already in use.");
    return nil;
  }
  return newName;
}

static BOOL ConfirmDelete(NSString *name) {
  NSAlert *confirm = [NSAlert new];
  confirm.messageText = [NSString stringWithFormat:@"Delete %@?", name];
  confirm.informativeText = @"This removes the constellation and its saved layout.";
  [confirm addButtonWithTitle:@"Delete"];
  [confirm addButtonWithTitle:@"Cancel"];
  return [confirm runModal] == NSAlertFirstButtonReturn;
}

void ActionManageGroups(void) {
  if (summonInProgress) return;
  GroupStore *store = GroupStore.shared;
  if (!store.groups.count) { ActionsShowAlert(@"No constellations yet", @"Add a window to a constellation first."); return; }

  NSString *name = PickGroup(store, PaletteModeManage, nil);
  if (!name) return;

  while (store.groups[name]) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Manage %@", name];
    alert.informativeText = @"Select a window to remove it. Missing windows can be added again.";
    NSPopUpButton *popup = MemberPopup(store.groups[name]);
    alert.accessoryView = popup;
    [alert addButtonWithTitle:@"Done"];
    [alert addButtonWithTitle:@"Remove window"];
    [alert addButtonWithTitle:@"Rename"];
    [alert addButtonWithTitle:@"Delete constellation"];
    [NSApp activateIgnoringOtherApps:YES];

    switch ((ManageButton)[alert runModal]) {
      case ManageRemoveWindow: {
        NSInteger index = popup.indexOfSelectedItem;
        if (index >= 0 && index < (NSInteger)store.groups[name].count) {
          [store.groups[name] removeObjectAtIndex:(NSUInteger)index];
          [store save];
        }
        break;
      }
      case ManageRename: {
        NSString *newName = PromptRename(store, name);
        if (newName) { [store renameGroup:name to:newName]; name = newName; }
        break;
      }
      case ManageDelete:
        if (ConfirmDelete(name)) { [store deleteGroup:name]; return; }
        break;
      default:
        return;
    }
  }
}
