#import <AppKit/AppKit.h>
#import "PaletteMode.h"

// Posted after any binding changes, and after the hotkeys are registered again.
extern NSNotificationName const ShortcutsDidChangeNotification;

// One global keyboard shortcut: a key and its modifiers.
@interface ShortcutBinding : NSObject
@property (readonly) UInt32 keyCode;
@property (readonly) UInt32 modifiers;    // Carbon modifier bits: controlKey, optionKey, shiftKey, cmdKey
@property (readonly) NSString *keyLabel;  // "G", "Space", "↩"
- (instancetype)initWithKeyCode:(UInt32)keyCode modifiers:(UInt32)modifiers keyLabel:(NSString *)keyLabel;
// The binding for a key press. Nil if the event is not a key press.
+ (instancetype)bindingForEvent:(NSEvent *)event;
- (NSString *)display;  // "⌃⌥⌘G"
- (BOOL)isEqualToBinding:(ShortcutBinding *)other;
@end

UInt32 ShortcutModifiersFromFlags(NSEventModifierFlags flags);
NSString *ShortcutKeyLabel(UInt32 keyCode, NSString *characters);

typedef NS_ENUM(NSInteger, ShortcutStatus) {
  ShortcutUnbound,  // the action has no shortcut
  ShortcutActive,   // registered
  ShortcutInUse,    // macOS or another app already holds this shortcut
};

// The shortcuts of the four actions. Saved in the user defaults. An action with no
// saved entry has its default, and an action the user cleared stays unbound.
@interface Shortcuts : NSObject

@property (class, readonly) Shortcuts *shared;
// Replaces the shared instance, so a self-test can use its own defaults.
+ (void)setShared:(Shortcuts *)shortcuts;

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;

- (ShortcutBinding *)bindingForMode:(PaletteMode)mode;  // nil when unbound
- (ShortcutStatus)statusForMode:(PaletteMode)mode;

// Why the binding cannot be used, or nil if it can. A shortcut needs at least one of
// Control, Option and Command, and two actions cannot share one.
- (NSString *)problemWithBinding:(ShortcutBinding *)binding forMode:(PaletteMode)mode;

// Saves the binding and registers it. A nil binding clears the shortcut. Returns the
// problem and changes nothing if the binding cannot be used.
- (NSString *)setBinding:(ShortcutBinding *)binding forMode:(PaletteMode)mode;
- (void)resetToDefaults;

// Registers every binding as a global hotkey and runs the action when it is pressed.
// Returns whether every bound action registered.
- (BOOL)registerAll;
// The names of the actions whose shortcut could not be registered.
- (NSArray<NSString *> *)namesOfShortcutsInUse;

// While the user records a new shortcut, the hotkeys must not fire. `suspend` removes
// them and `resume` puts them back.
- (void)suspend;
- (void)resume;

@end
