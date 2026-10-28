#import "ShortcutsWindow.h"
#import <Carbon/Carbon.h>
#import "Shortcuts.h"

static const CGFloat WindowWidth = 480, RowHeight = 60, TopPadding = 8, FooterHeight = 84, SideMargin = 24;
static const CGFloat PillWidth = 140, PillHeight = 24;

// The rows: recall first, as it is the action used most.
static const PaletteMode RowModes[] = {PaletteModeRecall, PaletteModeAdd, PaletteModeUpdateLayout, PaletteModeManage};
static const NSUInteger RowCount = sizeof(RowModes) / sizeof(RowModes[0]);

@interface ShortcutsWindowController ()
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

  NSView *content = window.contentView;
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
  NSTextField *hint = [NSTextField wrappingLabelWithString:@"Click a shortcut, then press the new keys. Escape cancels and Delete clears it. A shortcut needs ⌃, ⌥ or ⌘."];
  hint.font = [NSFont systemFontOfSize:11];
  hint.textColor = NSColor.secondaryLabelColor;
  hint.frame = NSMakeRect(SideMargin, 44, WindowWidth - 2 * SideMargin, 30);
  [content addSubview:hint];

  NSButton *reset = [NSButton buttonWithTitle:@"Reset to defaults" target:self action:@selector(resetClicked:)];
  reset.frame = NSMakeRect(SideMargin - 6, 12, 140, 28);
  [content addSubview:reset];
}

// Sets every row's text from the saved bindings and the current recording.
- (void)refresh {
  CGFloat height = self.window.contentView.bounds.size.height;
  for (NSUInteger i = 0; i < RowCount; i++) {
    PaletteMode mode = RowModes[i];
    NSNumber *key = @(mode);
    ShortcutBinding *binding = [Shortcuts.shared bindingForMode:mode];
    BOOL recording = self.recording && self.recording.integerValue == mode;

    self.pills[key].title = recording ? @"Type shortcut…" : (binding ? binding.display : @"Record");

    NSString *note = self.problems[key];
    NSColor *colour = NSColor.systemRedColor;
    if (!note && [Shortcuts.shared statusForMode:mode] == ShortcutInUse) note = @"In use by another app";
    if (!note && recording) { note = @"Press the new shortcut. Escape cancels."; colour = NSColor.secondaryLabelColor; }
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
}

#pragma mark - Reading the rows (for the self-test)

- (NSButton *)pillForMode:(PaletteMode)mode { return self.pills[@(mode)]; }
- (NSString *)noteForMode:(PaletteMode)mode { return self.notes[@(mode)].stringValue; }
- (BOOL)isRecording { return self.recording != nil; }

#pragma mark - Actions

- (void)show {
  [self refresh];
  [NSApp activateIgnoringOtherApps:YES];
  [self.window makeKeyAndOrderFront:nil];
}

- (void)resetClicked:(id)sender {
  [self stopRecording];
  [self.problems removeAllObjects];
  [Shortcuts.shared resetToDefaults];
}

- (void)pillClicked:(NSButton *)pill {
  PaletteMode mode = (PaletteMode)pill.tag;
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
