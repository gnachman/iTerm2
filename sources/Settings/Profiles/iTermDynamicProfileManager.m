//
//  iTermDynamicProfileManager.m
//  iTerm2
//
//  Created by George Nachman on 12/30/15.
//
//

#import "iTermDynamicProfileManager.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermColorPresets.h"
#import "iTermMigrationHelper.h"
#import "iTermProfileModelJournal.h"
#import "iTermProfilePreferences.h"
#import "iTermScriptConsole.h"
#import "iTermScriptHistory.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSDictionary+Profile.h"
#import "NSFileManager+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSMutableDictionary+Profile.h"
#import "NSWorkspace+iTerm.h"
#import "ProfileModel.h"
#import "SCEvents.h"

@interface iTermAlertAccessoryButtonUnfucker: NSView
- (instancetype)initWithButton:(NSButton *)button;
@end

@interface iTermDynamicProfileManager () <SCEventListenerProtocol>
@end

@interface iTermFilesAndFolders: NSObject
@property (nonatomic, readonly) NSSet<NSString *> *files;
@property (nonatomic, readonly) NSSet<NSString *> *folders;
@end

@implementation iTermFilesAndFolders

- (instancetype)initWithFiles:(NSSet<NSString *> *)files
                      folders:(NSSet<NSString *> *)folders {
    self = [super init];
    if (self) {
        _files = files.copy;
        _folders = folders.copy;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p files=%@ folders=%@>",
            NSStringFromClass(self.class),
            self,
            [_files.allObjects componentsJoinedByString:@", "],
            [_folders.allObjects componentsJoinedByString:@", "]];
}

- (BOOL)isEqual:(id)other {
    iTermFilesAndFolders *obj = [iTermFilesAndFolders castFrom:other];
    return [obj.files isEqual:self.files] && [obj.folders isEqual:self.folders];
}

@end

@implementation iTermDynamicProfileManager {
    SCEvents *_events;
    NSMutableDictionary<NSString *, NSString *> *_guidToPathMap;
    NSInteger _pendingErrors;
    // How many of _pendingErrors the most recent reload reported. The next reload finds them
    // again, so it replaces them rather than adding to them.
    NSInteger _pendingErrorsFromLastReload;
    // An alert for _pendingErrors has been dispatched but not shown yet.
    BOOL _errorAlertScheduled;
    iTermFilesAndFolders *_paths;
    NSArray *_tokens;
    BOOL _loading;
    NSMutableSet<NSString *> *_pendingChanges;
    NSInteger _atomicCount;
}

+ (instancetype)sharedInstance {
  static dispatch_once_t onceToken;
  static id instance;
  dispatch_once(&onceToken, ^{
    instance = [[self alloc] init];
  });
  return instance;
}

- (instancetype)init {
  self = [super init];
  if (self) {
      _guidToPathMap = [[NSMutableDictionary alloc] init];
      NSString *path = [self dynamicProfilesPath];
      if (path == nil) {
          ELog(@"Dynamic profiles path is nil");
          return nil;
      }
      _pendingChanges = [NSMutableSet set];
      _events = [[SCEvents alloc] init];
      _events.notificationLatency = [iTermAdvancedSettingsModel dynamicProfilesNotificationLatency];
      _events.delegate = self;
      _paths = self.pathsToWatch;
      RLog(@"Watching files: %@, folders: %@", _paths.files, _paths.folders);
      [self startWatching];

      [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(profileDidChange:) name:iTermProfileDidChange object:nil];
  }
  return self;
}

- (void)startWatching {
    [_events startWatchingPaths:_paths.folders.allObjects];
    __weak __typeof(self) weakSelf = self;
    _tokens = [_paths.files.allObjects mapWithBlock:^id(NSString *file) {
        return [[NSFileManager defaultManager] monitorFile:file block:^(long flags) {
            [weakSelf somethingChanged];
        }];
    }];
}

- (void)stopWatching {
    [_events stopWatchingPaths];
    for (id token in _tokens) {
        [[NSFileManager defaultManager] stopMonitoringFileWithToken:token];
    }
    _tokens = nil;
}

- (iTermFilesAndFolders *)pathsToWatch {
    NSMutableSet<NSString *> *files = [NSMutableSet set];
    NSMutableSet<NSString *> *folders = [NSMutableSet set];

    NSString *path = [self dynamicProfilesPath];
    NSFileManager *fileManager = [NSFileManager defaultManager];

    if ([fileManager itemIsSymlink:path]) {
        NSString *resolved = [fileManager destinationOfSymbolicLinkAtPath:path error:nil];
        if (resolved && [fileManager itemIsDirectory:resolved]) {
            [folders addObject:resolved];
        } else {
            return [[iTermFilesAndFolders alloc] init];
        }
    } else {
        [folders addObject:path];
    }

    for (NSString *relativeFile in [fileManager enumeratorAtPath:path]) {
        NSString *file = [path stringByAppendingPathComponent:relativeFile];
        if (![fileManager itemIsSymlink:file]) {
            // Just a regular file
            continue;
        }
        file = [fileManager destinationOfSymbolicLinkAtPath:file error:nil];
        if (!file) {
            // Bogus symlink
            continue;
        }
        [files addObject:file];
    }

    return [[iTermFilesAndFolders alloc] initWithFiles:files folders:folders];
}

// Adds a line to the Dynamic Profiles log in the Script Console.
- (void)log:(NSString *)line {
    [[iTermScriptHistory sharedInstance] addDynamicProfilesLoggingEntryIfNeeded];
    [[iTermScriptHistoryEntry dynamicProfilesEntry] addOutput:[line stringByAppendingString:@"\n"]
                                                   completion:^{}];
}

- (void)reportError:(NSString *)error file:(NSString *)file {
    [self log:error];

    _pendingErrors += 1;
    if (_loading) {
        _pendingErrorsFromLastReload += 1;
    }
    if (_errorAlertScheduled) {
        return;
    }
    _errorAlertScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self reallyReportError:error file:file];
    });
}

- (void)reallyReportError:(NSString *)error file:(NSString *)file {
    _errorAlertScheduled = NO;
    if (_pendingErrors == 0) {
        // A later reload found nothing wrong.
        DLog(@"No pending errors remain; not showing %@", error);
        return;
    }
    NSString *message =
    [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.ProblemWithProfile", nil, [NSBundle mainBundle], @"There was a problem with one of your Dynamic Profiles:\n\n%@", @"Error shown when there is a problem with a dynamic profile"), error];
    if (_pendingErrors > 1) {
        const NSInteger count = _pendingErrors - 1;
        message = [message stringByAppendingFormat:@"\n\n%@", [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.AdditionalErrors", nil, [NSBundle mainBundle], @"%ld additional errors may be seen in the log.", @"Note appended after a dynamic-profile error; %ld is the number of additional errors"), (long)count]];
    }
    _pendingErrors = 0;
    _pendingErrorsFromLastReload = 0;
    iTermAlertAccessoryButtonUnfucker *container = nil;
    if (file && [[NSFileManager defaultManager] fileExistsAtPath:file]) {
        NSButton *button = [[NSButton alloc] init];
        button.buttonType = NSButtonTypeMomentaryPushIn;
        button.bezelStyle = NSBezelStyleRounded;
        button.title = NSLocalizedStringWithDefaultValue(@"DynamicProfiles.RevealInFinder", nil, [NSBundle mainBundle], @"Reveal in Finder", @"Button that reveals a file in Finder");
        [button setAction:@selector(reveal:)];
        [button setTarget:self];
        [button setIdentifier:file];
        [button sizeToFit];

        container = [[iTermAlertAccessoryButtonUnfucker alloc] initWithButton:button];
    }
    // "View Log" is a one-time navigation action and shouldn't be remembered.
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.title = message;
    NSString *viewLog = NSLocalizedStringWithDefaultValue(@"DynamicProfiles.ViewLog", nil, [NSBundle mainBundle], @"View Log", @"Button that opens the script console log");
    warning.actionLabels = @[ iTermLocalizedOK(), viewLog ];
    warning.accessory = container;
    warning.identifier = @"NoSyncDynamicProfilesWarning";
    warning.warningType = kiTermWarningTypeTemporarilySilenceable;
    warning.heading = NSLocalizedStringWithDefaultValue(@"DynamicProfiles.ErrorHeading", nil, [NSBundle mainBundle], @"Dynamic Profiles Error", @"Heading of the dynamic profiles error alert");
    warning.doNotRememberLabels = @[ viewLog ];
    // Opens the Script Console window.
    warning.notOfferedRemotelyLabels = @[ viewLog ];
    const iTermWarningSelection selection = [warning runModal];
    if (selection == 1) {
        [[iTermScriptConsole sharedInstance] revealTailOfHistoryEntry:[iTermScriptHistoryEntry dynamicProfilesEntry]];
    }
}

- (void)reveal:(id)sender {
    NSButton *button = [NSButton castFrom:sender];
    if (!button) {
        return;
    }
    NSString *file = button.identifier;
    if (!file) {
        return;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:file] ]];
}

- (void)revealProfileWithGUID:(NSString *)guid {
    NSString *fullPath = _guidToPathMap[guid];
    if (!fullPath) {
        [[NSWorkspace sharedWorkspace] it_revealInFinder:self.dynamicProfilesPath];
        return;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:fullPath] ]];
}

// Returns ~/Library/Application Support/iTerm2/DynamicProfiles
- (NSString *)unresolvedDynamicProfilesPath {
    if ([[iTermAdvancedSettingsModel dynamicProfilesPath] length]) {
        return [[iTermAdvancedSettingsModel dynamicProfilesPath] stringByExpandingTildeInPath];
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *appSupport = [fileManager applicationSupportDirectory];
    NSString *thePath = [appSupport stringByAppendingPathComponent:@"DynamicProfiles"];
    [fileManager createDirectoryAtPath:thePath
           withIntermediateDirectories:YES
                            attributes:nil
                                 error:NULL];
    return thePath;
}

// If DynamicProfiles is a symlink, returns its destination
- (NSString *)dynamicProfilesPath {
    NSString *thePath = [self unresolvedDynamicProfilesPath];
    return [[NSFileManager defaultManager] destinationOfSymbolicLinkAtPath:thePath error:nil] ?: thePath;
}

// Call this when a file or folder changes.
- (void)somethingChanged {
    RLog(@"Path watcher noticed a change");
    [self reloadDynamicProfiles];

    iTermFilesAndFolders *updatedPaths = self.pathsToWatch;
    if (![updatedPaths isEqual:_paths]) {
        RLog(@"Paths to watch changed to %@", updatedPaths);
        [self stopWatching];
        _paths = updatedPaths;
        [self startWatching];
    }
}

- (void)reloadDynamicProfiles {
    [self performReloadPass:^{
        // Every existing dynamic profile gets replaced, so avoid symbolicating a
        // call stack for each one.
        [ProfileModel performWithLessLogging:YES block:^{
            [[ProfileModel sharedInstance] performBlockWithCoalescedNotifications:^{
                [ITAddressBookMgr performBlockWithCoalescedNotifications:^{
                    [self reallyReloadDynamicProfiles];
                }];
            }];
        }];
    }];
}

- (void)performReloadPass:(void (^)(void))block {
    assert(!_loading);
    // This reload examines every file again, so errors that an earlier reload reported and that
    // have not been shown yet will be reported again if they still apply.
    _pendingErrors -= _pendingErrorsFromLastReload;
    _pendingErrorsFromLastReload = 0;
    _loading = YES;
    block();
    _loading = NO;
}

- (void)reallyReloadDynamicProfiles {
    NSString *path = [self dynamicProfilesPath];
    // Not private: the path is the folder of dynamic profiles files.
    RLog(@"Reloading dynamic profiles from %@", path);
    NSFileManager *fileManager = [NSFileManager defaultManager];

    // Load the current dynamic profiles into |newProfiles|. The |guids| set
    // is used to ensure that guids are unique across all files.
    NSMutableArray *newProfiles = [NSMutableArray array];
    NSMutableSet *guids = [NSMutableSet set];
    NSMutableArray *fileNames = [NSMutableArray array];
    for (NSString *file in [fileManager enumeratorAtPath:path]) {
        [fileNames addObject:file];
    }
    [fileNames sortUsingSelector:@selector(compare:)];

    for (NSString *file in fileNames) {
        DLog(@"Examine file %@", file);
        if ([file hasPrefix:@"."]) {
            DLog(@"Skipping it because of leading dot");
            continue;
        } else if ([file hasSuffix:@"~"]) {
            DLog(@"Skipping it because of trailing tilde (GNU-style backup file)");
            continue;
        }
        NSString *fullName = [path stringByAppendingPathComponent:file];
        [self loadDynamicProfilesFromFileLoggingFailure:fullName intoArray:newProfiles guids:guids];
    }

    DLog(@"Begin add/update phase");
    // Update changes to existing dynamic profiles and add ones whose guids are
    // not known.
    NSArray *oldProfiles = [self dynamicProfiles];
    BOOL shouldReload = newProfiles.count > 0;
    NSArray<Profile *> *orderedProfiles =
        [iTermDynamicProfileOrder profilesWithParentsFirst:newProfiles
                                        defaultProfileGUID:[[ProfileModel sharedInstance] defaultBookmark][KEY_GUID]];
    for (Profile *profile in orderedProfiles) {
        Profile *existingProfile = [self profileWithGuid:profile[KEY_GUID] inArray:oldProfiles];
        if (existingProfile) {
            [self updateDynamicProfile:profile];
        } else {
            [self addDynamicProfile:profile];
        }
    }

    DLog(@"Begin remove phase");
    // Remove dynamic profiles whose guids no longer exist.
    for (Profile *profile in oldProfiles) {
        DLog(@"Check profile name=%@ guid=%@", profile[KEY_NAME], profile[KEY_GUID]);
        if (![self profileWithGuid:profile[KEY_GUID] inArray:newProfiles]) {
            if ([self removeDynamicProfile:profile]) {
                shouldReload = YES;
            }
        }
    }
    DLog(@"Remove phase is done");

    if (shouldReload) {
        DLog(@"Post reload notification");
        [[NSNotificationCenter defaultCenter] postNotificationName:kReloadAllProfiles
                                                            object:nil
                                                          userInfo:nil];
    }
}

- (NSArray<Profile *> *)profilesInFile:(NSString *)filename fileType:(iTermDynamicProfileFileType *)fileType {
    DLog(@"Loading dynamic profiles from file %@", filename);
    // First, try xml and binary.
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:filename];
    if (dict) {
        if (fileType) {
            *fileType = kDynamicProfileFileTypePropertyList;
        }
    } else {
        // Try JSON
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:filename options:0 error:&error];
        if (!data) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.CouldNotRead", nil, [NSBundle mainBundle], @"Could not read Dynamic Profile from file %1$@: %2$@", @"Error shown when a dynamic profile file cannot be read"),
                               filename, error.localizedDescription]
                         file:filename];
            return nil;
        }
        dict = [NSJSONSerialization JSONObjectWithData:data
                                               options:0
                                                 error:&error];
        if (!dict) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.InvalidJSON", nil, [NSBundle mainBundle], @"Dynamic Profiles file %1$@ contains invalid JSON: %2$@", @"Error shown when a dynamic profiles file has invalid JSON"), filename, error.localizedDescription]
                         file:filename];
            return nil;
        }
        dict = [NSDictionary castFrom:dict];
        if (!dict) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.RootNotObject", nil, [NSBundle mainBundle], @"Dynamic Profiles file %@ does not have an Object (i.e., a dictionary) as its root element", @"Error shown when a dynamic profiles file root is not a dictionary"), filename]
                         file:filename];
            return nil;
        }
        if (fileType) {
            *fileType = kDynamicProfileFileTypeJSON;
        }
    }
    // These files are written by hand or by scripts, so don't trust the types of anything in them.
    NSArray *entries = [NSArray castFrom:dict[@"Profiles"]];
    if (!entries) {
        id profilesValue = dict[@"Profiles"];
        // Not private: the file name is a path. The value of “Profiles” is the file's own
        // contents, so the retrospective log gets only its class.
        RLog(@"Property list in %@ has no array of entries: %@",
             filename,
             RLogRedact(profilesValue, profilesValue ? NSStringFromClass([profilesValue class]) : @"nil"));
        if (profilesValue) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.ProfilesNotArray", nil, [NSBundle mainBundle], @"In Dynamic Profiles file %@, the value of “Profiles” must be an array.", @"Error shown when the Profiles value of a dynamic profiles file is not an array; %@ is the file name"),
                               filename]
                         file:filename];
        } else {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.NoProfilesKey", nil, [NSBundle mainBundle], @"Dynamic Profiles file %@ does not have a “Profiles” key at the root.", @"Error shown when a dynamic profiles file lacks a Profiles key"),
                               filename]
                         file:filename];
        }
        return nil;
    }

    NSMutableArray *profiles = [NSMutableArray array];
    for (id entry in entries) {
        Profile *profile = [NSDictionary castFrom:entry];
        if (!profile) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.EntryNotObject", nil, [NSBundle mainBundle], @"In Dynamic Profiles file %@, an entry in “Profiles” is not an object (i.e., a dictionary), so it was ignored.", @"Error shown when an entry in a dynamic profiles file is not a dictionary; %@ is the file name"),
                               filename]
                         file:filename];
            continue;
        }
        profile = [self profileBySanitizingDynamicProfile:profile file:filename];
        if (![profile[KEY_GUID] isKindOfClass:[NSString class]]) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.MissingGuid", nil, [NSBundle mainBundle], @"Dynamic profile is missing the Guid field in file %@", @"Error shown when a dynamic profile has no Guid field"), filename]
                         file:filename];
            continue;
        }
        if (![profile[KEY_NAME] isKindOfClass:[NSString class]]) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.MissingName", nil, [NSBundle mainBundle], @"Dynamic profile with Guid %@ is missing the “name” field", @"Error shown when a dynamic profile has no name field"), profile[KEY_GUID]]
                         file:filename];
            continue;
        }
        if ([self nonDynamicProfileHasGuid:profile[KEY_GUID]]) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.GuidConflict", nil, [NSBundle mainBundle], @"Dynamic profile with Guid %@ conflicts with non-dynamic profile with same Guid", @"Error shown when a dynamic profile Guid conflicts with a non-dynamic profile"),
                 profile[KEY_GUID]]
                         file:filename];
            continue;
        }
        [profiles addObject:profile];
    }

    if (@available(macOS 15, *)) {
        switch ([iTermMigrationHelper shouldRemoveDeprecatedKeyMappings]) {
            case iTermMigrationHelperShouldRemoveDeprecatedKeyMappingsNoneFound: {
                // Didn't find bad keymappings in any profiles, but a DP could come later.
                const BOOL needed = [profiles anyWithBlock:^BOOL(Profile *profile) {
                    return [iTermMigrationHelper keyMappingsByRemovingDeprecatedKeyMappingsFrom:profile[KEY_KEYBOARD_MAP]] != nil;
                }];
                if (!needed || ![iTermMigrationHelper askToRemoveDeprecatedKeyMappings:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.DeprecatedKeyMapping", nil, [NSBundle mainBundle], @"A dynamic profile was found with a now-deprecated key mapping that interferes with window tiling shortcuts added in macOS Sequoia. Remove the key mappings? It shouldn’t break anything.", @"Prompt asking whether to remove deprecated key mappings from a dynamic profile")]) {
                    return profiles;
                }
                // Fall through
            }

            case iTermMigrationHelperShouldRemoveDeprecatedKeyMappingsYes: {
                return [profiles mapWithBlock:^id _Nullable(Profile *profile) {
                    NSDictionary *temp = profile[KEY_KEYBOARD_MAP];
                    if (!temp) {
                        return profile;
                    }
                    temp = [iTermMigrationHelper keyMappingsByRemovingDeprecatedKeyMappingsFrom:temp];
                    if (!temp) {
                        return profile;
                    }
                    return [profile dictionaryBySettingObject:temp forKey:KEY_KEYBOARD_MAP];
                }];
                break;
            }
            default:
                return profiles;
        }
    } else {
        return profiles;
    }
}

// JSON null means a value is absent. Left in, it can't be stored in user defaults ("Attempt to
// insert non-property list object") or used where code expects a value of the key's type.
static id iTermDynamicProfileByRemovingNulls(id object) {
    if ([object isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        [(NSDictionary *)object enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
            id sanitized = iTermDynamicProfileByRemovingNulls(value);
            if (sanitized) {
                result[key] = sanitized;
            }
        }];
        return result;
    }
    if ([object isKindOfClass:[NSArray class]]) {
        NSMutableArray *result = [NSMutableArray array];
        for (id value in (NSArray *)object) {
            id sanitized = iTermDynamicProfileByRemovingNulls(value);
            if (sanitized) {
                [result addObject:sanitized];
            }
        }
        return result;
    }
    if ([object isKindOfClass:[NSNull class]]) {
        return nil;
    }
    return object;
}

- (Profile *)profileBySanitizingDynamicProfile:(Profile *)profile file:(NSString *)filename {
    NSMutableDictionary *result = [iTermDynamicProfileByRemovingNulls(profile) mutableCopy];
    id keyboardMap = result[KEY_KEYBOARD_MAP];
    if (keyboardMap && ![keyboardMap isKindOfClass:[NSDictionary class]]) {
        [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.KeyboardMapNotObject", nil, [NSBundle mainBundle], @"In Dynamic Profiles file %@, the “Keyboard Map” of a profile is not an object (i.e., a dictionary), so it was ignored.", @"Error shown when a dynamic profile's Keyboard Map is not a dictionary; %@ is the file name"),
                           filename]
                     file:filename];
        [result removeObjectForKey:KEY_KEYBOARD_MAP];
    }
    // ProfileModel copies Tags as an array when the profile is added, which raises for any other
    // type, and code that reads tags expects each one to be a string.
    id tags = result[KEY_TAGS];
    if (tags && ![iTermProfilePreferences valueIsLegal:tags forKey:KEY_TAGS]) {
        [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.TagsNotArrayOfStrings", nil, [NSBundle mainBundle], @"In Dynamic Profiles file %@, the “Tags” of a profile is not an array of strings, so it was ignored.", @"Error shown when a dynamic profile's Tags value is not an array of strings; %@ is the file name"),
                           filename]
                     file:filename];
        [result removeObjectForKey:KEY_TAGS];
    }
    return result;
}

- (NSDictionary *)dictionaryForProfiles:(NSArray<Profile *> *)profiles {
    return @{ @"Profiles": profiles };
}

- (void)loadDynamicProfilesFromFileLoggingFailure:(NSString *)filename
                                        intoArray:(NSMutableArray *)profiles
                                            guids:(NSMutableSet *)guids {
    if (![self loadDynamicProfilesFromFile:filename intoArray:profiles guids:guids]) {
        // The error that caused this was already reported, so this follow-up is only logged. It
        // must not count toward the alert's number of additional errors.
        [self log:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.IgnoringProfiles", nil, [NSBundle mainBundle], @"Ignoring dynamic profiles in “%@” because of an error.", @"Error shown when dynamic profiles in a file are ignored due to an error"), filename]];
    }
}

- (BOOL)loadDynamicProfilesFromFile:(NSString *)filename
                          intoArray:(NSMutableArray *)profiles
                              guids:(NSMutableSet *)guids {
    NSArray<Profile *> *allProfiles = [self profilesInFile:filename fileType:nil];
    if (!allProfiles) {
        return NO;
    }

    for (Profile *profile in allProfiles) {
        if (![iTermBrowserGateway browserAllowedCheckingIfNot:NO] && [profile profileType] == ProfileTypeBrowser) {
            continue;
        }
        if ([guids containsObject:profile[KEY_GUID]]) {
            [self reportError:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.DuplicateGuid", nil, [NSBundle mainBundle], @"Two dynamic profiles have the same Guid: %@", @"Error shown when two dynamic profiles share a Guid"), profile[KEY_GUID]]
                         file:filename];
            continue;
        }
        DLog(@"Read profile name=%@ guid=%@", profile[KEY_NAME], profile[KEY_GUID]);
        {
            Profile *amendedProfile = [profile dictionaryBySettingObject:filename forKey:KEY_DYNAMIC_PROFILE_FILENAME];
            [profiles addObject:amendedProfile];
            NSString *guid = amendedProfile[KEY_GUID];
            [guids addObject:guid];
            _guidToPathMap[guid] = filename;
        }
    }
    return YES;
}

// Does any "regular" profile have Guid |guid|?
- (BOOL)nonDynamicProfileHasGuid:(NSString *)guid {
    Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    if (!profile) {
        return NO;
    }
    return !profile.profileIsDynamic;
}

// Returns the current dynamic profiles.
- (NSArray *)dynamicProfiles {
    NSMutableArray *array = [NSMutableArray array];
    for (Profile *profile in [[ProfileModel sharedInstance] bookmarks]) {
        if (profile.profileIsDynamic) {
            [array addObject:profile];
        }
    }
    return array;
}

// Returns the first profile in |profiles| whose guid is |guid|.
- (Profile *)profileWithGuid:(NSString *)guid inArray:(NSArray *)profiles {
    for (Profile *aProfile in profiles) {
        if ([guid isEqualToString:aProfile[KEY_GUID]]) {
            return aProfile;
        }
    }
    return nil;
}

// Reload a dynamic profile, re-merging it with its parent.
- (void)updateDynamicProfile:(Profile *)newProfile {
    DLog(@"Updating dynamic profile name=%@ guid=%@", newProfile[KEY_NAME], newProfile[KEY_GUID]);
    Profile *merged = [self profileByMergingParentAndApplyingHacks:newProfile];
    [[ProfileModel sharedInstance] setBookmark:merged
                                      withGuid:merged[KEY_GUID]];
}

- (Profile *)profileByMergingParentAndApplyingHacks:(Profile *)dynamicProfile {
    Profile *parent = [self prototypeForDynamicProfile:dynamicProfile];
    NSMutableDictionary *merged = [self profileByMergingProfile:dynamicProfile
                                                    intoProfile:parent];
    if ([self shouldDisableSeparateColorsForDynamicProfile:dynamicProfile prototype:parent]) {
        merged[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = @NO;
    }
    [merged profileMarkAsDynamic];
    return merged;
}

- (BOOL)shouldDisableSeparateColorsForDynamicProfile:(Profile *)dynamicProfile
                                           prototype:(Profile *)parent {
    // Consider this scenario:
    //   1. A dynamic profile does not specify a value for
    //      KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE.
    //   2. The DP's parent uses separate colors by mode. This could be the default profile if no
    //      parent is specified.
    //   3. The dynamic profile has color values without the light/dark mode suffix in the keys.
    //   4. The dynamic profile does not have color values *with* the light/dark mode suffix.
    // If the DP inherits the parent's "use separate colors by mode" setting, then it would ignore
    // the colors specified in the DP, using those in the parent instead.

    // Check condition 1.
    if (dynamicProfile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] != nil) {
        // Dynamic profile explicitly sets the flag, so respect it.
        return NO;
    }

    // Check condition 2.
    if (![iTermProfilePreferences boolForKey:KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE inProfile:parent]) {
        // The parent does not set the flag, so there is nothing to disable.
        return NO;
    }

    static NSSet *modelessColorKeys;
    static NSSet *modefulColorKeys;

    if (!modelessColorKeys) {
        modelessColorKeys = [NSSet setWithArray:[ProfileModel colorKeysWithModes:NO]];
        modefulColorKeys = [NSSet setWithArray:[ProfileModel colorKeysWithModes:YES]];
    }
    // Check condition 3.
    if (![[NSSet setWithArray:dynamicProfile.allKeys] intersectsSet:modelessColorKeys]) {
        // Dynamic profile has no modeless keys. Respect the parent settings.
        return NO;
    }

    // Check condition 4.
    if ([[NSSet setWithArray:dynamicProfile.allKeys] intersectsSet:modefulColorKeys]) {
        // The dynamic profile has a modeful key. We can respect the parent settings.
        return NO;
    }

    return YES;
}

// Copies fields from |profile| over those in |prototype| and returns a new
// mutable dictionary.
- (NSMutableDictionary *)profileByMergingProfile:(Profile *)child
                                     intoProfile:(Profile *)parent {
    NSMutableDictionary *merged = [child mutableCopy];
    for (NSString *key in parent) {
        if (child[key]) {
            merged[key] = child[key];
        } else {
            merged[key] = parent[key];
        }
    }
    return merged;
}

// Returns the dictionary for the parent of `profile`.
- (Profile *)prototypeForDynamicProfile:(Profile *)profile {
    Profile *prototype = nil;
    NSString *parentName = [NSString castFrom:profile[KEY_DYNAMIC_PROFILE_PARENT_NAME]];
    NSString *parentGUID = [NSString castFrom:profile[KEY_DYNAMIC_PROFILE_PARENT_GUID]];
    if (!parentName && !parentGUID) {
        return [[ProfileModel sharedInstance] defaultBookmark];
    }
    // Find prototype by guid or name.
    prototype = [[ProfileModel sharedInstance] bookmarkWithGuid:parentGUID];
    if (!prototype) {
        prototype = [[ProfileModel sharedInstance] bookmarkWithName:parentName];
    }
    if (prototype) {
        return prototype;
    }

    // Failed. Show an error. Use a complete localized sentence chosen by whether the parent is
    // referenced by GUID or by name, rather than injecting the translated word "GUID"/"name"; the id
    // itself is a self-contained value, so interpolating it is fine.
    NSString *message;
    if (parentGUID) {
        message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.UnknownParentByGUID", nil, [NSBundle mainBundle], @"Dynamic profile %1$@ references unknown parent GUID %2$@. Using default profile as parent.", @"Error shown when a dynamic profile references a parent GUID that cannot be found; %1$@ is the profile name and %2$@ is the GUID"),
                   profile[KEY_NAME], parentGUID];
    } else {
        message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DynamicProfiles.UnknownParentByName", nil, [NSBundle mainBundle], @"Dynamic profile %1$@ references unknown parent name %2$@. Using default profile as parent.", @"Error shown when a dynamic profile references a parent name that cannot be found; %1$@ is the profile name and %2$@ is the parent name"),
                   profile[KEY_NAME], parentName];
    }
    [self reportError:message
                 file:profile[KEY_DYNAMIC_PROFILE_FILENAME]];
    return nil;
}

// Add a new dynamic profile to the model.
- (void)addDynamicProfile:(Profile *)profile {
    DLog(@"Add dynamic profile name=%@ guid=%@", profile[KEY_NAME], profile[KEY_GUID]);
    Profile *prototype = [self prototypeForDynamicProfile:profile];
    NSMutableDictionary *merged = [self profileByMergingProfile:profile
                                                    intoProfile:prototype];
    // Don't inherit the deprecated KEY_DEFAULT_BOOKMARK value, which in issue 4115 we learn can
    // cause a dynamic profile to become the default profile!
    [merged removeObjectForKey:KEY_DEFAULT_BOOKMARK];
    [merged profileMarkAsDynamic];

    [[ProfileModel sharedInstance] addBookmark:merged];
    [[ProfileModel sharedInstance] moveProfileWithGuidIfNeededToRespectSortOrder:merged[KEY_GUID]];
}

// Remove a dynamic profile from the model. Updates displays of profiles,
// references to the profile, etc.
- (BOOL)removeDynamicProfile:(Profile *)profile {
    RLog(@"Remove dynamic profile name=%@ guid=%@", RLogRedact(profile[KEY_NAME], @"[name]"), profile[KEY_GUID]);
    ProfileModel *model = [ProfileModel sharedInstance];
    if ([ITAddressBookMgr canRemoveProfile:profile fromModel:model]) {
        return [ITAddressBookMgr removeProfile:profile fromModel:model];
    }
    return NO;
}

- (NSArray *)profilesByRemovingDynamicProfiles:(NSArray *)source {
    return [source filteredArrayUsingBlock:^BOOL(Profile *profile) {
        return !profile.profileIsDynamic;
    }];
}

- (void)performAtomically:(void (^)(void))closure {
    _atomicCount += 1;
    closure();
    _atomicCount -= 1;
    if (_atomicCount == 0) {
        NSSet<NSString *> *guids = [_pendingChanges copy];
        [_pendingChanges removeAllObjects];
        for (NSString *guid in guids) {
            DLog(@"Execute deferred change to %@", guid);
            [self profileDidChangeWithGuid:guid];
        }
    }
}

#pragma mark - Notifications

- (void)profileDidChange:(NSNotification *)notification {
    if (_loading) {
        return;
    }
    NSString *guid = notification.object;
    if (_atomicCount > 0) {
        DLog(@"Defer change to %@", guid);
        [_pendingChanges addObject:guid];
        return;
    }
    [self profileDidChangeWithGuid:guid];
}

- (void)profileDidChangeWithGuid:(NSString *)guid {
    Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    if (!profile) {
        return;
    }
    if (![profile profileIsDynamic]) {
        return;
    }
    if (!profile[KEY_DYNAMIC_PROFILE_FILENAME]) {
        return;
    }
    if (![[NSNumber castFrom:profile[KEY_DYNAMIC_PROFILE_REWRITABLE]] boolValue]) {
        return;
    }
    Profile *stripped = [self profileForRewritingBasedOn:profile];
    if (!stripped) {
        return;
    }
    [self writeModifiedProfile:stripped
                        toFile:profile[KEY_DYNAMIC_PROFILE_FILENAME]];
}

- (Profile *)onDiskEntryForProfile:(Profile *)profile {
    NSString *filename = profile[KEY_DYNAMIC_PROFILE_FILENAME];
    if (!filename) {
        return nil;
    }
    NSArray<Profile *> *allProfiles = [self profilesInFile:filename fileType:nil];
    return [allProfiles it_objectPassingTest:^BOOL(NSDictionary *element, NSUInteger index, BOOL *stop) {
        return [element[KEY_GUID] isEqual:profile[KEY_GUID]];
    }];
}

// Transform the profile into what we want to write to disk. Mostly this involves removing keys that
// don't need to be there.
- (Profile *)profileForRewritingBasedOn:(Profile *)updatedProfile {
    Profile *profileOnDisk = [self onDiskEntryForProfile:updatedProfile];
    Profile *prototype = [self prototypeForDynamicProfile:updatedProfile];
    NSMutableDictionary *stripped = [profileOnDisk mutableCopy];
    NSMutableSet<NSString *> *keys = [NSMutableSet setWithArray:updatedProfile.allKeys];
    [keys addObjectsFromArray:prototype.allKeys ?: @[]];
    // A key that was removed from the profile might be only on disk.
    [keys addObjectsFromArray:profileOnDisk.allKeys ?: @[]];
    for (NSString *key in keys) {
        if ([key isEqualToString:KEY_DYNAMIC_PROFILE_FILENAME]) {
            // This is never written to disk
            [stripped removeObjectForKey:key];
            continue;
        }
        if (!updatedProfile[key]) {
            // Key has been removed. Don't write it to disk.
            [stripped removeObjectForKey:key];
            continue;
        }
        if ([@[KEY_GUID, KEY_NAME, KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE, KEY_DYNAMIC_PROFILE_REWRITABLE] containsObject:key]) {
            // Always write these keys.
            stripped[key] = updatedProfile[key];
            continue;
        }
        if ([NSObject object:[iTermProfilePreferences objectForKey:key inProfile:prototype]
             isEqualToObject:updatedProfile[key]]) {
            // Is a default value or value set by parent. Don't write it to disk.
            [stripped removeObjectForKey:key];
            continue;
        }
        if ([NSObject object:profileOnDisk[key] isEqualToObject:updatedProfile[key]]) {
            // No change. The value matches what is already on disk.
            stripped[key] = profileOnDisk[key];
            continue;
        }
        // Value is different than the hydrated value so it must be written.
        stripped[key] = updatedProfile[key];
    }
    // Don't write the dynamic profile key to the file - it's set when loading.
    [stripped removeObjectForKey:KEY_DYNAMIC_PROFILE];
    // Also remove the Dynamic tag if it was added by the advanced setting.
    if ([iTermAdvancedSettingsModel addDynamicTagToDynamicProfiles]) {
        NSArray<NSString *> *tags = stripped[KEY_TAGS];
        if (tags) {
            tags = [tags arrayByRemovingObject:kProfileDynamicTag];
            if (tags.count) {
                stripped[KEY_TAGS] = tags;
            } else {
                [stripped removeObjectForKey:KEY_TAGS];
            }
        }
    }
    return stripped;
}

- (BOOL)writeModifiedProfile:(Profile *)profile
                      toFile:(NSString *)filename {
    // This used to assert on rewritability, but markProfileRewritableWithGuid:
    // could pass a nil profile when the on-disk file no longer contains the
    // GUID (e.g., the user edited the dynamic profile file out from under us).
    // A nil (or non-rewritable) profile is a recoverable condition, not a
    // programmer error, so skip the write instead of aborting in release.
    if (![[NSNumber castFrom:profile[KEY_DYNAMIC_PROFILE_REWRITABLE]] boolValue]) {
        // Not private: the file name is a path.
        RLog(@"Not writing profile %@ to %@ because it is not rewritable",
             profile[KEY_GUID], filename);
        return NO;
    }
    if (!filename) {
        return NO;
    }
    NSData *data = [self dataForModifiedDynamicProfileFileWithProfile:profile inFile:filename];
    if (!data) {
        return NO;
    }
    NSError *error = nil;
    if (![data writeToFile:filename options:0 error:&error]) {
        // Not private: the file name is a path.
        RLog(@"Failed to write profile %@ to %@: %@", profile[KEY_GUID], filename, error);
        return NO;
    }
    return YES;
}

- (NSData *)dataForModifiedDynamicProfileFileWithProfile:(Profile *)profile
                                                  inFile:(NSString *)filename {
    if (!profile) {
        return nil;
    }
    iTermDynamicProfileFileType fileType;
    NSArray<Profile *> *profiles = [self profilesInFile:filename
                                               fileType:&fileType];
    const NSUInteger index = [profiles indexOfObjectPassingTest:^BOOL(NSDictionary * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return [obj[KEY_GUID] isEqualToString:profile[KEY_GUID]];
    }];
    if (index == NSNotFound) {
        return nil;
    }

    NSMutableArray<Profile *> *modifiedProfilesArray = [profiles mutableCopy];
    modifiedProfilesArray[index] = profile;

    NSDictionary *dict = [[iTermDynamicProfileManager sharedInstance] dictionaryForProfiles:modifiedProfilesArray];
    dict = [dict it_jsonSafeValue];
    switch (fileType) {
        case kDynamicProfileFileTypeJSON: {
            NSError *error = nil;
            NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingPrettyPrinted error:&error];
            if (error) {
                RLog(@"Failed to create JSON data from dictionary %@ with error %@",
                     RLogRedact(dict, [NSString stringWithFormat:@"[%@ profiles]", @(modifiedProfilesArray.count)]),
                     error);
            }
            return data;
        }

        case kDynamicProfileFileTypePropertyList:
            return [dict propertyListData];
    }
}

- (BOOL)markProfileRewritableWithGuid:(NSString *)guid {
    Profile *fullProfile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    if (!fullProfile) {
        return NO;
    }
    NSString *filename = fullProfile[KEY_DYNAMIC_PROFILE_FILENAME];
    if (!filename) {
        return NO;
    }
    Profile *profile = [self onDiskEntryForProfile:fullProfile];
    if (!profile) {
        // The on-disk file no longer has an entry for this GUID (it may have
        // been edited or removed externally). Nothing to rewrite.
        RLog(@"No on-disk entry for %@; not marking rewritable", guid);
        return NO;
    }
    MutableProfile *modifiedProfile = [profile mutableCopy];
    modifiedProfile[KEY_DYNAMIC_PROFILE_REWRITABLE] = @YES;
    return [self writeModifiedProfile:modifiedProfile toFile:filename];
}

#pragma mark - SCEventListenerProtocol

- (void)pathWatcher:(SCEvents *)pathWatcher eventOccurred:(SCEvent *)event {
    [self somethingChanged];
}

@end

// Accessory views in alerts are buggy so do this stupid dance. Tested in macOS 15.4.
@implementation iTermAlertAccessoryButtonUnfucker {
    NSButton *_button;
}

- (instancetype)initWithButton:(NSButton *)button {
    self = [super initWithFrame:button.frame];
    if (self) {
        [self addSubview:button];
        [self layoutButton];
    }
    return self;
}

- (void)layoutButton {
    _button.frame = self.bounds;
}

- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    [self layoutButton];
}

@end
