//
//  iTermRecordingCodec.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/8/18.
//

#import "iTermRecordingCodec.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermController.h"
#import "iTermSavePanel.h"
#import "iTermSessionLauncher.h"
#import "iTermWarning.h"
#import "NSData+iTerm.h"
#import "NSData+GZIP.h"
#import "NSObject+iTerm.h"
#import "PTYSession.h"
#import "PseudoTerminal.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation iTermRecordingCodec

+ (void)loadRecording {
    iTermOpenPanel *panel = [[iTermOpenPanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"itr"] ];
    panel.preferredSSHIdentity = [SSHIdentity localhost];
    [panel beginWithFallback:^(NSModalResponse response, NSArray<NSURL *> *urls) {
        if (response == NSModalResponseOK) {
            [self loadRecording:urls.firstObject];
        }
    }];
}

+ (void)loadRecording:(NSURL *)url {
    NSError *error = nil;
    NSData *gzipped = [NSData dataWithContentsOfURL:url options:0 error:&error];
    if (!gzipped) {
        [iTermWarning showWarningWithTitle:error.localizedDescription ?: NSLocalizedStringWithDefaultValue(@"RecordingCodec.UnknownError", nil, [NSBundle mainBundle], @"Unknown error", @"Fallback warning title when the error has no description")
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:@"RecordingMalformed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"RecordingCodec.EnvelopeMalformedHeading", nil, [NSBundle mainBundle], @"Could not read the file: its envelope was malformed.", @"Heading of the warning shown when a recording file envelope is malformed")
                                    window:nil];
        return;
    }

    NSData *data = [gzipped gunzippedData];
    if (!data) {
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.DecompressionFailed", nil, [NSBundle mainBundle], @"Could not read the file: decompression failed.", @"Warning title shown when a recording file could not be decompressed")
                                   actions:@[ iTermLocalizedOK() ]
                                identifier:@"RecordingMalformed"
                               silenceable:kiTermWarningTypePersistent
                                    window:nil];
        return;
    }
    // I don't know why, but if you only give it a dictionary it fails to
    // decode. I find it hard to believe that keyed unarchiver would still have
    // a bug like this, but I can't come up with a better explanation :(
    NSDictionary *dict = [data it_unarchivedObjectOfClasses:@[ [NSDictionary class], [NSArray class] ]];
    if (![dict isKindOfClass:[NSDictionary class]]) {
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.UnarchivingFailed", nil, [NSBundle mainBundle], @"Could not read the file: unarchiving decompressed data failed.", @"Warning title shown when a recording file could not be unarchived")
                                   actions:@[ iTermLocalizedOK() ]
                                identifier:@"RecordingMalformed"
                               silenceable:kiTermWarningTypePersistent
                                    window:nil];
        return;
    }

    // This is the outer version. It is set in [-iTermRecordingCodec exportRecording:from:to:window:].
    NSArray<NSNumber *> *supportedVersions = @[ @1, @2, @3, @4 ];
    if (![supportedVersions containsObject:dict[@"version"]]) {
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.NewerVersion", nil, [NSBundle mainBundle], @"This recording is from a newer version of iTerm2 and cannot be replayed in this version.", @"Warning title shown when a recording is from a newer iTerm2 version")
                                   actions:@[ iTermLocalizedOK() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:@"RecordingMalformed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"RecordingCodec.CantLoadHeading", nil, [NSBundle mainBundle], @"Can’t Load Recording", @"Heading of the warning shown when a recording cannot be loaded")
                                    window:nil];
        return;
    }

    NSDictionary *dvrDict = dict[@"dvr"];
    Profile *untrustedProfile = [NSDictionary castFrom:dict[@"profile"]];
    if (!dvrDict || !untrustedProfile) {
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.MissingInfo", nil, [NSBundle mainBundle], @"This recording could not be loaded because it is missing critical information.", @"Warning title shown when a recording is missing required data")
                                   actions:@[ iTermLocalizedOK() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:@"RecordingMalformed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"RecordingCodec.CantLoadHeading", nil, [NSBundle mainBundle], @"Can’t Load Recording", @"Heading of the warning shown when a recording cannot be loaded")
                                    window:nil];
        return;
    }

    // The recording may come from anyone, so keep only settings that affect
    // drawing. Its triggers, key bindings, and so on must never take effect.
    Profile *dictProfile = [iTermRecordingProfileSanitizer sanitizedProfile:untrustedProfile];
    if (![iTermSessionLauncher profileIsWellFormed:dictProfile]) {
        return;
    }

    [iTermSessionLauncher launchBookmark:dictProfile
                              inTerminal:nil
                                   style:iTermOpenStyleTab
                                 withURL:nil
                        hotkeyWindowType:iTermHotkeyWindowTypeNone
                                 makeKey:YES
                             canActivate:YES
                      respectTabbingMode:NO
                                   index:nil
                                 command:nil
                             makeSession:^(NSDictionary *profile, PseudoTerminal *windowController, void (^makeSessionCompletion)(PTYSession *)) {
        PTYSession *newSession = [[PTYSession alloc] initSynthetic:YES];
        newSession.profile = profile;
        if (![newSession.screen.dvr loadDictionary:dvrDict]) {
            [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.CouldNotLoadCorrupted", nil, [NSBundle mainBundle], @"The recording could not be loaded. It might be corrupted.", @"Warning title shown when a recording could not be loaded")
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:@"NoSyncCouldNotLoadRecording"
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"RecordingCodec.ErrorLoadingHeading", nil, [NSBundle mainBundle], @"Error Loading Recording", @"Heading of the warning shown when loading a recording fails")
                                        window:nil];
            makeSessionCompletion(nil);
            return;
        }
        [windowController setupSession:newSession withSize:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [windowController replaySession:newSession];
        });
        [windowController insertSession:newSession atIndex:0];
        makeSessionCompletion(newSession);
    }
                          didMakeSession:nil
                              completion:nil];
}

+ (void)exportRecording:(PTYSession *)session window:(NSWindow *)window {
    [self exportRecording:session
                     from:session.screen.dvr.firstTimeStamp
                       to:session.screen.dvr.lastTimeStamp
                   window:window];
}

+ (void)exportRecording:(PTYSession *)session from:(long long)from to:(long long)to window:(NSWindow *)window {
    [iTermSavePanel asyncShowWithOptions:kSavePanelOptionDefaultToLocalhost
                              identifier:@"ExportRecording"
                        initialDirectory:NSHomeDirectory()
                         defaultFilename:NSLocalizedStringWithDefaultValue(@"RecordingCodec.DefaultFilename", nil, [NSBundle mainBundle], @"Recording", @"Default filename when exporting a recording")
                        allowedFileTypes:@[ @"itr" ]
                                  window:window
                              completion:^(iTermModernSavePanel *panel, iTermSavePanel *savePanel) {
        iTermSavePanelItem *item = panel.item;
        if (item) {
            NSDictionary *dvrDict = [session.screen.dvr dictionaryValueFrom:from to:to];
            if (dvrDict) {
                NSMutableDictionary *profile = [session.profile ?: @{} mutableCopy];
                // Remove any private info that isn't visible.
                [profile removeObjectForKey:KEY_NAME];
                [profile removeObjectForKey:iTermSubstitutedProfileName.profileKey];
                [profile removeObjectForKey:KEY_COMMAND_LINE];
                [profile removeObjectsForKeys:@[ KEY_NAME, KEY_COMMAND_LINE, KEY_WORKING_DIRECTORY, KEY_AUTOLOG,
                                                 KEY_ARCHIVE, KEY_ARCHIVEDIR,
                                                 KEY_LOGGING_STYLE, KEY_DESCRIPTION,
                                                 KEY_INITIAL_TEXT, KEY_TAGS, KEY_TITLE_COMPONENTS,
                                                 KEY_ORIGINAL_GUID,
                                                 KEY_AWDS_WIN_DIRECTORY, KEY_AWDS_TAB_DIRECTORY,
                                                 KEY_AWDS_PANE_DIRECTORY, KEY_LOGDIR, KEY_LOG_FILENAME_FORMAT, KEY_SHOW_STATUS_BAR,
                                                 KEY_STATUS_BAR_LAYOUT, KEY_HAS_HOTKEY, KEY_TRIGGERS, KEY_TRIGGERS_USE_INTERPOLATED_STRINGS,
                                                 KEY_SMART_SELECTION_ACTIONS_USE_INTERPOLATED_STRINGS,
                                                 KEY_SMART_SELECTION_RULES, KEY_SEMANTIC_HISTORY,
                                                 KEY_BOUND_HOSTS, KEY_DYNAMIC_PROFILE_PARENT_NAME,
                                                 KEY_DYNAMIC_PROFILE_PARENT_GUID,
                                                 KEY_DYNAMIC_PROFILE_FILENAME, KEY_DYNAMIC_PROFILE_REWRITABLE,
                                                 KEY_DYNAMIC_PROFILE, KEY_BINDINGS ]];

                // Make sure the GUID doesn't match an existing one.
                profile[KEY_GUID] = [[NSUUID UUID] UUIDString];

                // Version 2 added per-line metadata.
                // Version 3 moved URL codes into external attributes.
                // Version 4 changed the private use area for DWC_RIGHT and friends to 0x001.
                NSDictionary *dict = @{ @"dvr": dvrDict,
                                        @"profile": profile,
                                        @"version": @4 };

                NSData *dictData = [[NSData it_dataWithArchivedObject:dict] gzippedData];
                [dictData writeToSaveItem:item completionHandler:^(NSError *error) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (error) {
                            [iTermWarning showWarningWithTitle:error.localizedDescription
                                                       actions:@[ iTermLocalizedOK() ]
                                                     accessory:nil
                                                    identifier:@"ErrorSavingRecording"
                                                   silenceable:kiTermWarningTypePersistent
                                                       heading:NSLocalizedStringWithDefaultValue(@"RecordingCodec.CouldNotSaveHeading", nil, [NSBundle mainBundle], @"The recording could not be saved.", @"Heading of the warning shown when saving a recording fails")
                                                        window:nil];
                        }
                    });
                }];
            } else {
                [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RecordingCodec.ErrorEncoding", nil, [NSBundle mainBundle], @"Error encoding recording.", @"Warning title shown when a recording could not be encoded for export")
                                           actions:@[ iTermLocalizedOK() ]
                                        identifier:@"ErrorSavingRecording"
                                       silenceable:kiTermWarningTypePersistent
                                            window:nil];
            }
        }
    }];
}

@end
