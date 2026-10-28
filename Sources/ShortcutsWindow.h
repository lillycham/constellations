#import <AppKit/AppKit.h>
#import "PaletteMode.h"

// The Keyboard Shortcuts window: one row for each action. Click a shortcut, press the
// new keys, and it is saved and registered. Escape cancels, Delete clears.
@interface ShortcutsWindowController : NSWindowController <NSWindowDelegate>

+ (instancetype)shared;
- (instancetype)init;
- (void)show;  // brings the window to the front

// What each row shows. The self-test reads these.
- (NSButton *)pillForMode:(PaletteMode)mode;
- (NSString *)noteForMode:(PaletteMode)mode;
- (BOOL)isRecording;
@property (readonly) NSInteger selectedIndex;  // the selected row, or the row count for Reset to defaults
// The keys that work without the mouse (see the .m). Returns whether the key was used.
- (BOOL)handleNavigationKey:(NSEvent *)event;

@end
