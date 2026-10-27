#import "Palette.h"

static const CGFloat PaletteWidth = 520, PaletteHeight = 318;

@interface PalettePanel : NSPanel
@end

@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface GroupPalette ()
@property (readwrite) NSTextField *search;
@property (readwrite) NSTableView *table;
@property (readwrite) NSArray<NSString *> *matches;
@property (readwrite) NSString *choice;
@property (readwrite) NSInteger createRow;
@property (readwrite) BOOL closing;
@property GroupStore *store;
@property NSString *suggestion;
@property NSString *createName;
@property BOOL adding;
@end

@implementation GroupPalette

#pragma mark - Construction

- (instancetype)initWithStore:(GroupStore *)store adding:(BOOL)adding suggestion:(NSString *)suggestion {
  NSRect frame = NSMakeRect(0, 0, PaletteWidth, PaletteHeight);
  NSPanel *panel = [[PalettePanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
  self = [super initWithWindow:panel];
  if (!self) return nil;

  _store = store;
  _adding = adding;
  _suggestion = suggestion;
  _createRow = -1;

  panel.title = adding ? @"Add window to a group" : @"Summon a group";
  panel.delegate = self;
  panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  panel.opaque = NO;
  panel.backgroundColor = NSColor.clearColor;
  panel.hasShadow = YES;
  panel.level = NSFloatingWindowLevel;

  NSView *content = [self makeContentView:frame];
  panel.contentView = content;
  [content addSubview:[self makeSearchIcon]];
  [content addSubview:[self makeSearchField]];
  [content addSubview:[self makeDivider]];
  [content addSubview:[self makeTableScrollView]];

  [self refresh];
  return self;
}

- (NSView *)makeContentView:(NSRect)frame {
  NSVisualEffectView *content = [[NSVisualEffectView alloc] initWithFrame:frame];
  content.material = NSVisualEffectMaterialHUDWindow;
  content.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  content.state = NSVisualEffectStateActive;
  content.wantsLayer = YES;
  content.layer.cornerRadius = 16;
  content.layer.masksToBounds = YES;
  content.layer.borderWidth = 0.5;
  content.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.75].CGColor;
  return content;
}

- (NSView *)makeSearchIcon {
  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 267, 24, 24)];
  icon.image = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Search"];
  icon.contentTintColor = [NSColor colorWithWhite:1 alpha:0.65];
  return icon;
}

- (NSView *)makeSearchField {
  NSString *placeholder = self.adding ? @"Search groups or type a new name…" : @"Search groups…";
  NSDictionary *attributes = @{NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.55]};

  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(54, 262, 444, 34)];
  field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:placeholder attributes:attributes];
  field.delegate = self;
  field.bezeled = NO;
  field.bordered = NO;
  field.drawsBackground = NO;
  field.font = [NSFont systemFontOfSize:22];
  field.textColor = NSColor.whiteColor;
  self.search = field;
  return field;
}

- (NSView *)makeDivider {
  NSView *divider = [[NSView alloc] initWithFrame:NSMakeRect(18, 248, 484, 0.5)];
  divider.wantsLayer = YES;
  divider.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.18].CGColor;
  return divider;
}

- (NSView *)makeTableScrollView {
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 12, 496, 226)];
  scroll.hasVerticalScroller = YES;
  scroll.borderType = NSNoBorder;
  scroll.drawsBackground = NO;

  NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.bounds];
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"group"];
  column.width = 490;
  [table addTableColumn:column];
  table.headerView = nil;
  table.backgroundColor = NSColor.clearColor;
  table.delegate = self;
  table.dataSource = self;
  table.rowHeight = 36;
  table.intercellSpacing = NSMakeSize(0, 2);
  table.target = self;
  table.doubleAction = @selector(confirm);

  scroll.documentView = table;
  self.table = table;
  return scroll;
}

#pragma mark - Matching

// The name the user could create: what they typed, else the suggestion.
// Nil unless adding and no existing group already has that name.
- (NSString *)creatableNameForQuery:(NSString *)query {
  if (!self.adding) return nil;
  NSString *candidate = query.length ? query : self.suggestion;
  if (!candidate.length || [self.store hasGroupNamed:candidate ignoring:nil]) return nil;
  return candidate;
}

- (void)refresh {
  NSString *query = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSString *creatable = [self creatableNameForQuery:query];
  NSMutableArray *matches = [NSMutableArray array];

  // With nothing typed, the suggestion leads. Once typing, it trails the matches.
  if (creatable && !query.length) [matches addObject:creatable];
  for (NSString *name in self.store.recent) {
    if (!self.store.groups[name]) continue;
    if (!query.length || [name localizedCaseInsensitiveContainsString:query]) [matches addObject:name];
  }
  if (creatable && query.length) [matches addObject:creatable];

  self.createName = creatable;
  self.createRow = creatable ? (NSInteger)[matches indexOfObject:creatable] : -1;
  self.matches = matches;
  [self.table reloadData];
  if (matches.count) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return self.matches.count;
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  NSString *name = self.matches[(NSUInteger)row];
  if (self.createName && row == self.createRow) return [NSString stringWithFormat:@"Create “%@”", name];
  NSUInteger count = self.store.groups[name].count;
  return [NSString stringWithFormat:@"%@   ·   %lu %@", name, (unsigned long)count, count == 1 ? @"window" : @"windows"];
}

#pragma mark - Closing

- (void)windowDidResignKey:(NSNotification *)notification { [self dismiss]; }

- (BOOL)windowShouldClose:(NSWindow *)sender {
  [self dismiss];
  return NO;
}

- (void)finishClosing {
  [NSApp stopModal];
  [self.window orderOut:nil];
}

- (void)dismiss {
  if (self.closing) return;
  self.closing = YES;
  if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [self finishClosing];
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.1;
    self.window.animator.alphaValue = 0;
  } completionHandler:^{
    [self finishClosing];
  }];
}

- (void)confirm {
  NSInteger row = self.table.selectedRow;
  if (row < 0 || row >= (NSInteger)self.matches.count) return;
  self.choice = self.matches[(NSUInteger)row];
  [self dismiss];
}

#pragma mark - Keyboard

- (void)controlTextDidChange:(NSNotification *)notification { [self refresh]; }

- (void)moveSelectionBy:(NSInteger)delta {
  if (!self.matches.count) return;
  NSInteger last = (NSInteger)self.matches.count - 1;
  NSInteger row = MAX(0, MIN(self.table.selectedRow + delta, last));
  [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
  [self.table scrollRowToVisible:row];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
  if (command == @selector(insertNewline:)) { [self confirm]; return YES; }
  if (command == @selector(cancelOperation:)) { [self dismiss]; return YES; }
  if (command == @selector(moveDown:)) { [self moveSelectionBy:1]; return YES; }
  if (command == @selector(moveUp:)) { [self moveSelectionBy:-1]; return YES; }
  return NO;
}

@end

NSString *PickGroup(GroupStore *store, BOOL adding, NSString *suggestion) {
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store adding:adding suggestion:suggestion];
  [palette.window center];
  [palette.window makeKeyAndOrderFront:nil];
  [palette.window makeFirstResponder:palette.search];
  [NSApp runModalForWindow:palette.window];
  [palette.window orderOut:nil];
  return palette.choice;
}
