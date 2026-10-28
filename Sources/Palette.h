#import <AppKit/AppKit.h>
#import "GroupStore.h"
#import "PaletteMode.h"

// The pages of the manage palette. Every other mode only shows the list.
typedef NS_ENUM(NSInteger, PaletteManageState) {
  PaletteManageList,     // the constellations
  PaletteManageWindows,  // the windows of one constellation
  PaletteManageRename,   // the field holds a new name for one constellation
};

// The type-to-filter group picker: a floating, translucent, non-activating panel.
@interface GroupPalette : NSWindowController <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate>

@property (readonly) NSTextField *search;
@property (readonly) NSTableView *table;
@property (readonly) NSArray<NSString *> *matches;  // constellations shown, in order
@property (readonly) NSString *choice;               // set once the user confirms
@property (readonly) NSInteger createRow;            // row of the "Create …" entry, or -1
@property (readonly) BOOL closing;

// In PaletteModeAdd, a name that matches no group is offered as a new one, and
// `suggestion` is offered while the search field is empty.
- (instancetype)initWithStore:(GroupStore *)store mode:(PaletteMode)mode suggestion:(NSString *)suggestion;

- (void)refresh;  // recompute the rows from the search field
- (void)dismiss;

// Manage mode. It changes the store itself, and saves each change at once.
@property (readonly) PaletteManageState manageState;
@property (readonly) NSString *managed;         // the constellation whose windows or name is open
@property (readonly) BOOL confirmingDelete;     // the selected constellation waits for a second delete
@property (readonly) NSString *renameProblem;   // why the new name was refused, or nil

- (NSString *)titleOfRow:(NSInteger)row;   // what the row's first column shows
- (NSString *)detailOfRow:(NSInteger)row;  // what the row's second column shows
- (NSInteger)rowCount;

- (void)openSelected;          // Return on a constellation: show its windows
- (void)beginRename;           // ⌘R on a constellation
- (void)requestDelete;         // ⌘⌫ on a constellation: asks, then deletes on the second press
- (void)removeSelectedWindow;  // ⌘⌫ on a window
- (BOOL)handleKeyEquivalent:(NSEvent *)event;  // ⌘R and ⌘⌫; returns whether it handled the key

@end

// Shows the palette and blocks until it closes. Returns the chosen name, or nil. Manage mode
// returns nil: it makes its changes in the store.
NSString *PickGroup(GroupStore *store, PaletteMode mode, NSString *suggestion);
