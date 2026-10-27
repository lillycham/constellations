// Keypress overlay for the demo recording.
// Reads one caption per line from stdin and shows it at the bottom of the main
// display. An empty line hides the caption. Needs no extra permissions: the
// demo script tells it what to show, so it never reads real key events.

#import <AppKit/AppKit.h>

static const NSTimeInterval kLinger = 1.4;

@interface Overlay : NSObject
@property(strong) NSPanel *panel;
@property(strong) NSTextField *label;
@property(assign) NSUInteger generation;
@property(assign) NSRect area; // where captions may appear, in AppKit screen coordinates
- (void)show:(NSString *)text;
@end

@implementation Overlay

- (instancetype)init {
  if ((self = [super init])) {
    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont monospacedSystemFontOfSize:30 weight:NSFontWeightMedium];
    _label.textColor = NSColor.whiteColor;
    _label.alignment = NSTextAlignmentCenter;

    NSVisualEffectView *background = [NSVisualEffectView new];
    background.material = NSVisualEffectMaterialHUDWindow;
    background.state = NSVisualEffectStateActive;
    background.wantsLayer = YES;
    background.layer.cornerRadius = 16;
    background.layer.masksToBounds = YES;
    [background addSubview:_label];

    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 100, 64)
                                        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    _panel.contentView = background;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.opaque = NO;
    _panel.hasShadow = NO;
    _panel.ignoresMouseEvents = YES;
    _panel.level = NSScreenSaverWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary;
    _panel.alphaValue = 0;
  }
  return self;
}

- (void)show:(NSString *)text {
  NSUInteger generation = ++self.generation;
  if (text.length == 0) {
    [self fadeOutIfCurrent:generation];
    return;
  }
  self.label.stringValue = text;
  [self.label sizeToFit];
  NSSize size = NSMakeSize(self.label.frame.size.width + 56, 64);
  NSRect frame = NSMakeRect(NSMidX(self.area) - size.width / 2, NSMinY(self.area) + 28, size.width, size.height);
  [self.panel setFrame:frame display:YES];
  self.label.frame = NSMakeRect(28, (size.height - self.label.frame.size.height) / 2,
                                self.label.frame.size.width, self.label.frame.size.height);
  [self.panel orderFrontRegardless];
  self.panel.alphaValue = 1;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLinger * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self fadeOutIfCurrent:generation];
  });
}

- (void)fadeOutIfCurrent:(NSUInteger)generation {
  if (generation != self.generation) return;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.25;
    self.panel.animator.alphaValue = 0;
  }];
}

@end

// The recording region comes in as "x,y,w,h" with the origin at the top left,
// like screencapture -R. Captions go along the bottom edge of that region.
static NSRect AreaFromRegion(const char *region) {
  NSRect screen = NSScreen.screens.firstObject.frame;
  double x = 0, y = 0, w = screen.size.width, h = screen.size.height;
  if (region) sscanf(region, "%lf,%lf,%lf,%lf", &x, &y, &w, &h);
  return NSMakeRect(x, screen.size.height - (y + h), w, h);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    NSApplication *app = [NSApplication sharedApplication];
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    Overlay *overlay = [Overlay new];
    overlay.area = AreaFromRegion(argc > 1 ? argv[1] : NULL);

    NSFileHandle *input = NSFileHandle.fileHandleWithStandardInput;
    __block NSMutableString *pending = [NSMutableString string];
    input.readabilityHandler = ^(NSFileHandle *handle) {
      NSData *data = handle.availableData;
      if (data.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
        return;
      }
      [pending appendString:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""];
      NSRange newline;
      while ((newline = [pending rangeOfString:@"\n"]).location != NSNotFound) {
        NSString *line = [pending substringToIndex:newline.location];
        [pending deleteCharactersInRange:NSMakeRange(0, newline.location + 1)];
        dispatch_async(dispatch_get_main_queue(), ^{ [overlay show:line]; });
      }
    };
    [app run];
  }
  return 0;
}
