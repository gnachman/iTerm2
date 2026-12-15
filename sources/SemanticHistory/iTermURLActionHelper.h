//
//  iTermURLActionHelper.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/19.
//

#import <Cocoa/Cocoa.h>

#import "iTermOpenStyle.h"
#import "ProfileModel.h"
#import "VT100GridTypes.h"

NS_ASSUME_NONNULL_BEGIN

@protocol iTermCancelable;
@protocol iTermImageInfoReading;
@protocol iTermObject;
@class iTermSelection;
@class iTermSemanticHistoryController;
@class iTermTextExtractor;
@class iTermURLActionHelper;
@class iTermVariableScope;
@class Profile;
@class SCPPath;
@class SmartMatch;
@class URLAction;
@protocol VT100RemoteHostReading;
@protocol VT100ScreenMarkReading;

@protocol iTermURLActionHelperDelegate<NSObject>
- (BOOL)urlActionHelperShouldIgnoreHardNewlines:(iTermURLActionHelper *)helper;
// nil when no image is at coord.
- (nullable id<iTermImageInfoReading>)urlActionHelper:(iTermURLActionHelper *)helper imageInfoAt:(VT100GridCoord)coord;
- (iTermTextExtractor *)urlActionHelperNewTextExtractor:(iTermURLActionHelper *)helper;
- (void)urlActionHelper:(iTermURLActionHelper *)helper workingDirectoryOnLine:(int)line completion:(void (^)(NSString *workingDirectory))completion;

- (SCPPath *)urlActionHelper:(iTermURLActionHelper *)helper
       secureCopyPathForFile:(NSString *)path onLine:(int)line;

- (VT100GridCoord)urlActionHelper:(iTermURLActionHelper *)helper
                    coordForEvent:(NSEvent *)event
         allowRightMarginOverflow:(BOOL)allowRightMarginOverflow;

- (VT100GridAbsCoord)urlActionHelper:(iTermURLActionHelper *)helper
                    absCoordForEvent:(NSEvent *)event
            allowRightMarginOverflow:(BOOL)allowRightMarginOverflow;

- (long long)urlActionTotalScrollbackOverflow:(iTermURLActionHelper *)helper;

- (id<VT100RemoteHostReading>)urlActionHelper:(iTermURLActionHelper *)helper remoteHostOnLine:(int)line;

- (NSDictionary<NSNumber *, NSString *> *)urlActionHelperSmartSelectionActionSelectorDictionary:(iTermURLActionHelper *)helper;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)urlActionHelperSmartSelectionRules:(iTermURLActionHelper *)helper;
- (void)urlActionHelper:(iTermURLActionHelper *)helper startSecureCopyDownload:(SCPPath *)path;
- (NSDictionary *)urlActionHelperAttributes:(iTermURLActionHelper *)helper;
- (NSPoint)urlActionHelper:(iTermURLActionHelper *)helper pointForCoord:(VT100GridCoord)coord;
- (NSScreen *)urlActionHelperScreen:(iTermURLActionHelper *)helper;
- (CGFloat)urlActionHelperLineHeight:(iTermURLActionHelper *)helper;
- (void)urlActionHelper:(iTermURLActionHelper *)helper
launchProfileInCurrentTerminal:(Profile *)profile
                withURL:(NSURL *)url
                  style:(iTermOpenStyle)style;
- (iTermVariableScope *)urlActionHelperScope:(iTermURLActionHelper *)helper;
- (id<iTermObject>)urlActionHelperOwner:(iTermURLActionHelper *)helper;
- (NSString * _Nullable)urlActionHelperShell:(iTermURLActionHelper *)helper;
- (void)urlActionHelperCopySelectionIfNeeded:(iTermURLActionHelper *)helper;
- (iTermSelection *)urlActionHelperSelection:(iTermURLActionHelper *)helper;
- (void)urlActionHelperShowCommandInfoForMark:(id<VT100ScreenMarkReading>)mark coord:(VT100GridCoord)coord;
- (NSWindow * _Nullable)urlActionHelperWindow;
@end

@interface iTermURLActionHelper : NSObject
@property (nonatomic, weak) id<iTermURLActionHelperDelegate> delegate;
@property (nonatomic, strong, readonly) iTermSemanticHistoryController *semanticHistoryController;
@property (nonatomic, weak) id smartSelectionActionTarget;

- (instancetype)initWithSemanticHistoryController:(iTermSemanticHistoryController *)semanticHistoryController NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (BOOL)ignoreHardNewlinesInURLs;

- (id<iTermCancelable>)urlActionForClickAtCoord:(VT100GridCoord)coord
                                     completion:(void (^)(URLAction * _Nullable))completion;

// Synchronously returns the URL under `coord` (with hard newlines stitched out of
// wrapped URLs, per the ignore-hard-newlines behavior) suitable for copying to the
// pasteboard, or nil if there is no unambiguous URL there. Unlike the ⌘-click
// detection above, this does not probe the filesystem, so it only recognizes text
// that explicitly carries a URL scheme (e.g. https://…). Safe to call while building
// a context menu.
- (NSURL * _Nullable)urlForCopyAtCoord:(VT100GridCoord)coord;

// Synchronously returns the action for the OSC 8 hyperlink under the visual `coord`, covering the
// whole link, or nil when there is none, an image is there, or a shell prompt is there (⌘-click
// prefers both over the link). It reads only cell attributes and marks, with
// no semantic history, smart selection or filesystem work, so it is cheap enough for every mouse
// move. The action has no working directory.
- (URLAction * _Nullable)hypertextLinkActionAtCoord:(VT100GridCoord)coord;

- (id<iTermCancelable> _Nullable)urlActionForClickAtCoord:(VT100GridCoord)coord
                                   respectingHardNewlines:(BOOL)respectHardNewlines
                                                alternate:(BOOL)alternate
                                               completion:(void (^)(URLAction * _Nullable))completion;

- (void)openTargetWithEvent:(NSEvent *)event
               inBackground:(BOOL)openInBackground
                      style:(iTermOpenStyle)style
   smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly;

// Opens the URL found in aURLString, if any app can open it. With guessScheme, scheme-less
// text like example.com/path gets the default scheme the way ⌘-click guesses it.
- (void)findUrlInString:(NSString *)aURLString
    andOpenInBackground:(BOOL)background
                  style:(iTermOpenStyle)style
         guessingScheme:(BOOL)guessScheme;

- (void)downloadFileAtSecureCopyPath:(SCPPath *)scpPath
                         displayName:(NSString *)name
                      locationInView:(VT100GridCoordRange)range;

- (SmartMatch * _Nullable)smartSelectAtAbsoluteCoord:(VT100GridAbsCoord)coord
                                                  to:(VT100GridAbsWindowedRange *)rangePtr
                                    ignoringNewlines:(BOOL)ignoringNewlines
                                      actionRequired:(BOOL)actionRequired
                                     respectDividers:(BOOL)respectDividers;

- (void)smartSelectWithEvent:(NSEvent *)event;

- (void)smartSelectAndMaybeCopyWithEvent:(NSEvent *)event
                        ignoringNewlines:(BOOL)ignoringNewlines;

- (void)openSemanticHistoryPath:(NSString *)path
                  orRawFilename:(NSString *)rawFileName
                       fragment:(NSString * _Nullable)fragment
                         target:(NSString * _Nullable)target
               workingDirectory:(NSString *)workingDirectory
                     lineNumber:(NSString *)lineNumber
                   columnNumber:(NSString *)columnNumber
                         prefix:(NSString *)prefix
                         suffix:(NSString *)suffix
                     completion:(void (^)(BOOL ok))completion;

@end

NS_ASSUME_NONNULL_END
