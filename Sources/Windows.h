#import <AppKit/AppKit.h>

// A window record is a plist-friendly dictionary, saved in the user defaults.
// Do not rename these keys: records saved by older builds use them.
extern NSString * const WindowKeyID;      // CGWindowID
extern NSString * const WindowKeyPID;
extern NSString * const WindowKeyApp;     // localized app name
extern NSString * const WindowKeyBundle;
extern NSString * const WindowKeyLaunch;  // process start time, seconds since 1970
extern NSString * const WindowKeyTitle;
extern NSString * const WindowKeyLayout;  // optional: x, y, w, h as fractions of a display

// Looks up the private function that maps an AX window to a CGWindowID.
BOOL WindowsAvailable(void);

// The focused window of the process, as a new record. Nil if it has none, and
// then `failure` (if given) says which step failed.
NSDictionary *WindowFocusedRecord(pid_t pid, NSString **failure);

// Is the record's process still the one that owned the window when it was saved?
BOOL WindowIsSameProcess(NSDictionary *record);

// Is the record's window still known to the window server?
// `windowInfo` comes from CGWindowListCopyWindowInfo.
BOOL WindowIsLive(NSDictionary *record, NSArray *windowInfo);

// Looks for exactly one live window with the record's bundle ID and title.
// Returns a record for it (keeping any saved layout), or nil if there is not
// exactly one candidate. `members` are the other records of the same group.
NSDictionary *WindowUniqueReplacement(NSDictionary *record, NSArray *members);

// Reads the window's frame as fractions of the display that holds its centre.
NSDictionary *WindowCaptureLayout(NSDictionary *record);

// Applies the saved layout, if any, relative to the display. Returns nil on
// success (or when there is nothing to apply), otherwise the reason it failed.
NSString *WindowApplyLayout(NSDictionary *record, CGDirectDisplayID display);

// Activates the window's app and raises the window.
void WindowRaise(NSDictionary *record);

// Experimental path: bound AX messaging where the API permits it and return
// an error instead of silently ignoring failed lookup or raise requests.
NSString *WindowRaiseChecked(NSDictionary *record, NSTimeInterval timeout);
BOOL WindowIsFocused(NSDictionary *record, NSTimeInterval timeout);

// "Safari — Page title", for messages.
NSString *WindowDescription(NSDictionary *record);
