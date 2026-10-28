#import <AppKit/AppKit.h>

// The four things the user can do, from the menu or a hotkey.

void ActionAddFocusedWindow(void);
void ActionSummonGroup(void);
void ActionUpdateLayout(void);
void ActionManageGroups(void);

// Remember the last app that was not Constellations, so "add focused window"
// still works when the menu bar steals focus.
void ActionsNoteExternalApp(pid_t pid);

// Set by the app delegate to show a short message in the menu bar.
extern void (^ActionsShowConfirmation)(NSString *message);

void ActionsShowAlert(NSString *title, NSString *message);

// Runs an alert that answers to the keyboard: Return presses the first button, and
// Escape the second, or the only one.
NSModalResponse ActionsRunAlert(NSAlert *alert);
