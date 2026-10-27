#import <AppKit/AppKit.h>
#import "GroupStore.h"

// Which action opened the palette. The header shows it, so it is clear at a glance.
typedef NS_ENUM(NSInteger, PaletteMode) {
  PaletteModeAdd,           // add the focused window; a new name can be created
  PaletteModeRecall,        // summon a constellation
  PaletteModeUpdateLayout,  // save the current layout of a constellation
  PaletteModeManage,        // inspect, rename or delete a constellation
};

// The type-to-filter group picker: a floating, translucent, non-activating panel.
@interface GroupPalette : NSWindowController <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate>

@property (readonly) NSTextField *search;
@property (readonly) NSTableView *table;
@property (readonly) NSArray<NSString *> *matches;  // rows shown, in order
@property (readonly) NSString *choice;               // set once the user confirms
@property (readonly) NSInteger createRow;            // row of the "Create …" entry, or -1
@property (readonly) BOOL closing;

// In PaletteModeAdd, a name that matches no group is offered as a new one, and
// `suggestion` is offered while the search field is empty.
- (instancetype)initWithStore:(GroupStore *)store mode:(PaletteMode)mode suggestion:(NSString *)suggestion;

- (void)refresh;  // recompute `matches` from the search field
- (void)dismiss;

@end

// Shows the palette and blocks until it closes. Returns the chosen name, or nil.
NSString *PickGroup(GroupStore *store, PaletteMode mode, NSString *suggestion);
