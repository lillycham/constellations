#import "GroupStore.h"

static NSString * const StorageKey = @"ConstellationsGroupsV1";

@interface GroupStore ()
@property NSUserDefaults *defaults;
@end

@implementation GroupStore

+ (instancetype)shared {
  static GroupStore *store;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ store = [GroupStore new]; });
  return store;
}

- (instancetype)init { return [self initWithDefaults:NSUserDefaults.standardUserDefaults]; }

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
  self = [super init];
  if (!self) return nil;
  _defaults = defaults;
  _groups = [NSMutableDictionary dictionary];
  _recent = [NSMutableArray array];
  return self;
}

- (void)load {
  NSDictionary *stored = [self.defaults dictionaryForKey:StorageKey];
  self.groups = [NSMutableDictionary dictionary];
  self.recent = [NSMutableArray array];

  NSDictionary *savedGroups = stored[@"groups"];
  if ([savedGroups isKindOfClass:NSDictionary.class]) {
    for (NSString *name in savedGroups) {
      NSArray *members = savedGroups[name];
      if ([name isKindOfClass:NSString.class] && [members isKindOfClass:NSArray.class]) {
        self.groups[name] = [members mutableCopy];
      }
    }
  }

  NSArray *savedRecent = stored[@"recent"];
  if ([savedRecent isKindOfClass:NSArray.class]) {
    for (id name in savedRecent) {
      BOOL usable = [name isKindOfClass:NSString.class] && self.groups[name] && ![self.recent containsObject:name];
      if (usable) [self.recent addObject:name];
    }
  }

  // A group missing from the recent list still has to be listed.
  for (NSString *name in self.groups) {
    if (![self.recent containsObject:name]) [self.recent addObject:name];
  }
}

- (void)save {
  [self.defaults setObject:@{@"groups": self.groups, @"recent": self.recent} forKey:StorageKey];
}

- (void)markRecent:(NSString *)name {
  [self.recent removeObject:name];
  [self.recent insertObject:name atIndex:0];
}

- (void)renameGroup:(NSString *)name to:(NSString *)newName {
  NSMutableArray *members = self.groups[name];
  [self.groups removeObjectForKey:name];
  self.groups[newName] = members;
  NSUInteger index = [self.recent indexOfObject:name];
  if (index != NSNotFound) self.recent[index] = newName;
  [self save];
}

- (void)deleteGroup:(NSString *)name {
  [self.groups removeObjectForKey:name];
  [self.recent removeObject:name];
  [self save];
}

- (void)removeWindowAtIndex:(NSUInteger)index fromGroup:(NSString *)name {
  NSMutableArray *members = self.groups[name];
  if (index >= members.count) return;
  [members removeObjectAtIndex:index];
  [self save];
}

- (BOOL)hasGroupNamed:(NSString *)candidate ignoring:(NSString *)ignored {
  for (NSString *name in self.groups) {
    if (ignored && [name isEqual:ignored]) continue;
    if ([name caseInsensitiveCompare:candidate ?: @""] == NSOrderedSame) return YES;
  }
  return NO;
}

@end
