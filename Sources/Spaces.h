#import <Foundation/Foundation.h>

// Private SkyLight calls for Spaces. See probe.m for the experiment behind them.

// Loads the private symbols. Returns NO if any is missing on this macOS.
BOOL SpacesAvailable(void);

// The id of the Space showing on the main display, or nil if it cannot be found.
NSNumber *SpacesCurrent(void);

// The ids of the Spaces that contain the window.
NSArray<NSNumber *> *SpacesContainingWindow(NSNumber *windowID);

// Moves the window to the Space and waits up to two seconds for the move to show.
// The move itself is asynchronous, so success is judged from observed membership.
BOOL SpacesMoveWindow(NSNumber *windowID, NSNumber *space);
