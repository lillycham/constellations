#import <Foundation/Foundation.h>

// The saved groups. A group is a name plus an ordered list of window records
// (see Windows.h). `recent` lists group names, most recently summoned first.
@interface GroupStore : NSObject

@property NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *groups;
@property NSMutableArray<NSString *> *recent;

+ (instancetype)shared;

- (void)load;
- (void)save;
- (void)markRecent:(NSString *)name;
- (void)renameGroup:(NSString *)name to:(NSString *)newName;
- (void)deleteGroup:(NSString *)name;
- (BOOL)hasGroupNamed:(NSString *)name ignoring:(NSString *)ignored;

@end
