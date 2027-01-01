//
//  iTermStatusBarVariableBaseComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/1/18.
//

#import "iTermExpressionParser.h"
#import "iTermStatusBarVariableBaseComponent.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermController.h"
#import "iTermSessionLauncher.h"
#import "iTermShellHistoryController.h"
#import "iTermVariableScope.h"
#import "iTermVariableReference.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSHost+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSStringITerm.h"
#import "iTermProfile.h"
#import "ProfileModel.h"
#import "iTermProfilePreferences.h"
#import "VT100RemoteHost.h"

NS_ASSUME_NONNULL_BEGIN

@implementation iTermStatusBarVariableBaseComponent {
    NSString *_path;
    iTermVariableReference *_ref;
}

- (instancetype)initWithPath:(nullable NSString *)path
               configuration:(NSDictionary *)configuration
                       scope:(nullable iTermVariableScope *)scope {
    NSMutableDictionary *mergedConfiguration = [configuration ?: @{} mutableCopy];

    if (path) {
        NSDictionary *knobValueOverrides = @{ @"path": path };
        NSDictionary *knobValues = [mergedConfiguration[iTermStatusBarComponentConfigurationKeyKnobValues] ?: @{} mutableCopy];
        knobValues = [knobValues dictionaryByMergingDictionary:knobValueOverrides];
        mergedConfiguration[iTermStatusBarComponentConfigurationKeyKnobValues] = knobValues;
    }
    
    self = [super initWithConfiguration:mergedConfiguration scope:scope];
    if (self) {
        _path = path;
        if (path) {
            _ref = [[iTermVariableReference alloc] initWithPath:path vendor:scope];
            __weak __typeof(self) weakSelf = self;
            _ref.onChangeBlock = ^{
                [weakSelf updateTextFieldIfNeeded];
            };
        }
        [self updateTextFieldIfNeeded];
    }
    return self;
}

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey,id> *)configuration
                                scope:(nullable iTermVariableScope *)scope {
    return [self initWithPath:nil configuration:configuration scope:scope];
}

- (NSString *)statusBarComponentShortDescription {
    [self doesNotRecognizeSelector:_cmd];
    return @"";
}

- (NSString *)statusBarComponentDetailedDescription {
    [self doesNotRecognizeSelector:_cmd];
    return @"";
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    [self doesNotRecognizeSelector:_cmd];
    return @"";
}

- (BOOL)statusBarComponentCanStretch {
    return YES;
}

- (nullable NSString *)fullString {
    if (!_path) {
        // A subclass made without a path, such as the job component, names no
        // variable, and the scope would find none for a nil name.
        return nil;
    }
    return [self.scope valueForVariableName:_path];
}

- (nullable NSArray<NSString *> *)stringVariants {
    return [self variantsOf:[self transformedValue:self.cached ?: @""]];
}

- (NSString *)transformedValue:(NSString *)value {
    return value;
}

- (void)updateTextFieldIfNeeded {
    _cached = self.fullString;
    [super updateTextFieldIfNeeded];
}

- (NSArray<NSString *> *)variantsOf:(NSString *)string {
    if (string.length == 0) {
        return @[];
    }

    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSArray<NSString *> *parts = [string componentsSeparatedByString:@"."];
    if (parts.count > 1) {
        NSString *localname = parts.firstObject;
        if ([localname length] > 1) {
            for (NSInteger numberToOmit = 2; numberToOmit < parts.firstObject.numberOfComposedCharacters - 2; numberToOmit++) {
                [result addObject:[parts.firstObject byTruncatingComposedCharactersInCenter:numberToOmit]];
            }
            [result addObject:parts.firstObject];
        }
    }
    NSString *prev = nil;
    while (string != nil && (!prev || string.length < prev.length)) {
        [result addObject:string];
        prev = string;
        string = [self stringByCompressingString:string];
    }
    return [result copy];
}

- (nullable NSString *)stringByCompressingString:(NSString *)source {
    return nil;
}

@end

static NSString *const iTermStatusBarHostnameComponentAbbreviateLocalhost = @"abbreviate-localhost";

@implementation iTermStatusBarHostnameComponent

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey, id> *)configuration
                                scope:(nullable iTermVariableScope *)scope {
    return [super initWithPath:@"hostname" configuration:configuration scope:scope];
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    iTermStatusBarComponentKnob *abbreviateLocalhostKnob =
    [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarHostname.LocalhostReplacementLabel", nil, [NSBundle mainBundle], @"localhost replacement", @"Label for the localhost replacement text knob")
                                                      type:iTermStatusBarComponentKnobTypeText
                                               placeholder:NSLocalizedStringWithDefaultValue(@"StatusBarHostname.LocalhostReplacementPlaceholder", nil, [NSBundle mainBundle], @"Enter replacement text for localhost", @"Placeholder for the localhost replacement text field")
                                              defaultValue:@""
                                                       key:iTermStatusBarHostnameComponentAbbreviateLocalhost];
    return [@[ abbreviateLocalhostKnob ] arrayByAddingObjectsFromArray:[super statusBarComponentKnobs]];
}

- (nullable NSImage *)statusBarComponentIcon {
    return [NSImage it_cacheableImageNamed:@"StatusBarIconHost" forClass:[self class]];
}

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarHostname.ShortDescription", nil, [NSBundle mainBundle], @"Host Name", @"Short description of the host name status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarHostname.DetailedDescription", nil, [NSBundle mainBundle], @"Current host name. Requires shell integration.", @"Detailed description of the host name status bar component");
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    return @"example.com";
}

- (nullable NSArray<NSString *> *)stringVariants {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    NSString *abbreviation = [NSString castFrom:knobValues[iTermStatusBarHostnameComponentAbbreviateLocalhost]];
    if (abbreviation.length && [self onLocalhost]) {
        return @[ abbreviation ];
    }
    return [super stringVariants];
}

- (BOOL)onLocalhost {
    // Prefer the frozen locality bit; it survives a network-driven rename of
    // the local .local host that would otherwise defeat the name compare.
    NSNumber *flag = [NSNumber castFrom:[self.scope valueForVariableName:iTermVariableKeySessionIsLocalhost]];
    if (flag != nil) {
        return flag.boolValue;
    }
    return [NSHost it_hostnameIsThisMachine:self.cached];
}

- (nullable NSString *)stringByCompressingString:(NSString *)source {
    NSMutableArray<NSString *> *parts = [[source componentsSeparatedByString:@"."] mutableCopy];
    __block NSString *replacement = nil;
    NSUInteger index = [parts indexOfObjectWithOptions:NSEnumerationReverse
                                           passingTest:
                        ^BOOL(NSString * _Nonnull part, NSUInteger idx, BOOL * _Nonnull stop) {
                            replacement = [part firstComposedCharacter:nil];
                            return ![replacement isEqualToString:part];
                        }];
    if (index == NSNotFound) {
        return nil;
    }
    parts[index] = replacement ?: @"";
    return [parts componentsJoinedByString:@"."];
}

@end

@implementation iTermStatusBarUsernameComponent

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey, id> *)configuration
                                scope:(nullable iTermVariableScope *)scope {
    return [super initWithPath:@"username" configuration:configuration scope:scope];
}

+ (ProfileType)compatibleProfileTypes {
    return ProfileTypeTerminal;
}

- (nullable NSImage *)statusBarComponentIcon {
    return [NSImage it_cacheableImageNamed:@"StatusBarIconUser" forClass:[self class]];
}

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarUsername.ShortDescription", nil, [NSBundle mainBundle], @"User Name", @"Short description of the user name status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarUsername.DetailedDescription", nil, [NSBundle mainBundle], @"Current user name. Requires shell integration.", @"Detailed description of the user name status bar component");
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    return NSUserName();
}

- (CGFloat)statusBarComponentMinimumWidth {
    CGFloat full = [self widthForString:self.cached ?: @""];
    NSString *firstCharacter = [self.cached firstComposedCharacter:nil];
    if (!firstCharacter) {
        return full;
    }
    NSString *truncated = [firstCharacter stringByAppendingString:@"…"];
    CGFloat trunc = [self widthForString:truncated];
    return MIN(full, trunc);
}

- (nullable NSString *)stringForWidth:(CGFloat)width {
    return self.cached;
}

@end


@implementation iTermStatusBarWorkingDirectoryComponent {
    NSString *_home;
}

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey, id> *)configuration
                                scope:(nullable iTermVariableScope *)scope {
    _home = [NSHomeDirectory() copy];
    return [super initWithPath:@"path" configuration:configuration scope:scope];
}

- (NSString *)transformedValue:(NSString *)value {
    if (_home && [value hasPrefix:_home]) {
        return [@"~" stringByAppendingString:[value substringFromIndex:_home.length]];
    } else {
        return value;
    }
}

+ (ProfileType)compatibleProfileTypes {
    return ProfileTypeTerminal;
}

- (nullable NSImage *)statusBarComponentIcon {
    return [NSImage it_cacheableImageNamed:@"StatusBarIconFolder" forClass:[self class]];
}

- (CGFloat)statusBarComponentPreferredWidth {
    return [self clampedWidth:[super statusBarComponentPreferredWidth]];
}

+ (NSDictionary *)statusBarComponentDefaultKnobs {
    NSDictionary *fromSuper = [super statusBarComponentDefaultKnobs];
    return [fromSuper dictionaryByMergingDictionary:self.defaultMinMaxWidthKnobValues];
}

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.ShortDescription", nil, [NSBundle mainBundle], @"Current Directory", @"Short description of the current directory status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.DetailedDescription", nil, [NSBundle mainBundle], @"Current directory. Best with shell integration.", @"Detailed description of the current directory status bar component");
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    return NSHomeDirectory();
}

- (nullable NSString *)stringByCompressingString:(NSString *)source {
    NSMutableArray<NSString *> *parts = [[source componentsSeparatedByString:@"/"] mutableCopy];
    __block NSString *replacement = nil;
    NSUInteger index = [parts indexOfObjectPassingTest:^BOOL(NSString * _Nonnull part, NSUInteger idx, BOOL * _Nonnull stop) {
        replacement = [part firstComposedCharacter:nil];
        return replacement && ![replacement isEqualToString:part];
    }];
    if (index == NSNotFound) {
        return nil;
    }
    parts[index] = replacement;
    return [parts componentsJoinedByString:@"/"];
}

- (nullable NSString *)statusBarComponentCopyableString {
    return self.fullString;
}

- (nullable NSURL *)statusBarComponentProxyIconURL {
    // Called when a drag begins, so this checks that the directory exists at that moment.
    return [iTermStatusBarProxyIconImageView directoryURLForPath:self.fullString
                                                         isLocal:[[self remoteHost] isLocalhost]];
}

- (BOOL)statusBarComponentHandlesClicks {
    return YES;
}

- (BOOL)statusBarComponentIsEmpty {
    return [[self.fullString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0;
}

- (void)statusBarComponentDidClickWithView:(NSView *)view {
    [self openMenuWithView:view];
}

- (BOOL)statusBarComponentHandlesMouseDown:(NSView *)view {
    return YES;
}

- (void)statusBarComponentMouseDownWithView:(NSView *)view {
    [self openMenuWithView:view];
}

- (void)openMenuWithView:(NSView *)view {
    NSMenu *menu = [[NSMenu alloc] init];
    NSView *containingView = view.superview;

    id<VT100RemoteHostReading> remoteHost = [self remoteHost];
    for (iTermRecentDirectoryMO *directory in [[[iTermShellHistoryController sharedInstance] directoriesSortedByScoreOnHost:remoteHost] it_arrayByKeepingFirstN:10]) {
        NSString *title;
        if (directory.starred.boolValue) {
            title = [@"★ " stringByAppendingString:directory.path];
        } else {
            title = directory.path;
        }
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                      action:@selector(directorySelected:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = directory.path;
        [menu addItem:item];
    }

    NSString *currentPath = self.fullString;
    if (currentPath.length) {
        [menu addItem:[NSMenuItem separatorItem]];

        NSMenuItem *copyPath = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.CopyPath", nil, [NSBundle mainBundle], @"Copy Path", @"Menu item to copy the current path")
                                                          action:@selector(copyCurrentPath:)
                                                   keyEquivalent:@""];
        copyPath.target = self;
        [menu addItem:copyPath];

        NSMenuItem *copyBasename = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.CopyFolderName", nil, [NSBundle mainBundle], @"Copy Folder Name", @"Menu item to copy the current folder name")
                                                              action:@selector(copyCurrentBasename:)
                                                       keyEquivalent:@""];
        copyBasename.target = self;
        [menu addItem:copyBasename];

        NSMenuItem *openInFinder = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.RevealInFinder", nil, [NSBundle mainBundle], @"Reveal in Finder", @"Menu item to reveal the current directory in Finder")
                                                              action:@selector(openCurrentPathInFinder:)
                                                       keyEquivalent:@""];
        openInFinder.target = self;
        [menu addItem:openInFinder];

        [menu addItem:[NSMenuItem separatorItem]];

        NSMenuItem *openInNewWindow = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.NewSessionHereInNewWindow", nil, [NSBundle mainBundle], @"New Session Here in New Window", @"Menu item to open a new session in the current directory in a new window")
                                                                 action:@selector(openCurrentPathInNewWindow:)
                                                          keyEquivalent:@""];
        openInNewWindow.target = self;
        [menu addItem:openInNewWindow];

        NSMenuItem *openInNewTab = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusBarWorkingDirectory.NewSessionHereInNewTab", nil, [NSBundle mainBundle], @"New Session Here in New Tab", @"Menu item to open a new session in the current directory in a new tab")
                                                              action:@selector(openCurrentPathInNewTab:)
                                                       keyEquivalent:@""];
        openInNewTab.target = self;
        [menu addItem:openInNewTab];
    }

    [menu popUpMenuPositioningItem:menu.itemArray.firstObject atLocation:NSMakePoint(0, 0) inView:containingView];
}

- (void)directorySelected:(NSMenuItem *)sender {
    NSString *path = sender.representedObject;
    [self.delegate statusBarComponent:self
                          // Localization unneeded
                          writeString:[NSString stringWithFormat:@"cd %@", [path stringWithEscapedShellCharactersIncludingNewlines:YES]]];
}

- (id<VT100RemoteHostReading>)remoteHost {
    // Carry the published locality so isLocalhost (used for path completion)
    // survives a local hostname change instead of falling back to a name compare.
    const VT100RemoteHostLocality locality =
        [VT100RemoteHost localityForIsLocalhostVariableValue:[self.scope valueForVariableName:iTermVariableKeySessionIsLocalhost]];
    VT100RemoteHost *result = [[VT100RemoteHost alloc] initWithUsername:[self.scope valueForVariableName:iTermVariableKeySessionUsername]
                                                               hostname:[self.scope valueForVariableName:iTermVariableKeySessionHostname]
                                                               locality:locality];
    return result;
}

- (void)copyCurrentPath:(NSMenuItem *)sender {
    NSString *path = self.fullString;
    if (path.length) {
        [[NSPasteboard generalPasteboard] clearContents];
        [[NSPasteboard generalPasteboard] setString:path forType:NSPasteboardTypeString];
    }
}

- (void)copyCurrentBasename:(NSMenuItem *)sender {
    NSString *path = self.fullString;
    if (path.length) {
        [[NSPasteboard generalPasteboard] clearContents];
        [[NSPasteboard generalPasteboard] setString:[path lastPathComponent] forType:NSPasteboardTypeString];
    }
}

- (void)openCurrentPathInFinder:(NSMenuItem *)sender {
    NSString *path = self.fullString;
    if (path.length) {
        [[NSWorkspace sharedWorkspace] selectFile:nil inFileViewerRootedAtPath:path];
    }
}

- (void)openCurrentPathInNewWindow:(NSMenuItem *)sender {
    [self launchSessionWithPath:self.fullString style:iTermOpenStyleWindow terminal:nil];
}

- (void)openCurrentPathInNewTab:(NSMenuItem *)sender {
    NSString *path = self.fullString;
    PseudoTerminal *currentTerminal = [[iTermController sharedInstance] currentTerminal];
    if (currentTerminal) {
        [self launchSessionWithPath:path style:iTermOpenStyleTab terminal:currentTerminal];
    } else {
        [self launchSessionWithPath:path style:iTermOpenStyleWindow terminal:nil];
    }
}

- (void)launchSessionWithPath:(NSString *)path
                        style:(iTermOpenStyle)style
                     terminal:(nullable PseudoTerminal *)terminal {
    if (!path.length) {
        return;
    }
    MutableProfile *profile = [[[ProfileModel sharedInstance] defaultBookmark] mutableCopy];
    if (!profile) {
        return;
    }
    // This setting is an interpolated string but the path should be taken literally.
    profile[KEY_WORKING_DIRECTORY] = [iTermExpressionParser directoryForLiteralPath:path];
    profile[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue;
    [iTermSessionLauncher launchBookmark:profile
                              inTerminal:terminal
                                   style:style
                                 withURL:nil
                        hotkeyWindowType:iTermHotkeyWindowTypeNone
                                 makeKey:YES
                             canActivate:YES
                      respectTabbingMode:NO
                                   index:nil
                                 command:nil
                             makeSession:nil
                          didMakeSession:nil
                              completion:nil];
}

@end

NS_ASSUME_NONNULL_END
