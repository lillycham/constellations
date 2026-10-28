#import "Palette.h"
#import <Carbon/Carbon.h>
#import "Shortcuts.h"
#import "Windows.h"

static const CGFloat PaletteWidth = 520, PaletteHeight = 362, HeaderHeight = 48;
static const CGFloat RowIconInset = 27;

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

NSString *PaletteModeName(PaletteMode mode) {
  switch (mode) {
    case PaletteModeAdd: return @"Add to constellation";
    case PaletteModeRecall: return @"Recall constellation";
    case PaletteModeUpdateLayout: return @"Update layout";
    case PaletteModeManage: return @"Manage constellations";
    case PaletteModeShortcuts: return @"Keyboard shortcuts";
  }
}

NSImage *PaletteModeIcon(PaletteMode mode, CGFloat size, NSColor *colour) {
  switch (mode) {
    case PaletteModeAdd: return Symbol(@"plus.circle", size, colour);
    case PaletteModeRecall: return StarIcon(size + 1, size + 4, colour);
    case PaletteModeUpdateLayout: return Symbol(@"square.grid.3x3.fill", size, colour);
    case PaletteModeManage: return Symbol(@"list.bullet", size, colour);
    case PaletteModeShortcuts: return Symbol(@"keyboard", size, colour);
  }
}

@interface PalettePanel : NSPanel
// Gets every key equivalent first. The palette uses it for ⌘R and ⌘⌫.
@property (copy) BOOL (^keyEquivalentHandler)(NSEvent *);
@end

@implementation PalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
  if (self.keyEquivalentHandler && self.keyEquivalentHandler(event)) return YES;
  return [super performKeyEquivalent:event];
}
@end

static NSDictionary *HeaderTitleAttributes(void) {
  return @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
           NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.7],
           NSKernAttributeName: @0.6};
}

static NSString *Trimmed(NSString *string) {
  return [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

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
@property NSTextField *titleLabel;
@property (readwrite) PaletteManageState manageState;
@property (readwrite) NSString *managed;
@property (readwrite) BOOL confirmingDelete;
@property (readwrite) NSString *renameProblem;
@property NSArray<NSDictionary *> *windowRows;  // title, index in the constellation, icon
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

  panel.title = PaletteModeName(mode);
  panel.delegate = self;
  panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  panel.opaque = NO;
  panel.backgroundColor = NSColor.clearColor;
  panel.hasShadow = YES;
  panel.level = NSFloatingWindowLevel;
  __weak GroupPalette *weakSelf = self;
  ((PalettePanel *)panel).keyEquivalentHandler = ^BOOL(NSEvent *event) { return [weakSelf handleKeyEquivalent:event]; };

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
  icon.image = PaletteModeIcon(self.mode, 18, [NSColor colorWithWhite:1 alpha:0.7]);
  [header addSubview:icon];

  NSTextField *label = [NSTextField labelWithString:@""];
  label.frame = NSMakeRect(52, 15, 300, 18);
  [header addSubview:label];
  self.titleLabel = label;
  [self updateHeader];

  // Right-aligned with the detail column below it.
  NSMutableParagraphStyle *rightAligned = [NSMutableParagraphStyle new];
  rightAligned.alignment = NSTextAlignmentRight;
  NSDictionary *hotkeyAttributes = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium],
                                     NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.45],
                                     NSParagraphStyleAttributeName: rightAligned};
  NSString *hotkey = [Shortcuts.shared bindingForMode:self.mode].display;
  if (hotkey) {
    NSTextField *hotkeyLabel = [NSTextField labelWithAttributedString:[[NSAttributedString alloc] initWithString:hotkey attributes:hotkeyAttributes]];
    hotkeyLabel.frame = NSMakeRect(PaletteWidth - 30 - 100, 16, 100, 16);
    [header addSubview:hotkeyLabel];
  }
  return header;
}

// The title names the action. Inside manage it names the open constellation, or the rename.
- (void)updateHeader {
  NSString *title = PaletteModeName(self.mode).uppercaseString;
  if (self.mode == PaletteModeManage && self.manageState == PaletteManageWindows) title = self.managed.uppercaseString;
  if (self.mode == PaletteModeManage && self.manageState == PaletteManageRename) title = @"RENAME CONSTELLATION";
  self.titleLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:title attributes:HeaderTitleAttributes()];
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

// The placeholder needs its own font, or it shrinks to the default size once the field is focused.
- (void)setPlaceholder:(NSString *)placeholder {
  NSDictionary *attributes = @{NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.55], NSFontAttributeName: [NSFont systemFontOfSize:22]};
  self.search.placeholderAttributedString = [[NSAttributedString alloc] initWithString:placeholder attributes:attributes];
}

- (NSView *)makeSearchField {
  NSFont *font = [NSFont systemFontOfSize:22];
  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(54, 274, 444, 34)];
  field.delegate = self;
  field.bezeled = NO;
  field.bordered = NO;
  field.drawsBackground = NO;
  field.focusRingType = NSFocusRingTypeNone;
  field.usesSingleLineMode = YES;
  field.font = font;
  field.textColor = NSColor.whiteColor;
  self.search = field;
  [self setPlaceholder:self.mode == PaletteModeAdd ? @"Find or create a constellation…" : @"Search constellations…"];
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
  nameColumn.width = 300;  // with the detail column, within the 500pt the rows have
  [table addTableColumn:nameColumn];
  table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

  NSTableColumn *detailColumn = [[NSTableColumn alloc] initWithIdentifier:@"detail"];
  CenteredTextFieldCell *detailCell = [CenteredTextFieldCell new];
  detailCell.font = [NSFont systemFontOfSize:14];
  detailCell.textColor = [NSColor colorWithWhite:1 alpha:0.65];
  detailCell.alignment = NSTextAlignmentRight;
  detailColumn.dataCell = detailCell;
  detailColumn.width = 190;  // wide enough for the keys shown on the selected row in manage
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

- (BOOL)managing { return self.mode == PaletteModeManage; }

- (NSInteger)rowCount {
  return (self.managing && self.manageState == PaletteManageWindows) ? (NSInteger)self.windowRows.count : (NSInteger)self.matches.count;
}

- (void)selectRow:(NSInteger)row {
  NSInteger count = [self rowCount];
  if (!count) return;
  row = MAX(0, MIN(row, count - 1));
  [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
  [self.table scrollRowToVisible:row];
}

- (void)reloadSelecting:(NSInteger)row {
  self.confirmingDelete = NO;
  [self.table reloadData];
  [self selectRow:row];
}

// The second column of a row can change with the selection, so it is drawn again.
- (void)refreshDetails {
  NSInteger count = [self rowCount];
  if (!self.managing || !count) return;
  [self.table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)count)] columnIndexes:[NSIndexSet indexSetWithIndex:1]];
}

// The windows of the open constellation that match the query, with their position in it.
- (void)refreshWindowsForQuery:(NSString *)query {
  NSArray *windowInfo = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
  NSColor *dim = [NSColor colorWithWhite:1 alpha:0.45];
  NSMutableArray *rows = [NSMutableArray array];
  NSArray *members = self.store.groups[self.managed];
  for (NSUInteger index = 0; index < members.count; index++) {
    NSDictionary *record = members[index];
    BOOL live = WindowIsLive(record, windowInfo);
    NSString *title = [WindowDescription(record) stringByAppendingString:live ? @"" : @" (missing)"];
    if (query.length && ![title localizedCaseInsensitiveContainsString:query]) continue;

    NSImage *icon = nil;
    if (live) {
      NSImage *appIcon = [NSRunningApplication runningApplicationWithProcessIdentifier:[record[WindowKeyPID] intValue]].icon;
      icon = [appIcon copy];
      icon.size = NSMakeSize(18, 18);
    }
    [rows addObject:@{@"title": title, @"index": @(index), @"icon": icon ?: Symbol(@"macwindow", 15, dim)}];
  }
  self.windowRows = rows;
  [self reloadSelecting:0];
}

- (void)refresh {
  NSString *query = Trimmed(self.search.stringValue);
  if (self.managing && self.manageState == PaletteManageRename) {
    self.renameProblem = nil;  // typing a new name clears the last refusal
    [self reloadSelecting:0];
    return;
  }
  if (self.managing && self.manageState == PaletteManageWindows) {
    [self refreshWindowsForQuery:query];
    return;
  }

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
  [self reloadSelecting:0];
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return [self rowCount]; }

- (BOOL)isCreateRow:(NSInteger)row { return self.createName && row == self.createRow; }

- (NSString *)titleOfRow:(NSInteger)row {
  if (self.managing && self.manageState == PaletteManageWindows) return self.windowRows[(NSUInteger)row][@"title"];
  return self.matches[(NSUInteger)row];
}

// In manage, the selected row shows the keys that act on it. Other rows show their state.
- (NSString *)detailOfRow:(NSInteger)row {
  BOOL selected = self.table.selectedRow == row;
  if (self.managing) {
    switch (self.manageState) {
      case PaletteManageWindows: return selected ? @"⌘⌫ remove" : @"";
      case PaletteManageRename: return self.renameProblem ?: @"";
      case PaletteManageList:
        if (selected) return self.confirmingDelete ? @"⌘⌫ again to delete" : @"⌘R rename  ⌘⌫ delete";
        break;
    }
  }
  if ([self isCreateRow:row]) return @"Add windows";
  NSUInteger count = self.store.groups[self.matches[(NSUInteger)row]].count;
  return [NSString stringWithFormat:@"%lu %@", (unsigned long)count, count == 1 ? @"window" : @"windows"];
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  return [column.identifier isEqualToString:@"name"] ? [self titleOfRow:row] : [self detailOfRow:row];
}

// The cells are shared by every row, so the icon and the colour are set just before each row draws.
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  CenteredTextFieldCell *textCell = cell;
  if ([column.identifier isEqualToString:@"detail"]) {
    BOOL warning = self.managing && ((self.confirmingDelete && row == self.table.selectedRow) || (self.manageState == PaletteManageRename && self.renameProblem));
    textCell.textColor = warning ? NSColor.systemRedColor : [NSColor colorWithWhite:1 alpha:0.65];
    return;
  }
  if (self.managing && self.manageState == PaletteManageWindows) textCell.icon = self.windowRows[(NSUInteger)row][@"icon"];
  else textCell.icon = [self isCreateRow:row] ? self.createIcon : self.constellationIcon;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  self.confirmingDelete = NO;  // moving away cancels a delete that waits for its second press
  [self refreshDetails];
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

// Return. Manage works on the selected constellation. The other modes choose it.
- (void)confirm {
  if (self.managing) {
    switch (self.manageState) {
      case PaletteManageList: [self openSelected]; break;
      case PaletteManageWindows: break;
      case PaletteManageRename: [self commitRename]; break;
    }
    return;
  }
  NSInteger row = self.table.selectedRow;
  if (row < 0 || row >= (NSInteger)self.matches.count) return;
  self.choice = self.matches[(NSUInteger)row];
  [self dismiss];
}

#pragma mark - Manage

- (BOOL)selectedRowIsValid {
  NSInteger row = self.table.selectedRow;
  return row >= 0 && row < [self rowCount];
}

- (void)openSelected {
  if (!self.managing || self.manageState != PaletteManageList || ![self selectedRowIsValid]) return;
  self.managed = self.matches[(NSUInteger)self.table.selectedRow];
  self.manageState = PaletteManageWindows;
  self.search.stringValue = @"";
  [self setPlaceholder:@"Search windows…"];
  [self updateHeader];
  [self refresh];
}

// Back to the constellations, with the one just left selected.
- (void)returnToList {
  NSString *left = self.managed;
  self.manageState = PaletteManageList;
  self.managed = nil;
  self.renameProblem = nil;
  self.search.stringValue = @"";
  [self setPlaceholder:@"Search constellations…"];
  [self updateHeader];
  [self refresh];
  NSUInteger index = left ? [self.matches indexOfObject:left] : NSNotFound;
  if (index != NSNotFound) [self selectRow:(NSInteger)index];
}

- (void)beginRename {
  if (!self.managing || self.manageState != PaletteManageList || ![self selectedRowIsValid]) return;
  self.managed = self.matches[(NSUInteger)self.table.selectedRow];
  self.manageState = PaletteManageRename;
  self.renameProblem = nil;
  self.matches = @[self.managed];
  self.createRow = -1;
  self.search.stringValue = self.managed;
  [self updateHeader];
  [self reloadSelecting:0];
  [self.search selectText:nil];
}

- (void)commitRename {
  NSString *newName = Trimmed(self.search.stringValue);
  NSString *problem = nil;
  if (!newName.length) problem = @"Name can’t be empty";
  else if ([self.store hasGroupNamed:newName ignoring:self.managed]) problem = @"Name already in use";
  if (problem) {
    self.renameProblem = problem;
    [self reloadSelecting:0];
    return;
  }
  if (![newName isEqualToString:self.managed]) [self.store renameGroup:self.managed to:newName];
  self.managed = newName;
  [self returnToList];
}

// The first press asks, on the row itself. A second press deletes. Any other key cancels.
- (void)requestDelete {
  if (!self.managing || self.manageState != PaletteManageList || ![self selectedRowIsValid]) return;
  if (!self.confirmingDelete) {
    self.confirmingDelete = YES;
    [self refreshDetails];
    return;
  }
  NSInteger row = self.table.selectedRow;
  [self.store deleteGroup:self.matches[(NSUInteger)row]];
  [self refresh];
  if (![self rowCount]) { [self dismiss]; return; }
  [self selectRow:row];
}

- (void)removeSelectedWindow {
  if (!self.managing || self.manageState != PaletteManageWindows || ![self selectedRowIsValid]) return;
  NSInteger row = self.table.selectedRow;
  NSUInteger index = [self.windowRows[(NSUInteger)row][@"index"] unsignedIntegerValue];
  [self.store removeWindowAtIndex:index fromGroup:self.managed];
  [self refresh];
  [self selectRow:row];
}

- (BOOL)handleKeyEquivalent:(NSEvent *)event {
  if (!self.managing || event.type != NSEventTypeKeyDown) return NO;
  NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift);
  if (flags != NSEventModifierFlagCommand) return NO;

  if (event.keyCode == kVK_ANSI_R && self.manageState == PaletteManageList) { [self beginRename]; return YES; }
  if (event.keyCode == kVK_Delete) {
    if (self.manageState == PaletteManageList) { [self requestDelete]; return YES; }
    if (self.manageState == PaletteManageWindows) { [self removeSelectedWindow]; return YES; }
  }
  return NO;
}

#pragma mark - Keyboard

- (void)controlTextDidChange:(NSNotification *)notification { [self refresh]; }

- (void)moveSelectionBy:(NSInteger)delta {
  if (![self rowCount]) return;
  [self selectRow:self.table.selectedRow + delta];
}

// Escape goes back one step: out of a rename or a constellation, out of a pending delete,
// and only then closes the palette.
- (void)cancel {
  if (self.managing && self.manageState != PaletteManageList) { [self returnToList]; return; }
  if (self.confirmingDelete) {
    self.confirmingDelete = NO;
    [self refreshDetails];
    return;
  }
  [self dismiss];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
  if (command == @selector(insertNewline:)) { [self confirm]; return YES; }
  if (command == @selector(cancelOperation:)) { [self cancel]; return YES; }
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
