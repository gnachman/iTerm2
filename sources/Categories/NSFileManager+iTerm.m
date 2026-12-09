 //
//  NSFileManager+DirectoryLocations.m
//
//  Created by Matt Gallagher on 06 May 2010
//
//  This software is provided 'as-is', without any express or implied
//  warranty. In no event will the authors be held liable for any damages
//  arising from the use of this software. Permission is granted to anyone to
//  use this software for any purpose, including commercial applications, and to
//  alter it and redistribute it freely, subject to the following restrictions:
//
//  1. The origin of this software must not be misrepresented; you must not
//     claim that you wrote the original software. If you use this software
//     in a product, an acknowledgment in the product documentation would be
//     appreciated but is not required.
//  2. Altered source versions must be plainly marked as such, and must not be
//     misrepresented as being the original software.
//  3. This notice may not be removed or altered from any source
//     distribution.
//

// This code has been altered.


#import "NSFileManager+iTerm.h"

#import "iTerm2SharedARC-Swift.h"

#import "iTermAdvancedSettingsModel.h"
#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAutoMasterParser.h"
#import "iTermOpenDirectory.h"
#import "iTermPreferences.h"
#import "iTermSlowOperationGateway.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"
#import "RegexKitLite.h"
#include <sys/param.h>
#include <sys/mount.h>

NSNotificationName iTermScriptsFolderDidChange = @"iTermScriptsFolderDidChange";

enum
{
    DirectoryLocationErrorNoPathFound,
    DirectoryLocationErrorFileExistsAtLocation
};

NSString * const DirectoryLocationDomain = @"DirectoryLocationDomain";

@implementation NSFileManager (iTerm)

/**
 * Locate a standard directory. Optionally append a subdirectory to the path. Create the chain
 * of directories if needed.
 *
 * @param searchPathDirectory Search path for @c NSSearchPathForDirectoriesInDomains.
 * @param domainMask Domain mask for @c NSSearchPathForDirectoriesInDomains
 * @param appendComponent Subdirectory to append to path. Optional.
 * @param errorOut Optional, will be set to NSError on failure
 *
 * @return Path or nil
 */
- (NSString *)findOrCreateDirectory:(NSSearchPathDirectory)searchPathDirectory
                           inDomain:(NSSearchPathDomainMask)domainMask
                appendPathComponent:(NSString *)appendComponent
                              error:(NSError **)errorOut {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(searchPathDirectory,
                                                         domainMask,
                                                         YES);
    DLog(@"Search paths are %@", paths);
    if (!paths.count) {
        if (errorOut) {
            NSDictionary *userInfo = @{ NSLocalizedDescriptionKey: NSLocalizedStringWithDefaultValue(@"NSFileManager.NoPathFound", nil, [NSBundle mainBundle], @"No path found for directory in domain.", @"Error shown when no path could be found for a search directory"),
                                        @"NSSearchPathDirectory": @(searchPathDirectory),
                                        @"NSSearchPathDomainMask": @(domainMask) };
            *errorOut = [NSError errorWithDomain:DirectoryLocationDomain
                                            code:DirectoryLocationErrorNoPathFound
                                        userInfo:userInfo];
        }
        DLog(@"Fail, no paths");
        return nil;
    }

    // Only the first one returned is interesting. Append subdirectory if needed.
    NSString *resolvedPath = paths[0];
    if (appendComponent) {
        resolvedPath = [resolvedPath stringByAppendingPathComponent:appendComponent];
        DLog(@"After appending %@, have %@", appendComponent, resolvedPath);
    }

    // Create if needed.
    NSError *error = nil;
    BOOL success = [self createDirectoryAtPath:resolvedPath
                   withIntermediateDirectories:YES
                                    attributes:nil
                                         error:&error];
    if (!success)  {
        if (errorOut) {
            *errorOut = error;
        }
        RLog(@"Create dir of %@ failed with %@, return nil", RLogRedact(resolvedPath, @"[path]"), error);
        return nil;
    }

    if (errorOut) {
        *errorOut = nil;
    }
    DLog(@"Return %@", resolvedPath);
    return resolvedPath;
}

- (NSString *)it_cachesDirectory {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    NSError *error = nil;
    NSString *path =
        [self findOrCreateDirectory:NSCachesDirectory
                           inDomain:NSUserDomainMask
                appendPathComponent:bundleID
                              error:&error];
    if (!path) {
        DLog(@"%@", error);
        return [self applicationSupportDirectory];
    }
    return path;
}

//
// applicationSupportDirectory
//
// Returns the path to the applicationSupportDirectory (creating it if it doesn't
// exist).
//
- (NSString *)applicationSupportDirectory {
    NSString *suiteName = [iTermUserDefaults customSuiteDirectoryName];
    NSString *executableName = suiteName ?: [[[NSBundle mainBundle] infoDictionary] objectForKey:(id)kCFBundleExecutableKey];
    NSError *error;
    DLog(@"Want app support directory");
    NSString *result = [self findOrCreateDirectory:NSApplicationSupportDirectory
                                          inDomain:NSUserDomainMask
                               appendPathComponent:executableName
                                             error:&error];
    if (result == nil) {
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"NSFileManager.AppSupportError", nil, [NSBundle mainBundle], @"There was a problem finding or creating your application support directory. iTerm2 won't work very well until this problem is fixed.\n\nIt should be at ~/Library/Application Support/iTerm2.\n\nThe error was:\n%@", @"Error shown when the application support directory could not be created; placeholder is the underlying error message"), error.localizedDescription]
                                       actions:@[ iTermLocalizedOK() ]
                                         accessory:nil
                                    identifier:@"NoSyncAppSupportFail"
                                       silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"NSFileManager.AppSupportErrorHeading", nil, [NSBundle mainBundle], @"Problem with Application Support Directory", @"Heading of the application support directory error dialog")
                                        window:nil];
        });
    }

    return result;
}

- (NSString *)it_defaultArchiveDirectory {
    if (![self applicationSupportDirectory]) {
        return nil;
    }
    NSString *path = [self it_defaultArchiveDirectoryWithoutCreating];
    NSError *error = nil;
    if (![self createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&error]) {
        RLog(@"Failed to create default archive directory %@: %@", RLogRedact(path, @"[path]"), error);
    }
    return path;
}

- (NSString *)it_defaultArchiveDirectoryWithoutCreating {
    return [[self applicationSupportDirectoryWithoutCreating] stringByAppendingPathComponent:@"Archives"];
}

- (NSString *)applicationSupportDirectoryWithoutCreating {
    NSString *base = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) lastObject];
    NSString *suiteName = [iTermUserDefaults customSuiteDirectoryName];
    NSString *appname = suiteName ?: [[NSBundle mainBundle] objectForInfoDictionaryKey:(NSString *)kCFBundleNameKey];
    return [base stringByAppendingPathComponent:appname];
}

- (NSString *)spacelessAppSupportWithoutCreatingLink {
    NSString *dotdir = [self homeDirectoryDotDir];
    NSString *nospaces = [dotdir stringByAppendingPathComponent:@"AppSupport"];
    return nospaces;
}

- (NSString *)libraryDirectoryFor:(NSString *)app {
    NSError *error;
    NSString *result = [self findOrCreateDirectory:NSLibraryDirectory
                                          inDomain:NSUserDomainMask
                               appendPathComponent:app
                                             error:&error];
    if (!result) {
        ELog(@"Unable to find or create application support directory:\n%@", error);
    }
    return result;
}

- (NSString *)spacelessAppSupportCreatingLink {
    NSError *error;
    NSString *realAppSupport = [self findOrCreateDirectory:NSApplicationSupportDirectory
                                                  inDomain:NSUserDomainMask
                                       appendPathComponent:nil
                                                     error:&error];
    NSString *linkName = [self spacelessAppSupportWithoutCreatingLink];

    NSString *suiteName = [iTermUserDefaults customSuiteDirectoryName];
    NSString *executableName = suiteName ?: [[[NSBundle mainBundle] infoDictionary] objectForKey:(id)kCFBundleExecutableKey];
    NSString *realFolder = [realAppSupport stringByAppendingPathComponent:executableName];

    const BOOL created = [[NSFileManager defaultManager] createSymbolicLinkAtPath:linkName
                                                              withDestinationPath:realFolder
                                                                            error:nil];
    if (!created) {
        NSDictionary<NSFileAttributeKey, id> *attributes =
            [[NSFileManager defaultManager] attributesOfItemAtPath:linkName error:nil];
        if ([attributes.fileType isEqual:NSFileTypeSymbolicLink]) {
            NSString *temp = [linkName stringByAppendingString:[NSUUID UUID].UUIDString];
            [[NSFileManager defaultManager] createSymbolicLinkAtPath:temp
                                                 withDestinationPath:realFolder
                                                               error:nil];
            renameat(AT_FDCWD, temp.UTF8String, AT_FDCWD, linkName.UTF8String);
        }
    }

    return linkName;
}

- (NSString *)legacyApplicationSupportDirectory {
    NSError *error;
    NSString *result = [self findOrCreateDirectory:NSApplicationSupportDirectory
                                          inDomain:NSUserDomainMask
                               appendPathComponent:@"iTerm"
                                             error:&error];
    if (!result) {
        ELog(@"Unable to find or create application support directory:\n%@", error);
    }
    return result;
}

- (NSString *)versionNumberFilename {
    return [[self applicationSupportDirectory] stringByAppendingPathComponent:@"version.txt"];
}

- (BOOL)customScriptsFolderIsValid:(NSString *)unexpanded {
    NSString *candidate = [unexpanded stringByExpandingTildeInPath];
    BOOL dir = NO;
    return (candidate &&
            ![candidate containsString:@" "] &&
            [self fileExistsAtPath:candidate isDirectory:&dir] && dir);
}

- (NSString *)customScriptsFolder {
    if (![iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder]) {
        return nil;
    }
    NSString *candidate = [iTermPreferences stringForKey:kPreferenceKeyCustomScriptsFolder];
    if (![self customScriptsFolderIsValid:candidate]) {
        return nil;
    }
    return [candidate stringByExpandingTildeInPath];
}

- (NSString *)scriptsPath {
    return self.customScriptsFolder ?: [[self applicationSupportDirectory] stringByAppendingPathComponent:@"Scripts"];
}

- (NSString *)scriptsPathWithoutSpaces {
    NSString *modernPath = self.customScriptsFolder ?: [[self spacelessAppSupportWithoutCreatingLink] stringByAppendingPathComponent:@"Scripts"];
    return modernPath;
}

- (NSString *)scriptsPathWithoutSpacesCreatingLink {
    NSString *modernPath = self.customScriptsFolder ?: [[self spacelessAppSupportCreatingLink] stringByAppendingPathComponent:@"Scripts"];
    return modernPath;
}

- (NSString *)fontsDirectory {
    NSString *path = [[self applicationSupportDirectory] stringByAppendingPathComponent:@"Fonts"];
    NSError *error = nil;
    if (![self fileExistsAtPath:path]) {
        [self createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&error];
    }
    return path;
}

- (NSString *)legacyAutolaunchScriptPath {
    return [[self scriptsPath] stringByAppendingPathComponent:@"AutoLaunch.scpt"];
}

- (NSString *)autolaunchScriptPath {
    return [[self scriptsPathWithoutSpaces] stringByAppendingPathComponent:@"AutoLaunch"];
}

- (NSString *)autolaunchScriptPathCreatingLink {
    return [[self scriptsPathWithoutSpacesCreatingLink] stringByAppendingPathComponent:@"AutoLaunch"];
}

- (NSString *)quietFilePath {
    return [[self applicationSupportDirectory] stringByAppendingPathComponent:@"quiet"];
}

- (NSString *)it_temporaryDirectory {
    // Create a unique directory in the system temporary directory
    NSString *guid = [[NSProcessInfo processInfo] globallyUniqueString];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:guid];
    if (![self createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil]) {
        return nil;
    }
    return path;
}

- (NSString *)downloadsDirectory {
    NSString *override = [iTermAdvancedSettingsModel downloadsDirectory];
    if (override.length && [self isWritableFileAtPath:override]) {
        return override;
    }

    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory,
                                                                     NSUserDomainMask,
                                                                     YES);
    for (NSString *path in paths) {
        if ([self isWritableFileAtPath:path]) {
            return path;
        }
    }

    return nil;
}

- (NSString *)desktopDirectory {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDesktopDirectory, NSUserDomainMask, YES);
    return [paths firstObject];
}

- (NSString *)pathToExistingDirectoryCreatingIfNeeded:(NSString *)dotdir error:(out NSError **)errorPtr {
    BOOL isdir = NO;

    // Try to create ~/.config/iterm2 if needed
    if (![self fileExistsAtPath:dotdir isDirectory:&isdir]) {
        NSError *error = nil;
        [self createDirectoryAtPath:dotdir withIntermediateDirectories:YES attributes:nil error:&error];
        if (error) {
            RLog(@"Couldn't create %@: %@", RLogRedact(dotdir, @"[path]"), error);
            if (errorPtr) {
                *errorPtr = error;
            }
            return nil;
        }
    } else if (!isdir) {
        if (errorPtr) {
            *errorPtr = [NSError errorWithDomain:@"com.iterm2.createDir" code:1 userInfo:@{ NSLocalizedDescriptionKey: NSLocalizedStringWithDefaultValue(@"NSFileManager.FileExistsNotDirectory", nil, [NSBundle mainBundle], @"File exists but is not a directory.", @"Error shown when a path is expected to be a directory but is a file") }];
        }
        return nil;
    }
    return dotdir;
}

- (NSString *)pathToFirstDirectoryCreatingIfNeeded:(NSArray<NSString *> *)options error:(NSError **)errorPtr {
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    for (NSString *option in options) {
        NSError *error = nil;
        NSString *result = [self pathToExistingDirectoryCreatingIfNeeded:option error:&error];
        if (result) {
            return result;
        }
        [errors addObject:[NSString stringWithFormat:@"%@: %@", option, error.localizedDescription]];
    }
    if (errorPtr) {
        *errorPtr = [NSError errorWithDomain:@"com.iterm2.createDir" code:2 userInfo:@{ NSLocalizedDescriptionKey: [errors componentsJoinedByString:@"\n"] }];
    }
    return nil;
}

- (NSString *)homeDirectoryDotDir {
    static NSString *cached;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cached = [self _homeDirectoryDotDir];
    });
    return cached;
}

- (NSString *)_homeDirectoryDotDir {
    NSString *homedir = NSHomeDirectory();
    NSString *suiteName = [iTermUserDefaults customSuiteDirectoryName];
    NSString *baseName = suiteName ?: @"iterm2";

    __block NSString *xdgConfigHome = [homedir stringByAppendingPathComponent:@".config"];
    NSString *dotConfigDir = [xdgConfigHome stringByAppendingPathComponent:baseName];
    NSString *dotDir = [homedir stringByAppendingPathComponent:[NSString stringWithFormat:@".%@", baseName]];
    NSString *dotDirFallback = [NSString stringWithFormat:@".%@-1", baseName];
    NSArray<NSString *> *options = @[ dotConfigDir, dotDir, dotDirFallback ];
    NSString *preferred = [iTermAdvancedSettingsModel preferredBaseDir];
    if (preferred.length > 0) {
        options = [@[preferred.stringByExpandingTildeInPath] arrayByAddingObjectsFromArray:options];
    }
    NSError *error = nil;
    NSString *result = [self pathToFirstDirectoryCreatingIfNeeded:options error:&error];

    if (!result && error) {
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            RLog(@"Failed to create the config directory: %@", error);
            // Later, on the main queue: this may run off it, or early in launch inside
            // -homeDirectoryDotDir's dispatch_once, and finding the setting's path makes Settings
            // pages, which could need the config folder again.
            dispatch_async(dispatch_get_main_queue(), ^{
                [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"NSFileManager.ConfigFolderErrorSetting", nil, [NSBundle mainBundle], @"There was a problem finding or creating the config directory. You can choose a custom location for this directory in “%1$@”. Until this is fixed, some features will be disabled.\n%2$@", @"Error shown when the config directory could not be created. The first placeholder is the path to the setting for the config folder, such as “Settings › Advanced › Folder for config files”, shown verbatim. The second placeholder is the underlying error message. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathWithoutLoadingSettingsToReference:iTermSettingsPathReferenceConfigFolder], error.localizedDescription]
                                           actions:@[ iTermLocalizedOK() ]
                                         accessory:nil
                                        identifier:@"NoSyncErrorCreatingConfigFolder"
                                       silenceable:kiTermWarningTypePersistent
                                           heading:NSLocalizedStringWithDefaultValue(@"NSFileManager.ConfigFolderErrorHeading", nil, [NSBundle mainBundle], @"Problem Creating Config Folder", @"Heading of the config directory error dialog")
                                            window:nil];
            });
        });
    }
    return result;
}

- (BOOL)directoryIsWritable:(NSString *)dir
{
    if ([[dir stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] == 0) {
        return NO;
    }

    NSString *filename = [NSString stringWithFormat:@"%@/.testwritable.%d", dir, (int)getpid()];
    NSError *error = nil;
    [@"test" writeToFile:filename
              atomically:YES
                encoding:NSUTF8StringEncoding
                   error:&error];
    if (error) {
        return NO;
    }
    unlink([filename UTF8String]);
    return YES;
}

- (BOOL)itemIsDirectory:(NSString *)path {
    NSDictionary<NSFileAttributeKey, id> *attributes = [self attributesOfItemAtPath:path error:nil];
    return [attributes[NSFileType] isEqual:NSFileTypeDirectory];
}

- (BOOL)itemIsSymlink:(NSString *)path {
    NSDictionary<NSFileAttributeKey, id> *attributes = [self attributesOfItemAtPath:path error:nil];
    return [attributes[NSFileType] isEqual:NSFileTypeSymbolicLink];
}

- (BOOL)directoryEmpty:(NSString *)path {
    NSDirectoryEnumerator *enumerator = [self enumeratorAtPath:path];
    for (NSString *file in enumerator) {
        if (file) {
            return NO;
        }
    }
    return YES;
}

- (NSArray<NSString *> *)it_itemsInDirectory:(NSString *)path {
    NSMutableArray<NSString *> *results = [NSMutableArray array];
    NSDirectoryEnumerator<NSString *> *enumerator = [self enumeratorAtPath:path];
    for (NSString *name in enumerator) {
        [results addObject:name];
        [enumerator skipDescendants];
    }
    return results;
}

+ (NSString *)pathToSaveFileInFolder:(NSString *)destinationDirectory preferredName:(NSString *)preferredName {
    NSString *finalDestination = nil;
    int retries = 0;
    do {
        NSString *name = retries > 0 ? [NSString stringWithFormat:@"%@ (%d).%@", preferredName.stringByDeletingPathExtension, retries, preferredName.pathExtension] : preferredName;
        finalDestination = [destinationDirectory stringByAppendingPathComponent:name];
        ++retries;
    } while ([[NSFileManager defaultManager] fileExistsAtPath:finalDestination]);
    return finalDestination;
}

- (id)monitorFile:(NSString *)path block:(void (^)(long))block {
    DLog(@"monitor %@", path);
    const int fileDescriptor = open(path.UTF8String, O_EVTONLY);
    if (fileDescriptor < 0) {
        RLog(@"Failed to open %@", RLogRedact(path, @"[path]"));
        return nil;
    }

    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    const unsigned long mask = (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND |
                                DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_LINK | DISPATCH_VNODE_RENAME |
                                DISPATCH_VNODE_REVOKE);
    __block dispatch_source_t source =
    dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fileDescriptor, mask, queue);
    dispatch_source_set_event_handler(source, ^{
        unsigned long flags = dispatch_source_get_data(source);
        dispatch_async(dispatch_get_main_queue(), ^{
            block(flags);
        });
    });
    dispatch_source_set_cancel_handler(source, ^(void) {
        close(fileDescriptor);
    });
    dispatch_resume(source);

    return source;
}

- (void)stopMonitoringFileWithToken:(id)token {
    if (!token) {
        return;
    }
    dispatch_source_t source = token;
    dispatch_source_cancel(source);
}

- (int)it_shmOpen:(NSString *)name
            oflag:(int)oflag
             mode:(mode_t)mode {
    return shm_open(name.UTF8String, oflag, mode);
}

@end

