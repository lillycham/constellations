#import "Palette.h"

static const CGFloat PaletteWidth = 520, PaletteHeight = 362, HeaderHeight = 48;
static const CGFloat RowIconInset = 27;

// What the header shows for each mode. A nil hotkey shows none, and a nil
// symbol means the ✦.
static NSString *ModeTitle(PaletteMode mode) {
  switch (mode) {
    case PaletteModeAdd: return @"ADD TO CONSTELLATION";
    case PaletteModeRecall: return @"RECALL CONSTELLATION";
    case PaletteModeUpdateLayout: return @"UPDATE LAYOUT";
    case PaletteModeManage: return @"MANAGE CONSTELLATIONS";
  }
}

static NSString *ModeHotkey(PaletteMode mode) {
  switch (mode) {
    case PaletteModeAdd: return @"⌃⌥⌘G";
    case PaletteModeRecall: return @"⌃⌥⌘P";
    case PaletteModeUpdateLayout: return @"⌃⌥⌘L";
    case PaletteModeManage: return nil;
  }
}

static NSString *ModeSymbol(PaletteMode mode) {
  switch (mode) {
    case PaletteModeAdd: return @"plus.circle";
    case PaletteModeRecall: return nil;
    case PaletteModeUpdateLayout: return @"rectangle.3.group";
    case PaletteModeManage: return @"slider.horizontal.3";
  }
}

// The ✦ from the menu bar, as an image: the icon for a constellation.
static NSImage *StarIcon(CGFloat fontSize, CGFloat edge, NSColor *colour) {
  NSDictionary *attributes = @{NSFontAttributeName: [NSFont systemFontOfSize:fontSize], NSForegroundColorAttributeName: colour};
  NSAttributedString *star = [[NSAttributedString alloc] initWithString:@"✦" attributes:attributes];
  return [NSImage imageWithSize:NSMakeSize(edge, edge) flipped:NO drawingHandler:^BOOL(NSRect rect) {
    NSSize size = star.size;
    [star drawAtPoint:NSMakePoint(NSMidX(rect) - size.width / 2, NSMidY(rect) - size.height / 2)];
    return YES;
  }];
}

// A symbol drawn in a fixed colour. Nil where the symbol does not exist.
static NSImage *Symbol(NSString *name, CGFloat size, NSColor *colour) {
  NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  NSImageSymbolConfiguration *sizing = [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightRegular];
  NSImageSymbolConfiguration *tint = [NSImageSymbolConfiguration configurationWithPaletteColors:@[colour]];
  return [image imageWithSymbolConfiguration:[sizing configurationByApplyingConfiguration:tint]];
}

@interface PalettePanel : NSPanel
@end

@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// A table cell that draws its text in the vertical middle of the row, inset from the left.
// With an icon set, the icon sits at the left edge and the text moves right of it.
@interface CenteredTextFieldCell : NSTextFieldCell
@property NSImage *icon;
@end

@implementation CenteredTextFieldCell
- (NSRect)centredRectForBounds:(NSRect)bounds {
  NSRect rect = NSInsetRect(bounds, 10, 0);
  if (self.icon) { rect.origin.x += RowIconInset; rect.size.width -= RowIconInset; }
  CGFloat height = [self cellSizeForBounds:rect].height;
  rect.origin.y += (rect.size.height - height) / 2;
  rect.size.height = height;
  return rect;
}
- (NSRect)titleRectForBounds:(NSRect)bounds { return [self centredRectForBounds:bounds]; }
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
  if (self.icon) {
    NSSize size = self.icon.size;
    NSRect box = NSMakeRect(NSMinX(frame) + 4, NSMidY(frame) - size.height / 2, size.width, size.height);
    [self.icon drawInRect:box];
  }
  [super drawInteriorWithFrame:[self centredRectForBounds:frame] inView:view];
}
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
@property PaletteMode mode;
@property NSImage *constellationIcon;
@property NSImage *createIcon;
@end

@implementation GroupPalette

#pragma mark - Construction

- (instancetype)initWithStore:(GroupStore *)store mode:(PaletteMode)mode suggestion:(NSString *)suggestion {
  NSRect frame = NSMakeRect(0, 0, PaletteWidth, PaletteHeight);
  NSPanel *panel = [[PalettePanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
  self = [super initWithWindow:panel];
  if (!self) return nil;

  _store = store;
  _mode = mode;
  _suggestion = suggestion;
  _createRow = -1;

  NSColor *iconColour = [NSColor colorWithWhite:1 alpha:0.85];
  _constellationIcon = StarIcon(17, 18, iconColour);
  _createIcon = Symbol(@"plus", 15, iconColour);

  panel.title = ModeTitle(mode).capitalizedString;
  panel.delegate = self;
  panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  panel.opaque = NO;
  panel.backgroundColor = NSColor.clearColor;
  panel.hasShadow = YES;
  panel.level = NSFloatingWindowLevel;

  NSView *content = [self makeContentView:frame];
  panel.contentView = content;
  [content addSubview:[self makeHeader]];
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
  // A mask image, not layer.cornerRadius: the window shadow follows the mask,
  // so no square outline shows at the corners.
  content.maskImage = [self roundedMaskWithRadius:16];
  return content;
}

- (NSImage *)roundedMaskWithRadius:(CGFloat)radius {
  CGFloat edge = radius * 2 + 1;
  NSImage *mask = [NSImage imageWithSize:NSMakeSize(edge, edge) flipped:NO drawingHandler:^BOOL(NSRect rect) {
    [NSColor.blackColor set];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
    return YES;
  }];
  mask.capInsets = NSEdgeInsetsMake(radius, radius, radius, radius);
  mask.resizingMode = NSImageResizingModeStretch;
  return mask;
}

// The mode, so it is clear at a glance which hotkey opened the palette:
// an icon and a title on the left, the hotkey on the right.
- (NSView *)makeHeader {
  NSView *header = [[NSView alloc] initWithFrame:NSMakeRect(0, PaletteHeight - HeaderHeight, PaletteWidth, HeaderHeight)];

  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 14, 22, 22)];
  NSColor *headerColour = [NSColor colorWithWhite:1 alpha:0.7];
  NSString *symbol = ModeSymbol(self.mode);
  icon.image = symbol ? [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] : StarIcon(19, 22, headerColour);
  icon.contentTintColor = headerColour;
  [header addSubview:icon];

  NSString *title = ModeTitle(self.mode);
  NSDictionary *titleAttributes = @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                                    NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.7],
                                    NSKernAttributeName: @0.6};
  NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc] initWithString:title attributes:titleAttributes]];
  label.frame = NSMakeRect(52, 15, 300, 18);
  [header addSubview:label];

  // Right-aligned with the detail column below it.
  NSMutableParagraphStyle *rightAligned = [NSMutableParagraphStyle new];
  rightAligned.alignment = NSTextAlignmentRight;
  NSDictionary *hotkeyAttributes = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium],
                                     NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.45],
                                     NSParagraphStyleAttributeName: rightAligned};
  NSString *hotkey = ModeHotkey(self.mode);
  if (hotkey) {
    NSTextField *hotkeyLabel = [NSTextField labelWithAttributedString:[[NSAttributedString alloc] initWithString:hotkey attributes:hotkeyAttributes]];
    hotkeyLabel.frame = NSMakeRect(PaletteWidth - 30 - 100, 16, 100, 16);
    [header addSubview:hotkeyLabel];
  }
  return header;
}

- (NSView *)makeSearchIcon {
  // Centred on the text of the field beside it, which sits about 295pt up from the bottom.
  // Sized to the text, as in Spotlight.
  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(18, 281, 28, 28)];
  icon.image = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Search"];
  icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightRegular];
  icon.contentTintColor = [NSColor colorWithWhite:1 alpha:0.65];
  return icon;
}

- (NSView *)makeSearchField {
  NSString *placeholder = self.mode == PaletteModeAdd ? @"Find or create a constellation…" : @"Search constellations…";
  NSFont *font = [NSFont systemFontOfSize:22];
  // The placeholder needs its own font, or it shrinks to the default size once the field is focused.
  NSDictionary *attributes = @{NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.55], NSFontAttributeName: font};

  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(54, 274, 444, 34)];
  field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:placeholder attributes:attributes];
  field.delegate = self;
  field.bezeled = NO;
  field.bordered = NO;
  field.drawsBackground = NO;
  field.focusRingType = NSFocusRingTypeNone;
  field.usesSingleLineMode = YES;
  field.font = font;
  field.textColor = NSColor.whiteColor;
  self.search = field;
  return field;
}

- (NSView *)makeDivider {
  NSView *divider = [[NSView alloc] initWithFrame:NSMakeRect(18, 260, 484, 0.5)];
  divider.wantsLayer = YES;
  divider.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.18].CGColor;
  return divider;
}

- (NSView *)makeTableScrollView {
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 12, PaletteWidth, 238)];
  scroll.hasVerticalScroller = YES;
  scroll.borderType = NSNoBorder;
  scroll.drawsBackground = NO;

  NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.bounds];

  // Two columns: the name on the left, a dimmer detail on the right.
  NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
  CenteredTextFieldCell *nameCell = [CenteredTextFieldCell new];
  nameCell.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
  nameCell.textColor = NSColor.whiteColor;
  nameCell.lineBreakMode = NSLineBreakByTruncatingTail;
  nameColumn.dataCell = nameCell;
  nameColumn.width = 340;
  [table addTableColumn:nameColumn];
  table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

  NSTableColumn *detailColumn = [[NSTableColumn alloc] initWithIdentifier:@"detail"];
  CenteredTextFieldCell *detailCell = [CenteredTextFieldCell new];
  detailCell.font = [NSFont systemFontOfSize:14];
  detailCell.textColor = [NSColor colorWithWhite:1 alpha:0.65];
  detailCell.alignment = NSTextAlignmentRight;
  detailColumn.dataCell = detailCell;
  detailColumn.width = 140;
  [table addTableColumn:detailColumn];
  table.headerView = nil;
  table.focusRingType = NSFocusRingTypeNone;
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
  if (self.mode != PaletteModeAdd) return nil;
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

- (BOOL)isCreateRow:(NSInteger)row { return self.createName && row == self.createRow; }

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  NSString *name = self.matches[(NSUInteger)row];
  if ([column.identifier isEqualToString:@"name"]) return name;
  if ([self isCreateRow:row]) return @"Add windows";
  NSUInteger count = self.store.groups[name].count;
  return [NSString stringWithFormat:@"%lu %@", (unsigned long)count, count == 1 ? @"window" : @"windows"];
}

// The cell is shared by every row, so the icon is set just before each row draws.
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  if (![column.identifier isEqualToString:@"name"]) return;
  ((CenteredTextFieldCell *)cell).icon = [self isCreateRow:row] ? self.createIcon : self.constellationIcon;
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

NSString *PickGroup(GroupStore *store, PaletteMode mode, NSString *suggestion) {
  GroupPalette *palette = [[GroupPalette alloc] initWithStore:store mode:mode suggestion:suggestion];
  [palette.window center];
  [palette.window makeKeyAndOrderFront:nil];
  [palette.window makeFirstResponder:palette.search];
  [palette.window invalidateShadow];
  [NSApp runModalForWindow:palette.window];
  [palette.window orderOut:nil];
  return palette.choice;
}
