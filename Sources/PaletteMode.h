#import <AppKit/AppKit.h>

// Which action opened the palette. The header shows it, so it is clear at a glance.
// These are also the actions that have a keyboard shortcut.
typedef NS_ENUM(NSInteger, PaletteMode) {
  PaletteModeAdd,           // add the focused window; a new name can be created
  PaletteModeRecall,        // summon a constellation
  PaletteModeUpdateLayout,  // save the current layout of a constellation
  PaletteModeManage,        // inspect, rename or delete a constellation
  PaletteModeShortcuts,     // not a palette: opens the Keyboard Shortcuts window, and has a shortcut like the rest
};

// The action's name, as the menu and the settings show it: "Recall constellation".
NSString *PaletteModeName(PaletteMode mode);

// The action's icon in one colour: the ✦ for recall, an SF Symbol for the rest.
NSImage *PaletteModeIcon(PaletteMode mode, CGFloat size, NSColor *colour);
