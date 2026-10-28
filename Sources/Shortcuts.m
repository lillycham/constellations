#import "Shortcuts.h"
#import <Carbon/Carbon.h>
#import "Actions.h"
#import "ShortcutsWindow.h"

NSNotificationName const ShortcutsDidChangeNotification = @"ShortcutsDidChange";

static NSString * const StorageKey = @"ConstellationsShortcutsV1";
static const UInt32 HotkeySignature = 'Cnst';
// Carbon hotkeys fire only for a key with one of these. Shift alone would block typing.
static const UInt32 PrimaryModifiers = controlKey | optionKey | cmdKey;

static const PaletteMode AllModes[] = {PaletteModeAdd, PaletteModeRecall, PaletteModeUpdateLayout, PaletteModeManage, PaletteModeShortcuts};
static const size_t ModeCount = sizeof(AllModes) / sizeof(AllModes[0]);

// The key of each action in the saved dictionary.
static NSString *StorageName(PaletteMode mode) {
  switch (mode) {
    case PaletteModeAdd: return @"add";
    case PaletteModeRecall: return @"recall";
    case PaletteModeUpdateLayout: return @"layout";
    case PaletteModeManage: return @"manage";
    case PaletteModeShortcuts: return @"shortcuts";
  }
}

#pragma mark - Key labels

UInt32 ShortcutModifiersFromFlags(NSEventModifierFlags flags) {
  UInt32 modifiers = 0;
  if (flags & NSEventModifierFlagControl) modifiers |= controlKey;
  if (flags & NSEventModifierFlagOption) modifiers |= optionKey;
  if (flags & NSEventModifierFlagShift) modifiers |= shiftKey;
  if (flags & NSEventModifierFlagCommand) modifiers |= cmdKey;
  return modifiers;
}

NSString *ShortcutKeyLabel(UInt32 keyCode, NSString *characters) {
  static NSDictionary<NSNumber *, NSString *> *named;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    named = @{
      @(kVK_Return): @"↩", @(kVK_Tab): @"⇥", @(kVK_Space): @"Space", @(kVK_Delete): @"⌫",
      @(kVK_ForwardDelete): @"⌦", @(kVK_Escape): @"⎋", @(kVK_Home): @"↖", @(kVK_End): @"↘",
      @(kVK_PageUp): @"⇞", @(kVK_PageDown): @"⇟",
      @(kVK_LeftArrow): @"←", @(kVK_RightArrow): @"→", @(kVK_DownArrow): @"↓", @(kVK_UpArrow): @"↑",
      @(kVK_F1): @"F1", @(kVK_F2): @"F2", @(kVK_F3): @"F3", @(kVK_F4): @"F4", @(kVK_F5): @"F5",
      @(kVK_F6): @"F6", @(kVK_F7): @"F7", @(kVK_F8): @"F8", @(kVK_F9): @"F9", @(kVK_F10): @"F10",
      @(kVK_F11): @"F11", @(kVK_F12): @"F12", @(kVK_F13): @"F13", @(kVK_F14): @"F14", @(kVK_F15): @"F15",
      @(kVK_F16): @"F16", @(kVK_F17): @"F17", @(kVK_F18): @"F18", @(kVK_F19): @"F19", @(kVK_F20): @"F20",
    };
  });
  NSString *label = named[@(keyCode)];
  if (label) return label;
  NSString *upper = characters.uppercaseString;
  return upper.length ? upper : [NSString stringWithFormat:@"Key %u", (unsigned)keyCode];
}

#pragma mark - Binding

@implementation ShortcutBinding

- (instancetype)initWithKeyCode:(UInt32)keyCode modifiers:(UInt32)modifiers keyLabel:(NSString *)keyLabel {
  if ((self = [super init])) {
    _keyCode = keyCode;
    _modifiers = modifiers;
    _keyLabel = [keyLabel copy];
  }
  return self;
}

+ (instancetype)bindingForEvent:(NSEvent *)event {
  if (event.type != NSEventTypeKeyDown) return nil;
  return [[self alloc] initWithKeyCode:event.keyCode
                             modifiers:ShortcutModifiersFromFlags(event.modifierFlags)
                              keyLabel:ShortcutKeyLabel(event.keyCode, event.charactersIgnoringModifiers)];
}

- (NSString *)display {
  NSMutableString *text = [NSMutableString string];
  if (self.modifiers & controlKey) [text appendString:@"⌃"];
  if (self.modifiers & optionKey) [text appendString:@"⌥"];
  if (self.modifiers & shiftKey) [text appendString:@"⇧"];
  if (self.modifiers & cmdKey) [text appendString:@"⌘"];
  [text appendString:self.keyLabel];
  return text;
}

- (BOOL)isEqualToBinding:(ShortcutBinding *)other {
  return other && self.keyCode == other.keyCode && self.modifiers == other.modifiers;
}

@end

#pragma mark - Store

static ShortcutBinding *DefaultBinding(PaletteMode mode) {
  UInt32 modifiers = controlKey | optionKey | cmdKey;
  switch (mode) {
    case PaletteModeAdd: return [[ShortcutBinding alloc] initWithKeyCode:kVK_ANSI_G modifiers:modifiers keyLabel:@"G"];
    case PaletteModeRecall: return [[ShortcutBinding alloc] initWithKeyCode:kVK_ANSI_P modifiers:modifiers keyLabel:@"P"];
    case PaletteModeUpdateLayout: return [[ShortcutBinding alloc] initWithKeyCode:kVK_ANSI_L modifiers:modifiers keyLabel:@"L"];
    case PaletteModeManage:
    case PaletteModeShortcuts: return nil;
  }
}

static OSStatus HandleHotkey(EventHandlerCallRef next, EventRef event, void *context);

@interface Shortcuts ()
@property NSUserDefaults *defaults;
@property NSMutableDictionary<NSNumber *, ShortcutBinding *> *bindings;  // an unbound action has no entry
@property NSMutableDictionary<NSNumber *, NSValue *> *refs;               // EventHotKeyRef of each registered action
@property NSMutableDictionary<NSNumber *, NSNumber *> *statuses;
@property BOOL registered;
@property BOOL suspended;
- (void)perform:(PaletteMode)mode;
@end

@implementation Shortcuts

static Shortcuts *sharedShortcuts;

+ (Shortcuts *)shared {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    if (!sharedShortcuts) sharedShortcuts = [[Shortcuts alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
  });
  return sharedShortcuts;
}

+ (void)setShared:(Shortcuts *)shortcuts { sharedShortcuts = shortcuts; }

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
  if ((self = [super init])) {
    _defaults = defaults;
    _refs = [NSMutableDictionary dictionary];
    _statuses = [NSMutableDictionary dictionary];
    [self load];
  }
  return self;
}

#pragma mark Saving

- (void)load {
  NSDictionary *stored = [self.defaults dictionaryForKey:StorageKey];
  self.bindings = [NSMutableDictionary dictionary];
  for (size_t i = 0; i < ModeCount; i++) {
    PaletteMode mode = AllModes[i];
    NSDictionary *entry = stored[StorageName(mode)];
    ShortcutBinding *binding;
    if (![entry isKindOfClass:NSDictionary.class]) {
      binding = DefaultBinding(mode);
    } else if ([entry[@"unbound"] boolValue]) {
      binding = nil;
    } else if ([entry[@"key"] isKindOfClass:NSNumber.class] && [entry[@"mods"] isKindOfClass:NSNumber.class] && [entry[@"label"] isKindOfClass:NSString.class]) {
      binding = [[ShortcutBinding alloc] initWithKeyCode:[entry[@"key"] unsignedIntValue] modifiers:[entry[@"mods"] unsignedIntValue] keyLabel:entry[@"label"]];
    } else {
      binding = DefaultBinding(mode);
    }
    if (binding) self.bindings[@(mode)] = binding;
  }
}

- (void)save {
  NSMutableDictionary *stored = [NSMutableDictionary dictionary];
  for (size_t i = 0; i < ModeCount; i++) {
    PaletteMode mode = AllModes[i];
    ShortcutBinding *binding = self.bindings[@(mode)];
    stored[StorageName(mode)] = binding
      ? @{@"key": @(binding.keyCode), @"mods": @(binding.modifiers), @"label": binding.keyLabel}
      : @{@"unbound": @YES};
  }
  [self.defaults setObject:stored forKey:StorageKey];
}

#pragma mark Reading and changing

- (ShortcutBinding *)bindingForMode:(PaletteMode)mode { return self.bindings[@(mode)]; }

- (ShortcutStatus)statusForMode:(PaletteMode)mode {
  if (![self bindingForMode:mode]) return ShortcutUnbound;
  NSNumber *status = self.statuses[@(mode)];
  return status ? (ShortcutStatus)status.integerValue : ShortcutActive;
}

- (NSString *)problemWithBinding:(ShortcutBinding *)binding forMode:(PaletteMode)mode {
  if (!(binding.modifiers & PrimaryModifiers)) return @"Use at least one of ⌃, ⌥ or ⌘.";
  for (size_t i = 0; i < ModeCount; i++) {
    PaletteMode other = AllModes[i];
    if (other != mode && [[self bindingForMode:other] isEqualToBinding:binding]) {
      return [NSString stringWithFormat:@"Already used by “%@”.", PaletteModeName(other)];
    }
  }
  return nil;
}

- (NSString *)setBinding:(ShortcutBinding *)binding forMode:(PaletteMode)mode {
  if (binding) {
    NSString *problem = [self problemWithBinding:binding forMode:mode];
    if (problem) return problem;
    self.bindings[@(mode)] = binding;
  } else {
    [self.bindings removeObjectForKey:@(mode)];
  }
  [self save];
  [self changed];
  return nil;
}

- (void)resetToDefaults {
  [self.defaults removeObjectForKey:StorageKey];
  [self load];
  [self changed];
}

// Registers the new bindings if hotkeys are on, and tells observers.
- (void)changed {
  if (self.registered) [self registerAll];
  else [NSNotificationCenter.defaultCenter postNotificationName:ShortcutsDidChangeNotification object:self];
}

#pragma mark Registering

- (void)unregisterAll {
  for (NSValue *ref in self.refs.allValues) UnregisterEventHotKey(ref.pointerValue);
  [self.refs removeAllObjects];
}

- (BOOL)registerAll {
  static dispatch_once_t installed;
  dispatch_once(&installed, ^{
    EventTypeSpec spec = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(&HandleHotkey, 1, &spec, NULL, NULL);
  });
  self.registered = YES;
  if (self.suspended) return YES;  // `resume` registers them

  [self unregisterAll];
  [self.statuses removeAllObjects];
  BOOL all = YES;
  for (size_t i = 0; i < ModeCount; i++) {
    PaletteMode mode = AllModes[i];
    ShortcutBinding *binding = [self bindingForMode:mode];
    if (!binding) continue;
    EventHotKeyRef ref = NULL;
    EventHotKeyID identifier = {HotkeySignature, (UInt32)mode + 1};
    OSStatus result = RegisterEventHotKey(binding.keyCode, binding.modifiers, identifier, GetApplicationEventTarget(), 0, &ref);
    if (result == noErr) {
      self.refs[@(mode)] = [NSValue valueWithPointer:ref];
    } else {
      self.statuses[@(mode)] = @(ShortcutInUse);
      all = NO;
    }
  }
  [NSNotificationCenter.defaultCenter postNotificationName:ShortcutsDidChangeNotification object:self];
  return all;
}

- (NSArray<NSString *> *)namesOfShortcutsInUse {
  NSMutableArray *names = [NSMutableArray array];
  for (size_t i = 0; i < ModeCount; i++) {
    if ([self statusForMode:AllModes[i]] == ShortcutInUse) [names addObject:PaletteModeName(AllModes[i])];
  }
  return names;
}

- (void)suspend {
  self.suspended = YES;
  [self unregisterAll];
}

- (void)resume {
  self.suspended = NO;
  if (self.registered) [self registerAll];
}

#pragma mark Running

- (void)perform:(PaletteMode)mode {
  switch (mode) {
    case PaletteModeAdd: ActionAddFocusedWindow(); break;
    case PaletteModeRecall: ActionSummonGroup(); break;
    case PaletteModeUpdateLayout: ActionUpdateLayout(); break;
    case PaletteModeManage: ActionManageGroups(); break;
    case PaletteModeShortcuts: [ShortcutsWindowController.shared show]; break;
  }
}

@end

static OSStatus HandleHotkey(EventHandlerCallRef next, EventRef event, void *context) {
  EventHotKeyID key;
  if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr) return noErr;
  if (key.signature != HotkeySignature || key.id < 1 || key.id > ModeCount) return noErr;
  [Shortcuts.shared perform:(PaletteMode)(key.id - 1)];
  return noErr;
}
