#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import "Actions.h"
#import "GroupStore.h"
#import "Palette.h"
#import "Shortcuts.h"
#import "ShortcutsWindow.h"
#import "Spaces.h"
#import "Windows.h"

#pragma mark - App

@interface Delegate : NSObject <NSApplicationDelegate>
@property NSStatusItem *status;
@end

@implementation Delegate

- (void)add:(id)sender { ActionAddFocusedWindow(); }
- (void)summon:(id)sender { ActionSummonGroup(); }
- (void)updateLayout:(id)sender { ActionUpdateLayout(); }
- (void)manage:(id)sender { ActionManageGroups(); }
- (void)showShortcuts:(id)sender { [ShortcutsWindowController.shared show]; }
- (void)toggleOrderAware:(NSMenuItem *)sender {
  BOOL enabled = ![NSUserDefaults.standardUserDefaults boolForKey:@"ExperimentalOrderAwareRaise"];
  [NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"ExperimentalOrderAwareRaise"];
  sender.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)quit:(id)sender { [NSApp terminate:nil]; }

- (NSMenu *)makeMenu {
  NSMenu *menu = [NSMenu new];
  void (^item)(NSString *, SEL) = ^(NSString *title, SEL action) {
    [menu addItemWithTitle:title action:action keyEquivalent:@""].target = self;
  };
  // The same names as the palette headers, each with its current shortcut.
  void (^action)(PaletteMode, SEL) = ^(PaletteMode mode, SEL selector) {
    BOOL opensMore = mode == PaletteModeManage || mode == PaletteModeShortcuts;
    NSString *name = opensMore ? [PaletteModeName(mode) stringByAppendingString:@"…"] : PaletteModeName(mode);
    NSString *shortcut = [Shortcuts.shared bindingForMode:mode].display;
    item(shortcut ? [NSString stringWithFormat:@"%@  %@", name, shortcut] : name, selector);
  };
  action(PaletteModeAdd, @selector(add:));
  action(PaletteModeRecall, @selector(summon:));
  action(PaletteModeUpdateLayout, @selector(updateLayout:));
  action(PaletteModeManage, @selector(manage:));
  [menu addItem:NSMenuItem.separatorItem];
  action(PaletteModeShortcuts, @selector(showShortcuts:));
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem *experimental = [menu addItemWithTitle:@"Experimental order-aware raise" action:@selector(toggleOrderAware:) keyEquivalent:@""];
  experimental.target = self;
  experimental.state = [NSUserDefaults.standardUserDefaults boolForKey:@"ExperimentalOrderAwareRaise"] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:NSMenuItem.separatorItem];
  item(@"Quit", @selector(quit:));
  return menu;
}

- (void)showConfirmation:(NSString *)message {
  self.status.button.title = [@"✦ " stringByAppendingString:message];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    self.status.button.title = @"✦";
  });
}

- (void)trackExternalApps {
  [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app.processIdentifier != getpid()) ActionsNoteExternalApp(app.processIdentifier);
  }];
  ActionsNoteExternalApp(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier);
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  [GroupStore.shared load];
  [self trackExternalApps];

  self.status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
  self.status.button.title = @"✦";
  self.status.menu = [self makeMenu];
  ActionsShowConfirmation = ^(NSString *message) { [self showConfirmation:message]; };

  // A changed shortcut shows in the menu.
  [NSNotificationCenter.defaultCenter addObserverForName:ShortcutsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
    self.status.menu = [self makeMenu];
  }];

  if (![Shortcuts.shared registerAll]) {
    NSString *names = [[Shortcuts.shared namesOfShortcutsInUse] componentsJoinedByString:@", "];
    ActionsShowAlert(@"Shortcut unavailable", [NSString stringWithFormat:@"macOS or another app already uses the shortcut for: %@. Use the menu bar icon instead.", names]);
  }
}

@end

#pragma mark - Self-tests

// A store that saves to a throwaway suite, so a test never changes the saved constellations.
static GroupStore *TestStore(NSDictionary *groups, NSArray *recent) {
  GroupStore *store = [[GroupStore alloc] initWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:@"local.constellations.test.store"]];
  store.groups = [groups mutableCopy];
  store.recent = [recent mutableCopy];
  return store;
}

static void Press(GroupPalette *palette, SEL command) {
  [palette control:palette.search textView:[NSTextView new] doCommandBySelector:command];
}

static void Type(GroupPalette *palette, NSString *text) {
  palette.search.stringValue = text;
  [palette refresh];
}

// Needs a window server and a focused session. Fails if the panel cannot become key.
static int TestPanel(void) {
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  GroupStore *store = TestStore(@{@"Writing": [NSMutableArray array]}, @[@"Writing"]);
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:PaletteModeRecall suggestion:nil];
  [palette.window center];
  [palette.window makeKeyAndOrderFront:nil];
  [palette.window makeFirstResponder:palette.search];

  // Wait for the panel to become key instead of guessing how long that takes.
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
  while (!palette.window.isKeyWindow && deadline.timeIntervalSinceNow > 0) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  BOOL becameKey = palette.window.isKeyWindow;

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    // Clear anything typed into the live panel meanwhile, so Return picks the first row.
    Type(palette, @"");
    Press(palette, @selector(insertNewline:));
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [palette dismiss];
  });
  [NSApp runModalForWindow:palette.window];

  if (!becameKey || ![palette.choice isEqualToString:@"Writing"]) {
    fprintf(stderr, "Panel failed to become key (%s) or confirm its selection (choice: %s).\n", becameKey ? "ok" : "not key", palette.choice.UTF8String ?: "none");
    return 1;
  }
  puts("Non-activating panel became key and confirmed a selection.");
  return 0;
}

// With `focused`, the panel is shown briefly and its field made first responder,
// so the render shows the field as it looks live, not as it looks offscreen.
// `step` puts the manage palette in one of its states: windows, rename, refused or delete.
// The sample windows do not exist, so the manage rows show them as missing.
static int RenderPalette(const char *path, PaletteMode mode, BOOL focused, NSString *step) {
  [NSApplication sharedApplication];
  NSMutableArray *(^windows)(NSUInteger) = ^NSMutableArray *(NSUInteger count) {
    NSMutableArray *array = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
      [array addObject:@{WindowKeyApp: @"TextEdit", WindowKeyTitle: [NSString stringWithFormat:@"Notes %lu.txt", (unsigned long)i + 1]}];
    }
    return array;
  };
  GroupStore *store = TestStore(@{@"Writing": windows(2), @"Research": windows(3), @"Music": windows(1)}, @[@"Writing", @"Research", @"Music"]);
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:mode suggestion:mode == PaletteModeAdd ? @"Notes" : nil];
  if ([step isEqualToString:@"windows"]) [palette openSelected];
  if ([step isEqualToString:@"rename"] || [step isEqualToString:@"refused"]) [palette beginRename];
  if ([step isEqualToString:@"refused"]) { Type(palette, @"Research"); Press(palette, @selector(insertNewline:)); }
  if ([step isEqualToString:@"delete"]) [palette requestDelete];
  if (focused) {
    [palette.window makeKeyAndOrderFront:nil];
    [palette.window makeFirstResponder:palette.search];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
  }
  NSView *view = palette.window.contentView;
  NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  if (focused) [palette.window orderOut:nil];
  NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 0 : 1;
}

// --render-shortcuts <png> [dark]: the Keyboard Shortcuts window, with the saved shortcuts.
static int RenderShortcuts(const char *path, BOOL dark, BOOL recording) {
  [NSApplication sharedApplication];
  ShortcutsWindowController *controller = [ShortcutsWindowController new];
  if (recording) [[controller pillForMode:PaletteModeAdd] performClick:nil];
  // A window that is not shown has no background of its own and no appearance, so give both.
  NSView *view = controller.window.contentView;
  view.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
  view.wantsLayer = YES;
  [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
    view.layer.backgroundColor = NSColor.windowBackgroundColor.CGColor;
  }];
  NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 0 : 1;
}

// Each failed check returns its own code, so a failure says which one it was.
static int TestPalette(void) {
  [NSApplication sharedApplication];
  GroupStore *store = TestStore(@{@"Akyuu": [NSMutableArray array], @"Research": [NSMutableArray array], @"Archive": [NSMutableArray array]}, @[@"Research", @"Akyuu", @"Archive"]);
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:PaletteModeRecall suggestion:nil];

  if (![palette.matches isEqualToArray:store.recent] || palette.table.selectedRow != 0) return 10;
  Type(palette, @"ak");
  if (![palette.matches isEqualToArray:@[@"Akyuu"]]) return 11;

  Type(palette, @"a");
  Press(palette, @selector(moveDown:));
  if (palette.table.selectedRow != 1 || ![palette.matches[1] isEqualToString:@"Akyuu"]) return 12;
  Press(palette, @selector(moveUp:));
  if (palette.table.selectedRow != 0) return 13;

  Type(palette, @"nothing matches");
  Press(palette, @selector(moveDown:));
  if (palette.matches.count || palette.table.selectedRow != -1) return 14;

  GroupPalette *adding = [[GroupPalette alloc] initWithStore:store mode:PaletteModeAdd suggestion:@"New project"];
  if (adding.createRow != 0 || ![adding.matches.firstObject isEqualToString:@"New project"]) return 15;
  Type(adding, @"ak");
  if (![adding.matches.firstObject isEqualToString:@"Akyuu"] || adding.createRow != 1) return 16;
  Type(adding, @"AKYUU");
  if (adding.createRow != -1 || adding.matches.count != 1) return 17;

  puts("Palette ordering, filtering and arrow navigation passed.");
  return 0;
}

static ShortcutBinding *Binding(UInt32 keyCode, UInt32 modifiers, NSString *label) {
  return [[ShortcutBinding alloc] initWithKeyCode:keyCode modifiers:modifiers keyLabel:label];
}

// Uses a throwaway defaults suite, so it never reads or changes the saved shortcuts.
static int TestShortcuts(void) {
  NSString *suite = @"local.constellations.test.shortcuts";
  NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
  [defaults removePersistentDomainForName:suite];
  UInt32 all = controlKey | optionKey | cmdKey;

  Shortcuts *shortcuts = [[Shortcuts alloc] initWithDefaults:defaults];
  if (![[shortcuts bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"]) return 20;
  if ([shortcuts bindingForMode:PaletteModeManage]) return 21;

  if (![shortcuts problemWithBinding:Binding(kVK_ANSI_M, 0, @"M") forMode:PaletteModeManage]) return 22;
  if (![shortcuts problemWithBinding:Binding(kVK_ANSI_M, shiftKey, @"M") forMode:PaletteModeManage]) return 23;
  ShortcutBinding *taken = Binding(kVK_ANSI_P, all, @"P");
  if (![shortcuts problemWithBinding:taken forMode:PaletteModeAdd]) return 24;
  if ([shortcuts problemWithBinding:taken forMode:PaletteModeRecall]) return 25;  // an action may keep its own shortcut

  if ([shortcuts setBinding:Binding(kVK_ANSI_M, all, @"M") forMode:PaletteModeManage]) return 26;
  Shortcuts *reloaded = [[Shortcuts alloc] initWithDefaults:defaults];
  if (![[reloaded bindingForMode:PaletteModeManage].display isEqualToString:@"⌃⌥⌘M"]) return 27;

  [reloaded setBinding:nil forMode:PaletteModeAdd];
  Shortcuts *cleared = [[Shortcuts alloc] initWithDefaults:defaults];
  if ([cleared bindingForMode:PaletteModeAdd]) return 28;  // a cleared shortcut does not come back as its default

  [cleared resetToDefaults];
  if (![[cleared bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"] || [cleared bindingForMode:PaletteModeManage]) return 29;

  // The shortcut that opens the Keyboard Shortcuts window is optional, like Manage's.
  if ([cleared bindingForMode:PaletteModeShortcuts]) return 34;
  if ([cleared setBinding:Binding(kVK_ANSI_K, all, @"K") forMode:PaletteModeShortcuts]) return 35;
  Shortcuts *withWindowKey = [[Shortcuts alloc] initWithDefaults:defaults];
  if (![[withWindowKey bindingForMode:PaletteModeShortcuts].display isEqualToString:@"⌃⌥⌘K"]) return 36;
  if (![withWindowKey problemWithBinding:Binding(kVK_ANSI_K, all, @"K") forMode:PaletteModeManage]) return 37;  // taken now

  if (![ShortcutKeyLabel(kVK_Space, @" ") isEqualToString:@"Space"]) return 30;
  if (![ShortcutKeyLabel(kVK_ANSI_G, @"g") isEqualToString:@"G"]) return 31;
  if (![ShortcutKeyLabel(kVK_F5, nil) isEqualToString:@"F5"]) return 32;
  if (![Binding(kVK_ANSI_G, all | shiftKey, @"G").display isEqualToString:@"⌃⌥⇧⌘G"]) return 33;

  [defaults removePersistentDomainForName:suite];
  puts("Shortcut validation, saving and labels passed.");
  return 0;
}

static NSEvent *KeyPress(UInt32 keyCode, NSEventModifierFlags flags, NSString *characters) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0
                           context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:(unsigned short)keyCode];
}

// Sends the key press through the application, where the recorder's event monitor sees it.
static void Send(NSEvent *event) {
  [NSApp postEvent:event atStart:NO];
  NSEvent *next = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.5] inMode:NSDefaultRunLoopMode dequeue:YES];
  if (next) [NSApp sendEvent:next];
}

// Drives the Keyboard Shortcuts window with key presses. Uses a throwaway defaults suite.
static int TestRecorder(void) {
  [NSApplication sharedApplication];
  NSString *suite = @"local.constellations.test.recorder";
  NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
  [defaults removePersistentDomainForName:suite];
  Shortcuts *shortcuts = [[Shortcuts alloc] initWithDefaults:defaults];
  [Shortcuts setShared:shortcuts];
  ShortcutsWindowController *window = [ShortcutsWindowController new];
  NSEventModifierFlags all = NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;

  if (![[window pillForMode:PaletteModeManage].title isEqualToString:@"Record"]) return 40;
  [[window pillForMode:PaletteModeManage] performClick:nil];
  if (!window.isRecording || ![[window pillForMode:PaletteModeManage].title isEqualToString:@"Enter shortcut…"]) return 41;
  Send(KeyPress(kVK_ANSI_M, all, @"m"));
  if (window.isRecording || ![[shortcuts bindingForMode:PaletteModeManage].display isEqualToString:@"⌃⌥⌘M"]) return 42;
  if (![[window pillForMode:PaletteModeManage].title isEqualToString:@"⌃⌥⌘M"]) return 43;

  [[window pillForMode:PaletteModeAdd] performClick:nil];
  Send(KeyPress(kVK_ANSI_P, all, @"p"));  // Recall has this one
  if (![[shortcuts bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"]) return 44;
  if (![[window noteForMode:PaletteModeAdd] hasPrefix:@"Already used by"]) return 45;

  [[window pillForMode:PaletteModeAdd] performClick:nil];
  Send(KeyPress(kVK_ANSI_X, 0, @"x"));  // no modifier
  if (![[shortcuts bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"] || ![[window noteForMode:PaletteModeAdd] hasPrefix:@"Use at least"]) return 46;

  [[window pillForMode:PaletteModeAdd] performClick:nil];
  Send(KeyPress(kVK_Escape, 0, @"\e"));
  if (window.isRecording || ![[shortcuts bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"]) return 47;

  [[window pillForMode:PaletteModeManage] performClick:nil];
  Send(KeyPress(kVK_Delete, 0, @"\x7f"));
  if ([shortcuts bindingForMode:PaletteModeManage] || ![[window pillForMode:PaletteModeManage].title isEqualToString:@"Record"]) return 48;

  [[window pillForMode:PaletteModeAdd] performClick:nil];
  [[window pillForMode:PaletteModeAdd] performClick:nil];  // a second click cancels
  if (window.isRecording) return 49;

  // Without the mouse: Down and Up choose a row, Return records, Delete clears, and Down
  // past the last row reaches Reset to defaults.
  BOOL (^navigate)(UInt32) = ^BOOL(UInt32 keyCode) { return [window handleNavigationKey:KeyPress(keyCode, 0, @"")]; };
  for (int i = 0; i < 6; i++) navigate(kVK_UpArrow);  // clicking a shortcut selected its row
  if (window.selectedIndex != 0) return 80;
  navigate(kVK_DownArrow);
  navigate(kVK_DownArrow);
  if (window.selectedIndex != 2) return 81;
  if (!navigate(kVK_Return) || !window.isRecording) return 82;
  if (navigate(kVK_DownArrow)) return 83;  // the recorder has the keys now
  Send(KeyPress(kVK_ANSI_K, all, @"k"));
  if (![[shortcuts bindingForMode:PaletteModeUpdateLayout].display isEqualToString:@"⌃⌥⌘K"] || window.isRecording) return 84;
  navigate(kVK_UpArrow);
  if (window.selectedIndex != 1) return 85;
  navigate(kVK_Delete);
  if ([shortcuts bindingForMode:PaletteModeAdd]) return 86;
  for (int i = 0; i < 7; i++) navigate(kVK_DownArrow);
  if (window.selectedIndex != 5) return 87;  // the five rows, then Reset to defaults
  if (navigate(kVK_Delete)) return 88;  // Delete does nothing on Reset to defaults
  navigate(kVK_Return);
  if (![[shortcuts bindingForMode:PaletteModeAdd].display isEqualToString:@"⌃⌥⌘G"]) return 89;
  if (![[shortcuts bindingForMode:PaletteModeUpdateLayout].display isEqualToString:@"⌃⌥⌘L"]) return 90;

  [defaults removePersistentDomainForName:suite];
  puts("Recorder saved, refused, cancelled and cleared shortcuts as expected, from the mouse and the keyboard.");
  return 0;
}

// Drives the manage palette with the keys the user presses, against a throwaway store.
static int TestManage(void) {
  [NSApplication sharedApplication];
  NSString *suite = @"local.constellations.test.manage";
  NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
  [defaults removePersistentDomainForName:suite];
  GroupStore *store = [[GroupStore alloc] initWithDefaults:defaults];
  NSDictionary *(^window)(NSString *, NSInteger) = ^NSDictionary *(NSString *title, NSInteger identifier) {
    return @{WindowKeyApp: @"TextEdit", WindowKeyTitle: title, WindowKeyID: @(identifier), WindowKeyPID: @(getpid())};
  };
  store.groups = [@{@"Writing": [@[window(@"Chapter.txt", 1), window(@"Outline.txt", 2)] mutableCopy],
                    @"Research": [@[window(@"Reading.txt", 3)] mutableCopy],
                    @"Music": [NSMutableArray array]} mutableCopy];
  store.recent = [@[@"Writing", @"Research", @"Music"] mutableCopy];
  NSEventModifierFlags command = NSEventModifierFlagCommand;
  NSEvent *commandDelete = KeyPress(kVK_Delete, command, @"\x7f");
  NSEvent *commandR = KeyPress(kVK_ANSI_R, command, @"r");

  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:PaletteModeManage suggestion:nil];
  if (![palette.matches isEqualToArray:store.recent]) return 50;
  if (![[palette detailOfRow:0] isEqualToString:@"⌘R rename  ⌘⌫ delete"] || ![[palette detailOfRow:1] isEqualToString:@"1 window"]) return 51;

  // Return opens the windows. Command-Delete removes one. Escape goes back.
  Press(palette, @selector(insertNewline:));
  if (palette.manageState != PaletteManageWindows || ![palette.managed isEqualToString:@"Writing"] || palette.rowCount != 2) return 52;
  if (![[palette titleOfRow:0] containsString:@"Chapter.txt"] || ![[palette detailOfRow:0] isEqualToString:@"⌘⌫ remove"] || [palette detailOfRow:1].length) return 53;
  Press(palette, @selector(moveDown:));
  if (![palette handleKeyEquivalent:commandDelete]) return 54;
  if (store.groups[@"Writing"].count != 1 || palette.rowCount != 1) return 55;
  Type(palette, @"zzz");
  if (palette.rowCount != 0) return 56;
  Press(palette, @selector(cancelOperation:));
  if (palette.manageState != PaletteManageList || palette.table.selectedRow != 0 || palette.search.stringValue.length) return 57;

  // Command-R renames in the same panel. A taken name is refused, and typing clears the refusal.
  if (![palette handleKeyEquivalent:commandR] || palette.manageState != PaletteManageRename) return 58;
  if (![palette.search.stringValue isEqualToString:@"Writing"]) return 59;
  Type(palette, @"research");
  Press(palette, @selector(insertNewline:));
  if (palette.manageState != PaletteManageRename || ![palette.renameProblem isEqualToString:@"Name already in use"]) return 60;
  if (![[palette detailOfRow:0] isEqualToString:@"Name already in use"]) return 61;
  Type(palette, @"Notes");
  if (palette.renameProblem) return 62;
  Press(palette, @selector(insertNewline:));
  if (palette.manageState != PaletteManageList || store.groups[@"Notes"].count != 1 || store.groups[@"Writing"]) return 63;
  if (![store.recent[0] isEqualToString:@"Notes"] || ![palette.matches[0] isEqualToString:@"Notes"] || palette.table.selectedRow != 0) return 64;
  [palette handleKeyEquivalent:commandR];
  Type(palette, @"Zzz");
  Press(palette, @selector(cancelOperation:));  // Escape leaves the rename
  if (palette.manageState != PaletteManageList || store.groups[@"Notes"] == nil || store.groups[@"Zzz"]) return 65;
  GroupStore *reloaded = [[GroupStore alloc] initWithDefaults:defaults];
  [reloaded load];
  if (reloaded.groups[@"Notes"].count != 1 || reloaded.groups[@"Writing"]) return 66;  // each change was saved

  // Delete asks first. Moving or Escape cancels it. A second Command-Delete deletes.
  Press(palette, @selector(moveDown:));
  [palette handleKeyEquivalent:commandDelete];
  if (!palette.confirmingDelete || ![[palette detailOfRow:1] isEqualToString:@"⌘⌫ again to delete"] || store.groups[@"Research"] == nil) return 67;
  Press(palette, @selector(moveDown:));
  if (palette.confirmingDelete) return 68;
  Press(palette, @selector(moveUp:));
  [palette handleKeyEquivalent:commandDelete];
  Press(palette, @selector(cancelOperation:));
  if (palette.confirmingDelete || palette.closing || store.groups[@"Research"] == nil) return 69;
  [palette handleKeyEquivalent:commandDelete];
  [palette handleKeyEquivalent:commandDelete];
  if (store.groups[@"Research"] || ![palette.matches isEqualToArray:(@[@"Notes", @"Music"])] || palette.table.selectedRow != 1) return 70;

  // Escape on the list closes the palette.
  Press(palette, @selector(cancelOperation:));
  if (!palette.closing) return 71;

  [defaults removePersistentDomainForName:suite];
  puts("Manage opened, removed, renamed and deleted from the keyboard.");
  return 0;
}

// Opens real alerts and answers each with a key press. It shows each alert for a moment.
static int TestAlerts(void) {
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  __block BOOL stuck = NO;

  NSModalResponse (^answer)(NSAlert *, UInt32, NSString *) = ^NSModalResponse(NSAlert *alert, UInt32 keyCode, NSString *characters) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      // Address the key to the alert's window, as the window server would.
      [alert.window makeKeyAndOrderFront:nil];
      [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:alert.window.windowNumber
                                         context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:(unsigned short)keyCode]
               atStart:YES];
    });
    // If the key never arrives, close the alert so the test fails instead of hanging.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (NSApp.modalWindow) { stuck = YES; [NSApp abortModal]; }
    });
    return ActionsRunAlert(alert);
  };
  NSAlert *(^alert)(NSUInteger) = ^NSAlert *(NSUInteger buttons) {
    NSAlert *made = [NSAlert new];
    made.messageText = @"Test";
    if (buttons == 2) { [made addButtonWithTitle:@"Reconnect"]; [made addButtonWithTitle:@"Skip"]; }
    return made;
  };

  NSModalResponse escapeOne = answer(alert(1), kVK_Escape, @"\e");
  NSModalResponse escapeTwo = answer(alert(2), kVK_Escape, @"\e");
  answer(alert(1), kVK_Return, @"\r");  // an OK alert has no useful response, only that it closes
  NSModalResponse returnTwo = answer(alert(2), kVK_Return, @"\r");
  if (stuck) return 100;
  if (escapeOne != NSAlertFirstButtonReturn) return 101;  // Escape closes an OK alert
  if (escapeTwo != NSAlertSecondButtonReturn) return 102;  // Escape takes the second button
  if (returnTwo != NSAlertFirstButtonReturn) return 103;  // Return takes the first
  puts("Alerts answered Return and Escape.");
  return 0;
}

#pragma mark - Entry point

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc == 2 && strcmp(argv[1], "--test-panel") == 0) return TestPanel();
    if (argc == 2 && strcmp(argv[1], "--test-palette") == 0) return TestPalette();
    if (argc == 2 && strcmp(argv[1], "--test-shortcuts") == 0) return TestShortcuts();
    if (argc == 2 && strcmp(argv[1], "--test-recorder") == 0) return TestRecorder();
    if (argc == 2 && strcmp(argv[1], "--test-manage") == 0) return TestManage();
    if (argc == 2 && strcmp(argv[1], "--test-alerts") == 0) return TestAlerts();
    // --render-shortcuts <png> [dark] [recording]
    if (argc >= 3 && strcmp(argv[1], "--render-shortcuts") == 0) {
      BOOL dark = NO, recording = NO;
      for (int i = 3; i < argc; i++) {
        if (strcmp(argv[i], "dark") == 0) dark = YES;
        if (strcmp(argv[i], "recording") == 0) recording = YES;
      }
      return RenderShortcuts(argv[2], dark, recording);
    }
    // --render-palette <png> [add|layout|manage|windows|rename|refused|delete] [focus]
    // Recall is the default mode. The last four are states of manage.
    if (argc >= 3 && strcmp(argv[1], "--render-palette") == 0) {
      PaletteMode mode = PaletteModeRecall;
      BOOL focused = NO;
      NSString *step = nil;
      for (int i = 3; i < argc; i++) {
        NSString *word = [NSString stringWithUTF8String:argv[i]];
        if ([word isEqualToString:@"add"]) mode = PaletteModeAdd;
        if ([word isEqualToString:@"layout"]) mode = PaletteModeUpdateLayout;
        if ([word isEqualToString:@"manage"]) mode = PaletteModeManage;
        if ([@[@"windows", @"rename", @"refused", @"delete"] containsObject:word]) { mode = PaletteModeManage; step = word; }
        if ([word isEqualToString:@"focus"]) focused = YES;
      }
      return RenderPalette(argv[2], mode, focused, step);
    }

    if (!SpacesAvailable() || !WindowsAvailable()) {
      fprintf(stderr, "Required macOS window APIs unavailable.\n");
      return 1;
    }
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    Delegate *delegate = [Delegate new];
    NSApp.delegate = delegate;
    [NSApp run];
  }
}
