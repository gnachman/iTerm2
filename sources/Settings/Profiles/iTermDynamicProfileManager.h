//
//  iTermDynamicProfileManager.h
//  iTerm2
//
//  Created by George Nachman on 12/30/15.
//
//

#import <Foundation/Foundation.h>
#import "ProfileModel.h"

typedef NS_ENUM(NSUInteger, iTermDynamicProfileFileType) {
    kDynamicProfileFileTypeJSON,
    kDynamicProfileFileTypePropertyList,
};

// Returns a copy of `object` without any NSNull, at any depth: a dictionary loses each key whose
// value is NSNull and an array each NSNull element, and their dictionaries and arrays are copied
// the same way. Returns nil when `object` is itself NSNull, and any other object unchanged. Used
// on profiles read from JSON, where null means a value is absent and user defaults can't store it.
FOUNDATION_EXTERN id iTermDynamicProfileByRemovingNulls(id object);

@interface iTermDynamicProfileManager : NSObject

+ (instancetype)sharedInstance;

// Reads profiles from a dyamic profiles file.
- (NSArray<Profile *> *)profilesInFile:(NSString *)filename
                              fileType:(iTermDynamicProfileFileType *)fileType;

// Returns a JSON/Plist root element for a dynamic profiles file that contains `profiles`.
- (NSDictionary *)dictionaryForProfiles:(NSArray<Profile *> *)profiles;

// Load the profiles from |filename| and add valid profiles into |profiles|.
// Add their guids to |guids|.
- (BOOL)loadDynamicProfilesFromFile:(NSString *)filename
                          intoArray:(NSMutableArray *)profiles
                              guids:(NSMutableSet *)guids;

// Like -loadDynamicProfilesFromFile:intoArray:guids:, but if the file's profiles can't be used,
// notes in the log that they are being ignored.
- (void)loadDynamicProfilesFromFileLoggingFailure:(NSString *)filename
                                        intoArray:(NSMutableArray *)profiles
                                            guids:(NSMutableSet *)guids;

// Immediately examine the dynamic profiles files to see if they've changed and update the model
// if needed.
- (void)reloadDynamicProfiles;

// Runs `block`, which examines every dynamic profiles file, as one reload. A reload's errors
// replace those of an earlier reload whose alert has not been shown yet, since it found the same
// problems again. Exposed for tests.
- (void)performReloadPass:(void (^)(void))block;
- (void)revealProfileWithGUID:(NSString *)guid;
- (NSArray *)profilesByRemovingDynamicProfiles:(NSArray *)source;
// Changes only the profile's file. The model changes at the next reload. Returns NO if the file
// couldn't be written or doesn't have the profile.
- (BOOL)markProfileRewritableWithGuid:(NSString *)guid;

// Don't try to rewrite changes inside closure.
- (void)performAtomically:(void (^)(void))closure;

@end
