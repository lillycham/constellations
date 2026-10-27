#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import "Actions.h"
#import "GroupStore.h"
#import "Palette.h"
#import "Spaces.h"
#import "Windows.h"

#pragma mark - App

typedef NS_ENUM(UInt32, HotkeyID) {
  HotkeyAdd = 1,
  HotkeySummon,
  HotkeyUpdateLayout,
};

static OSStatus HandleHotkey(EventHandlerCallRef next, EventRef event, void *context) {
  EventHotKeyID key;
  if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr) return noErr;
  switch ((HotkeyID)key.id) {
    case HotkeyAdd: ActionAddFocusedWindow(); break;
    case HotkeySummon: ActionSummonGroup(); break;
    case HotkeyUpdateLayout: ActionUpdateLayout(); break;
  }
  return noErr;
}

@interface Delegate : NSObject <NSApplicationDelegate>
@property NSStatusItem *status;
@end

@implementation Delegate

- (void)add:(id)sender { ActionAddFocusedWindow(); }
- (void)summon:(id)sender { ActionSummonGroup(); }
- (void)updateLayout:(id)sender { ActionUpdateLayout(); }
- (void)manage:(id)sender { ActionManageGroups(); }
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
  // The same names as the palette headers.
  item(@"Add to constellation  ⌃⌥⌘G", @selector(add:));
  item(@"Recall constellation  ⌃⌥⌘P", @selector(summon:));
  item(@"Update layout  ⌃⌥⌘L", @selector(updateLayout:));
  item(@"Manage constellations…", @selector(manage:));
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

// Returns whether all three shortcuts were registered.
- (BOOL)registerHotkeys {
  EventTypeSpec spec = {kEventClassKeyboard, kEventHotKeyPressed};
  InstallApplicationEventHandler(&HandleHotkey, 1, &spec, NULL, NULL);

  UInt32 modifiers = controlKey | optionKey | cmdKey;
  struct { UInt32 code; HotkeyID identifier; } keys[] = {
    {kVK_ANSI_G, HotkeyAdd}, {kVK_ANSI_P, HotkeySummon}, {kVK_ANSI_L, HotkeyUpdateLayout},
  };
  BOOL allRegistered = YES;
  for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
    EventHotKeyRef ref = NULL;
    EventHotKeyID identifier = {'Cnst', keys[i].identifier};
    OSStatus result = RegisterEventHotKey(keys[i].code, modifiers, identifier, GetApplicationEventTarget(), 0, &ref);
    if (result != noErr) allRegistered = NO;
  }
  return allRegistered;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  [GroupStore.shared load];
  [self trackExternalApps];

  self.status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
  self.status.button.title = @"✦";
  self.status.menu = [self makeMenu];
  ActionsShowConfirmation = ^(NSString *message) { [self showConfirmation:message]; };

  if (![self registerHotkeys]) {
    ActionsShowAlert(@"Shortcut unavailable", @"A shortcut could not be registered. Use the menu bar icon instead.");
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

#pragma mark - Entry point

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc == 2 && strcmp(argv[1], "--test-panel") == 0) return TestPanel();
    if (argc == 2 && strcmp(argv[1], "--test-palette") == 0) return TestPalette();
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
