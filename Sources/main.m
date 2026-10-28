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
    NSString *name = mode == PaletteModeManage ? [PaletteModeName(mode) stringByAppendingString:@"…"] : PaletteModeName(mode);
    NSString *shortcut = [Shortcuts.shared bindingForMode:mode].display;
    item(shortcut ? [NSString stringWithFormat:@"%@  %@", name, shortcut] : name, selector);
  };
  action(PaletteModeAdd, @selector(add:));
  action(PaletteModeRecall, @selector(summon:));
  action(PaletteModeUpdateLayout, @selector(updateLayout:));
  action(PaletteModeManage, @selector(manage:));
  [menu addItem:NSMenuItem.separatorItem];
  item(@"Keyboard Shortcuts…", @selector(showShortcuts:));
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

static GroupStore *TestStore(NSDictionary *groups, NSArray *recent) {
  GroupStore *store = [GroupStore new];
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
static int RenderPalette(const char *path, PaletteMode mode, BOOL focused) {
  [NSApplication sharedApplication];
  NSMutableArray *(^windows)(NSUInteger) = ^NSMutableArray *(NSUInteger count) {
    NSMutableArray *array = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) [array addObject:@{}];
    return array;
  };
  GroupStore *store = TestStore(@{@"Writing": windows(2), @"Research": windows(3), @"Music": windows(1)}, @[@"Writing", @"Research", @"Music"]);
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:mode suggestion:mode == PaletteModeAdd ? @"Notes" : nil];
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

  [defaults removePersistentDomainForName:suite];
  puts("Recorder saved, refused, cancelled and cleared shortcuts as expected.");
  return 0;
}

#pragma mark - Entry point

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc == 2 && strcmp(argv[1], "--test-panel") == 0) return TestPanel();
    if (argc == 2 && strcmp(argv[1], "--test-palette") == 0) return TestPalette();
    if (argc == 2 && strcmp(argv[1], "--test-shortcuts") == 0) return TestShortcuts();
    if (argc == 2 && strcmp(argv[1], "--test-recorder") == 0) return TestRecorder();
    // --render-shortcuts <png> [dark] [recording]
    if (argc >= 3 && strcmp(argv[1], "--render-shortcuts") == 0) {
      BOOL dark = NO, recording = NO;
      for (int i = 3; i < argc; i++) {
        if (strcmp(argv[i], "dark") == 0) dark = YES;
        if (strcmp(argv[i], "recording") == 0) recording = YES;
      }
      return RenderShortcuts(argv[2], dark, recording);
    }
    // --render-palette <png> [add|layout|manage] [focus]; recall is the default mode
    if (argc >= 3 && strcmp(argv[1], "--render-palette") == 0) {
      PaletteMode mode = PaletteModeRecall;
      BOOL focused = NO;
      for (int i = 3; i < argc; i++) {
        if (strcmp(argv[i], "add") == 0) mode = PaletteModeAdd;
        if (strcmp(argv[i], "layout") == 0) mode = PaletteModeUpdateLayout;
        if (strcmp(argv[i], "manage") == 0) mode = PaletteModeManage;
        if (strcmp(argv[i], "focus") == 0) focused = YES;
      }
      return RenderPalette(argv[2], mode, focused);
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
