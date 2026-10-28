#import "ShortcutsWindow.h"
#import <Carbon/Carbon.h>
#import "Shortcuts.h"

static const CGFloat WindowWidth = 480, RowHeight = 60, TopPadding = 8, FooterHeight = 52, SideMargin = 24;
static const CGFloat PillWidth = 140, PillHeight = 24;

// The rows: recall first, as it is the action used most.
static const PaletteMode RowModes[] = {PaletteModeRecall, PaletteModeAdd, PaletteModeUpdateLayout, PaletteModeManage, PaletteModeShortcuts};
static const NSUInteger RowCount = sizeof(RowModes) / sizeof(RowModes[0]);

// Highlights the selected row.
@interface SelectionView : NSView
@end

@implementation SelectionView
- (void)drawRect:(NSRect)dirty {
  [[NSColor.labelColor colorWithAlphaComponent:0.08] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] fill];
}
@end

// The window's content. It takes the keys that are not for a control.
@interface ShortcutsContentView : NSView
@property (weak) ShortcutsWindowController *controller;
@end

@implementation ShortcutsContentView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
  if (![self.controller handleNavigationKey:event]) [super keyDown:event];
}
@end

@interface ShortcutsWindowController ()
@property (readwrite) NSInteger selectedIndex;  // a row, or RowCount for Reset to defaults
@property NSView *highlight;
@property NSButton *resetButton;
@property NSMutableDictionary<NSNumber *, NSButton *> *pills;
@property NSMutableDictionary<NSNumber *, NSTextField *> *names;
@property NSMutableDictionary<NSNumber *, NSTextField *> *notes;
@property NSMutableDictionary<NSNumber *, NSString *> *problems;  // why the last attempt for an action failed
@property NSNumber *recording;  // the action being recorded, if any
@property id monitor;
@end

@implementation ShortcutsWindowController

+ (instancetype)shared {
  static ShortcutsWindowController *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [ShortcutsWindowController new]; });
  return shared;
}

- (instancetype)init {
  CGFloat height = TopPadding + RowHeight * RowCount + FooterHeight;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, WindowWidth, height)
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  self = [super initWithWindow:window];
  if (!self) return nil;

  window.title = @"Keyboard Shortcuts";
  window.releasedWhenClosed = NO;
  window.delegate = self;

  _pills = [NSMutableDictionary dictionary];
  _names = [NSMutableDictionary dictionary];
  _notes = [NSMutableDictionary dictionary];
  _problems = [NSMutableDictionary dictionary];

  ShortcutsContentView *content = [[ShortcutsContentView alloc] initWithFrame:window.contentView.bounds];
  content.controller = self;
  window.contentView = content;
  _highlight = [SelectionView new];
  [content addSubview:_highlight];
  for (NSUInteger i = 0; i < RowCount; i++) [self addRow:RowModes[i] atIndex:i to:content];
  [self addFooterTo:content];

  [window center];
  [self refresh];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:ShortcutsDidChangeNotification object:nil];
  return self;
}

#pragma mark - Layout

- (void)addRow:(PaletteMode)mode atIndex:(NSUInteger)index to:(NSView *)content {
  CGFloat height = content.bounds.size.height;
  CGFloat y = height - TopPadding - RowHeight * (index + 1);

  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(SideMargin, y + (RowHeight - 22) / 2, 22, 22)];
  icon.image = PaletteModeIcon(mode, 16, NSColor.secondaryLabelColor);
  [content addSubview:icon];

  NSTextField *name = [NSTextField labelWithString:PaletteModeName(mode)];
  name.font = [NSFont systemFontOfSize:14];
  [content addSubview:name];
  self.names[@(mode)] = name;

  NSTextField *note = [NSTextField labelWithString:@""];
  note.font = [NSFont systemFontOfSize:11];
  [content addSubview:note];
  self.notes[@(mode)] = note;

  NSButton *pill = [NSButton buttonWithTitle:@"" target:self action:@selector(pillClicked:)];
  pill.bezelStyle = NSBezelStyleRounded;
  pill.tag = mode;
  pill.refusesFirstResponder = YES;  // the keys stay with the window
  pill.frame = NSMakeRect(WindowWidth - SideMargin - PillWidth, y + (RowHeight - PillHeight) / 2, PillWidth, PillHeight);
  [content addSubview:pill];
  self.pills[@(mode)] = pill;

  if (index > 0) {
    NSBox *rule = [[NSBox alloc] initWithFrame:NSMakeRect(SideMargin, y + RowHeight, WindowWidth - 2 * SideMargin, 1)];
    rule.boxType = NSBoxSeparator;
    [content addSubview:rule];
  }
}

- (void)addFooterTo:(NSView *)content {
  NSButton *reset = [NSButton buttonWithTitle:@"Reset to defaults" target:self action:@selector(resetClicked:)];
  reset.frame = NSMakeRect(SideMargin - 6, 12, 140, 28);
  reset.refusesFirstResponder = YES;
  [content addSubview:reset];
  self.resetButton = reset;
}

// Sets every row's text from the saved bindings and the current recording.
- (void)refresh {
  CGFloat height = self.window.contentView.bounds.size.height;
  for (NSUInteger i = 0; i < RowCount; i++) {
    PaletteMode mode = RowModes[i];
    NSNumber *key = @(mode);
    ShortcutBinding *binding = [Shortcuts.shared bindingForMode:mode];
    BOOL recording = self.recording && self.recording.integerValue == mode;

    self.pills[key].title = recording ? @"Enter shortcut…" : (binding ? binding.display : @"Record");

    NSString *note = self.problems[key];
    NSColor *colour = NSColor.systemRedColor;
    if (!note && [Shortcuts.shared statusForMode:mode] == ShortcutInUse) note = @"In use by another app";
    if (!note && recording) { note = @"Esc to cancel · Delete to clear"; colour = NSColor.secondaryLabelColor; }
    NSTextField *noteField = self.notes[key];
    noteField.stringValue = note ?: @"";
    noteField.textColor = colour;
    [noteField sizeToFit];

    // The name sits in the middle of the row, and moves up to make room for a note.
    CGFloat rowY = height - TopPadding - RowHeight * (i + 1);
    NSTextField *nameField = self.names[key];
    [nameField sizeToFit];
    // Whole points only: a label on a fractional position draws blurred.
    CGFloat nameY = note ? rowY + 31 : floor(rowY + (RowHeight - nameField.frame.size.height) / 2);
    nameField.frame = NSMakeRect(SideMargin + 36, nameY, ceil(nameField.frame.size.width), ceil(nameField.frame.size.height));
    noteField.frame = NSMakeRect(SideMargin + 36, rowY + 12, WindowWidth - 2 * SideMargin - 36 - PillWidth - 12, ceil(noteField.frame.size.height));
  }

  // The selection sits behind the row, or around the Reset button.
  if (self.selectedIndex < (NSInteger)RowCount) {
    CGFloat rowY = height - TopPadding - RowHeight * (self.selectedIndex + 1);
    self.highlight.frame = NSMakeRect(SideMargin - 12, rowY + 4, WindowWidth - 2 * SideMargin + 24, RowHeight - 8);
  } else {
    self.highlight.frame = NSInsetRect(self.resetButton.frame, -3, -2);
  }
}

#pragma mark - Reading the rows (for the self-test)

- (NSButton *)pillForMode:(PaletteMode)mode { return self.pills[@(mode)]; }
- (NSString *)noteForMode:(PaletteMode)mode { return self.notes[@(mode)].stringValue; }
- (BOOL)isRecording { return self.recording != nil; }

#pragma mark - Actions

- (void)show {
  self.selectedIndex = 0;
  [self refresh];
  [NSApp activateIgnoringOtherApps:YES];
  [self.window makeKeyAndOrderFront:nil];
  [self.window makeFirstResponder:self.window.contentView];
}

// Up and Down choose a row, and Reset to defaults below the last one. Return records the
// row's shortcut, or resets. Delete clears the row's shortcut. Escape closes the window.
// Returns whether the key was used. While a shortcut records, the recorder has the keys.
- (BOOL)handleNavigationKey:(NSEvent *)event {
  if (self.recording || ShortcutModifiersFromFlags(event.modifierFlags) != 0) return NO;
  BOOL onRow = self.selectedIndex < (NSInteger)RowCount;
  PaletteMode mode = onRow ? RowModes[self.selectedIndex] : PaletteModeRecall;

  switch (event.keyCode) {
    case kVK_DownArrow: self.selectedIndex = MIN(self.selectedIndex + 1, (NSInteger)RowCount); break;
    case kVK_UpArrow: self.selectedIndex = MAX(self.selectedIndex - 1, 0); break;
    case kVK_Return:
    case kVK_ANSI_KeypadEnter:
      if (onRow) { [self.problems removeObjectForKey:@(mode)]; [self startRecording:mode]; }
      else [self resetClicked:nil];
      break;
    case kVK_Delete:
    case kVK_ForwardDelete:
      if (!onRow) return NO;
      [self.problems removeObjectForKey:@(mode)];
      [Shortcuts.shared setBinding:nil forMode:mode];
      break;
    case kVK_Escape: [self.window performClose:nil]; return YES;
    default: return NO;
  }
  [self refresh];
  return YES;
}

- (void)resetClicked:(id)sender {
  [self stopRecording];
  [self.problems removeAllObjects];
  [Shortcuts.shared resetToDefaults];
}

- (void)pillClicked:(NSButton *)pill {
  PaletteMode mode = (PaletteMode)pill.tag;
  for (NSUInteger i = 0; i < RowCount; i++) if (RowModes[i] == mode) self.selectedIndex = (NSInteger)i;
  BOOL wasRecording = self.recording && self.recording.integerValue == mode;
  [self stopRecording];
  if (wasRecording) return;  // a second click cancels
  [self.problems removeObjectForKey:@(mode)];
  [self startRecording:mode];
}

#pragma mark - Recording

- (void)startRecording:(PaletteMode)mode {
  self.recording = @(mode);
  // The hotkeys must not fire while the user types the new one.
  [Shortcuts.shared suspend];
  __weak ShortcutsWindowController *weakSelf = self;
  self.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
    return [weakSelf handleKey:event];
  }];
  [self refresh];
}

- (void)stopRecording {
  if (!self.recording) return;
  if (self.monitor) [NSEvent removeMonitor:self.monitor];
  self.monitor = nil;
  self.recording = nil;
  [Shortcuts.shared resume];  // registers again, and tells the menu
  [self refresh];
}

// Returns nil: while recording, every key press belongs to the recorder.
- (NSEvent *)handleKey:(NSEvent *)event {
  PaletteMode mode = (PaletteMode)self.recording.integerValue;
  BOOL bare = ShortcutModifiersFromFlags(event.modifierFlags) == 0;

  if (event.keyCode == kVK_Escape && bare) {
    [self stopRecording];
  } else if (bare && (event.keyCode == kVK_Delete || event.keyCode == kVK_ForwardDelete)) {
    [Shortcuts.shared setBinding:nil forMode:mode];
    [self stopRecording];
  } else {
    NSString *problem = [Shortcuts.shared setBinding:[ShortcutBinding bindingForEvent:event] forMode:mode];
    if (problem) self.problems[@(mode)] = problem;
    [self stopRecording];
  }
  return nil;
}

#pragma mark - Window

- (void)windowDidResignKey:(NSNotification *)notification { [self stopRecording]; }
- (void)windowWillClose:(NSNotification *)notification { [self stopRecording]; }

@end
