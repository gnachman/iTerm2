//
//  TriggerController.m
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

#import "TriggerController.h"

#import "AlertTrigger.h"
#import "BounceTrigger.h"
#import "CoprocessTrigger.h"
#import "DebugLogging.h"
#import "FutureMethods.h"
#import "iTermAddTriggerViewController.h"
#import "iTermUserNotificationTrigger.h"
#import "HighlightTrigger.h"
#import "ITAddressBookMgr.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTermHighlightLineTrigger.h"
#import "iTermProfilePreferences.h"
#import "iTermRPCTrigger.h"
#import "iTerm2SharedARC-Swift.h"
#import "MarkTrigger.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSIndexSet+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "iTermWarning.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "PasswordTrigger.h"
#import "ProfileModel.h"
#import "ScriptTrigger.h"
#import "iTermHyperlinkTrigger.h"
#import "Trigger.h"
#import <ColorPicker/ColorPicker.h>

static NSString *const kiTermTriggerControllerPasteboardType =
    @"kiTermTriggerControllerPasteboardType";

static NSString *const kRegexColumnIdentifier = @"kRegexColumnIdentifier";
static NSString *const kParameterColumnIdentifier = @"kParameterColumnIdentifier";
NSString *const kTextColorWellIdentifier = @"kTextColorWellIdentifier";
NSString *const kBackgroundColorWellIdentifier = @"kBackgroundColorWellIdentifier";
NSString *const kTwoPraramNameColumnIdentifier = @"kTwoPraramNameColumnIdentifier";
NSString *const kTwoPraramValueColumnIdentifier = @"kTwoPraramValueColumnIdentifier";
NSString *const kStatusTextComboBoxIdentifier = @"kStatusTextComboBoxIdentifier";

@protocol iTermTriggersPanelViewDelegate
- (void)viewDidChangeEffectiveAppearance;
@end

@interface iTermTriggersPanelView: NSView
@property (nonatomic, weak) IBOutlet id<iTermTriggersPanelViewDelegate> delegate;
@end

@implementation iTermTriggersPanelView
- (void)viewDidChangeEffectiveAppearance {
    [self.delegate viewDidChangeEffectiveAppearance];
}
@end

@interface iTermTwoStringView: NSTableCellView<iTermOptionallyBordered>
- (instancetype)initWithFirst:(NSView *)first second:(NSView *)second;
@end

@implementation iTermTwoStringView {
    NSView *_first;
    NSView *_second;
}

- (instancetype)initWithFirst:(NSView *)first second:(NSView *)second {
    self = [super init];
    if (self) {
        [self addSubview:first];
        [self addSubview:second];
        _first = first;
        _second = second;
        self.autoresizesSubviews = NO;
        [self layoutSubviews];
    }
    return self;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [self layoutSubviews];
}

// For reasons I cannot scrute, resizeSubviewsWithOldSize: doesn't get called but this does.
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self layoutSubviews];
}

- (void)layoutSubviews {
    const CGFloat margin = 5;
    const CGFloat width = (NSWidth(self.bounds) - margin) / 2;
    const CGFloat height = NSHeight(self.bounds);
    _first.frame = NSMakeRect(0, 0, width, height);
    _second.frame = NSMakeRect(NSMaxX(_first.frame) + margin, 0, width, height);
}

- (void)setOptionalBorderEnabled:(BOOL)enabled {
    if ([_first conformsToProtocol:@protocol(iTermOptionallyBordered)]) {
        [(id<iTermOptionallyBordered>)_first setOptionalBorderEnabled:enabled];
    }
    if ([_second conformsToProtocol:@protocol(iTermOptionallyBordered)]) {
        [(id<iTermOptionallyBordered>)_second setOptionalBorderEnabled:enabled];
    }
}

@end


// This is a color well that continues to work after it's removed from the view
// hierarchy. NSTableView likes to randomly remove its views, so a regular
// CPKColorWell won't work properly. A popover gets angry if its presenting
// view is not in the view hierarchy while it's opening, and unfortunately
// merely opening a popover triggers the table view to reload some of its views
// (at least sometimes, on OS 10.10).
@interface iTermColorWell : CPKColorWell
@end

@implementation iTermColorWell

- (NSRect)presentationRect {
    NSScrollView *scrollView = [self enclosingScrollView];
    return [scrollView convertRect:self.bounds fromView:self];
}

- (NSView *)presentingView {
    return [self enclosingScrollView];
}

@end

@interface TriggerController() <iTermTriggerParameterController, iTermTriggerDelegate, iTermTriggersPanelViewDelegate>
// Keeps the color well whose popover is currently open from getting
// deallocated. It may get removed from the view hierarchy but we need it to
// continue existing so we can get the color out of it.
@property(nonatomic, strong) iTermColorWell *activeWell;
@end

@implementation TriggerController {
    NSArray *_triggers;
    id _parameterDelegate;

    IBOutlet NSTableView *_tableView;
    IBOutlet NSTableColumn *_regexColumn;
    IBOutlet NSTableColumn *_partialLineColumn;
    IBOutlet NSTableColumn *_actionColumn;
    IBOutlet NSTableColumn *_parametersColumn;
    IBOutlet NSTableColumn *_enabledColumn;
    IBOutlet NSButton *_removeTriggerButton;
    IBOutlet NSButton *_interpolatedStringParameters;
    IBOutlet NSButton *_updateProfileButton;
    IBOutlet NSButton *_shareButton;
    iTermAddTriggerViewController *_detailViewController;
    IBOutlet NSView *_detailViewContainer;
    IBOutlet NSTextField *_noTriggerSelected;
    NSArray *_cached;
}

- (instancetype)init {
    return [self initInBrowserMode:NO];
}

- (instancetype)initInBrowserMode:(BOOL)browserMode {
    self = [self initWithWindowNibName:@"iTermTriggersPanel"];
    if (self) {
        _browserMode = browserMode;
        [self loadTriggers];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reloadAllProfiles:)
                                                     name:kReloadAllProfiles
                                                   object:nil];
    }
    return self;
}

- (void)setBrowserMode:(BOOL)browserMode {
    if (_browserMode == browserMode) {
        return;
    }
    _browserMode = browserMode;
    [self loadTriggers];

    // Recreate the detail view controller with the correct browser mode
    if (_detailViewController) {
        [_detailViewController.view removeFromSuperview];
        [self createDetailViewController];
        
        // Update the detail view if a trigger is selected
        [self updateDetailViewController];
    }
}

- (void)loadTriggers {
    NSMutableArray *triggers = [NSMutableArray array];
    for (Class class in [self.class triggerClassesForTerminal:!_browserMode]) {
        [triggers addObject:[[class alloc] init]];
    }
    for (Trigger *trigger in triggers) {
        trigger.delegate = self;
    }
    _triggers = triggers;
}

- (void)createDetailViewController {
    // Remove old view controller if it exists
    if (_detailViewController) {
        [_detailViewController.view removeFromSuperview];
        _detailViewController = nil;
    }
    
    _detailViewController = [[iTermAddTriggerViewController alloc] initWithName:@""
                                                                      matchType:_browserMode ? iTermTriggerMatchTypeURLRegex : iTermTriggerMatchTypeRegex
                                                                          regex:@""
                                                                   contentRegex:nil
                                                            interpolatedStrings:[iTermProfilePreferences boolForKey:KEY_TRIGGERS_USE_INTERPOLATED_STRINGS inProfile:[self bookmark]]
                                                               defaultTextColor:[NSColor colorWithDisplayP3Red:1 green:1 blue:1 alpha:0]
                                                         defaultBackgroundColor:[NSColor colorWithDisplayP3Red:1 green:0 blue:0 alpha:1]
                                                                    browserMode:_browserMode
                                                                     completion:^(NSDictionary *ignore, BOOL ignore2) {}];
    
    // Only proceed if we have a container view
    if (_detailViewContainer) {
        [_detailViewContainer addSubview:_detailViewController.view];
        
        // Use auto layout constraints instead of manual frame setting
        _detailViewController.view.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [_detailViewController.view.topAnchor constraintEqualToAnchor:_detailViewContainer.topAnchor],
            [_detailViewController.view.leadingAnchor constraintEqualToAnchor:_detailViewContainer.leadingAnchor],
            [_detailViewController.view.trailingAnchor constraintEqualToAnchor:_detailViewContainer.trailingAnchor],
            [_detailViewController.view.bottomAnchor constraintEqualToAnchor:_detailViewContainer.bottomAnchor]
        ]];
    }
    [_detailViewController removeOkCancel];
    
    __weak __typeof(self) weakSelf = self;
    _detailViewController.didChange = ^{
        [weakSelf detailViewControllerDidChange];
    };
}

+ (NSArray<Class> *)triggerClassesForTerminal:(BOOL)terminal {
    NSArray *allClasses;
    if (terminal) {
        allClasses = @[
            [AlertTrigger class],
            [AnnotateTrigger class],
            [BellTrigger class],
            [BounceTrigger class],
            [iTermRPCTrigger class],
            [CaptureTrigger class],
            [iTermBufferInputTrigger class],
            [iTermFoldTrigger class],
            [iTermInjectTrigger class],
            [iTermEnterWorkgroupTrigger class],
            [iTermExitWorkgroupTrigger class],
            [iTermHighlightLineTrigger class],
            [iTermUserNotificationTrigger class],
            [iTermSetUserVariableTrigger class],
            [iTermSetProfileBooleanTrigger class],
            [iTermShellPromptTrigger class],
            [iTermSetTitleTrigger class],
            [iTermSetNamedMarkTrigger class],
            [iTermSGRTrigger class],
            [SendTextTrigger class],
            [ScriptTrigger class],
            [CoprocessTrigger class],
            [MuteCoprocessTrigger class],
            [HighlightTrigger class],
            [MarkTrigger class],
            [PasswordTrigger class],
            [iTermHyperlinkTrigger class],
            [SetDirectoryTrigger class],
            [SetHostnameTrigger class],
            [StopTrigger class],
            [iTermSetTabStatusTrigger class] ];
    } else {
        allClasses = @[ [ReaderModeBrowserTrigger class],
                        [HighlightBrowserTrigger class],
                        [HyperlinkBrowserTrigger class],
                        [ReloadBrowserTrigger class],
                        [InjectJavascriptURLTrigger class],
                        [InjectJavascriptContentTrigger class],
                        [iTermEnterWorkgroupBrowserTrigger class],
                        [iTermExitWorkgroupBrowserTrigger class]];
    }
    return [allClasses sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
                  return [[obj1 title] compare:[obj2 title]];
              }];
}

- (void)awakeFromNib {
    [_tableView registerForDraggedTypes:@[ kiTermTriggerControllerPasteboardType ]];
    _tableView.doubleAction = @selector(doubleClick:);
    _tableView.target = self;
    _tableView.rowHeight = 21;
    [self updateCopyToProfileButtonVisibility];
    [self updateUseInterpolatedStringParametersState];
    [self updateShareButtonEnabled];
}

- (void)updateShareButtonEnabled {
    _shareButton.enabled = _tableView.selectedRowIndexes.count > 0;
}

- (void)setDelegate:(id<TriggerDelegate>)delegate {
    _delegate = delegate;
    [self updateCopyToProfileButtonVisibility];
}

- (BOOL)sharedProfileTriggersDifferFromMine {
    if ([[ProfileModel sharedInstance] bookmarkWithGuid:self.guid] != nil) {
        return NO;
    }
    NSString *originalGUID = self.bookmark[KEY_ORIGINAL_GUID];
    if (!originalGUID) {
        return NO;
    }
    Profile *sharedProfile = [[ProfileModel sharedInstance] bookmarkWithGuid:originalGUID];
    if (!sharedProfile) {
        return NO;
    }
    NSArray *sharedTriggers = sharedProfile[KEY_TRIGGERS];
    NSArray *myTriggers = [self triggerDictionariesForCurrentProfile];
    if (![sharedTriggers isEqual:myTriggers]) {
        return YES;
    }

    if ([iTermProfilePreferences boolForKey:KEY_TRIGGERS_USE_INTERPOLATED_STRINGS inProfile:sharedProfile] !=
        [iTermProfilePreferences boolForKey:KEY_TRIGGERS_USE_INTERPOLATED_STRINGS inProfile:self.bookmark]) {
        return YES;
    }
    return NO;
}

- (void)updateCopyToProfileButtonVisibility {
    if (self.delegate) {
        _updateProfileButton.hidden = ![self.delegate respondsToSelector:@selector(triggersCopyToProfile)];
        _updateProfileButton.enabled = [self sharedProfileTriggersDifferFromMine];
    }
}

- (void)windowWillOpen {
    for (Trigger *trigger in _triggers) {
        [trigger reloadData];
    }
    [self updateDetailViewController];
}

- (void)reloadData {
    [_tableView reloadData];
    [self tableViewSelectionDidChange:nil];
}

- (int)numberOfTriggers {
    return [[self.class triggerClassesForTerminal:!self.browserMode] count];
}

- (int)indexOfAction:(NSString *)action {
    int n = [self numberOfTriggers];
    NSArray *classes = [self.class triggerClassesForTerminal:!self.browserMode];
    for (int i = 0; i < n; i++) {
        NSString *className = NSStringFromClass(classes[i]);
        if ([className isEqualToString:action]) {
            return i;
        }
        Class theClass = NSClassFromString(className);
        if ([[theClass synonyms] containsObject:action]) {
            return i;
        }
    }
    return -1;
}

// Index in triggerClasses of an object of class "c"
- (NSInteger)indexOfTriggerClass:(Class)c {
    NSArray *classes = [self.class triggerClassesForTerminal:!self.browserMode];
    for (int i = 0; i < classes.count; i++) {
        if (classes[i] == c) {
            return i;
        }
    }
    return -1;
}

- (Trigger *)triggerWithAction:(NSString *)action {
    int i = [self indexOfAction:action];
    if (i == -1) {
        return nil;
    }
    return _triggers[i];
}

- (Profile *)bookmark {
    Profile* bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:self.guid];
    if (!bookmark) {
        bookmark = [[ProfileModel sessionsInstance] bookmarkWithGuid:self.guid];
    }
    return bookmark;
}

- (NSArray *)triggerDictionariesForCurrentProfile {
    Profile *bookmark = [self bookmark];
    NSArray *triggers = [bookmark objectForKey:KEY_TRIGGERS];
    _cached = triggers ? [triggers copy] : [NSArray array];
    return _cached;
}

- (void)setTriggerDictionary:(NSDictionary *)triggerDictionary
                      forRow:(NSInteger)rowIndex
                  reloadData:(BOOL)shouldReload {
    if (shouldReload) {
        // Stop editing. A reload while editing crashes.
        [self reloadData];
    }
    NSMutableArray *triggerDictionaries = [[self triggerDictionariesForCurrentProfile] mutableCopy];
    if (rowIndex < 0) {
        assert(triggerDictionary);
        [triggerDictionaries addObject:triggerDictionary];
    } else {
        if (triggerDictionary) {
            [triggerDictionaries replaceObjectAtIndex:rowIndex withObject:triggerDictionary];
        } else {
            [triggerDictionaries removeObjectAtIndex:rowIndex];
        }
    }
    // Update _cached so that a reloadAllProfiles: notification due to this call won't make us reload the whole table.
    _cached = triggerDictionaries;
    [_delegate triggerChanged:self newValue:triggerDictionaries];
    if (shouldReload) {
        [self reloadData];
    }
    const NSInteger row = rowIndex >= 0 ? rowIndex : triggerDictionary.count - 1;
    NSIndexSet *selection = [NSIndexSet indexSetWithIndex:row];
    if (![[_tableView selectedRowIndexes] isEqual:selection]) {
        [_tableView selectRowIndexes:selection byExtendingSelection:NO];
    }
    if (shouldReload) {
        [self updateDetailViewController];
    } else if (rowIndex >= 0) {
        NSIndexSet *rowIndexes = [NSIndexSet indexSetWithIndex:rowIndex];
        [_tableView reloadDataForRowIndexes:rowIndexes columnIndexes:[NSIndexSet indexSetWithIndex:0]];
        [_tableView noteHeightOfRowsWithIndexesChanged:rowIndexes];
    }
}

- (void)moveTriggerOnRow:(int)sourceRow toRow:(int)destinationRow {
    NSMutableArray *triggerDictionaries = [[self triggerDictionariesForCurrentProfile] mutableCopy];
    if (destinationRow > sourceRow) {
        --destinationRow;
    }
    NSDictionary *temp = triggerDictionaries[sourceRow];
    [triggerDictionaries removeObjectAtIndex:sourceRow];
    [triggerDictionaries insertObject:temp atIndex:destinationRow];
    [_delegate triggerChanged:self newValue:triggerDictionaries];
    [self reloadData];
}

- (BOOL)actionTakesParameter:(NSString *)action {
    return [[self triggerWithAction:action] takesParameter];
}

- (NSDictionary *)defaultTriggerDictionary {
    int index;
    if (_browserMode) {
        index = 0;
    } else {
        index = [self indexOfTriggerClass:[BounceTrigger class]];
    }
    Trigger *trigger = _triggers[index];
    return @{ kTriggerRegexKey: @"",
              kTriggerActionKey: [trigger action] };
}

- (void)setGuid:(NSString *)guid {
    if ([guid isEqual:_guid]) {
        return;
    }
    _guid = [guid copy];
    [self reloadData];
    [self updateUseInterpolatedStringParametersState];
}

- (void)updateUseInterpolatedStringParametersState {
    const BOOL interpolated = [iTermProfilePreferences boolForKey:KEY_TRIGGERS_USE_INTERPOLATED_STRINGS inProfile:[self bookmark]];
    _interpolatedStringParameters.state = interpolated ? NSControlStateValueOn : NSControlStateValueOff;
    // The trigger editor outlives a change of profile, or of this setting.
    [_detailViewController setInterpolatedStrings:interpolated];
}

+ (NSTextField *)labelWithString:(NSString *)string origin:(NSPoint)origin {
    NSTextField *textField = [[NSTextField alloc] initWithFrame:NSMakeRect(origin.x,
                                                                           origin.y,
                                                                           0,
                                                                           0)];
    [textField setBezeled:NO];
    [textField setDrawsBackground:NO];
    [textField setEditable:NO];
    [textField setSelectable:NO];
    textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    textField.textColor = [NSColor textColor];
    textField.stringValue = string;
    [textField sizeToFit];

    return textField;
}

- (void)viewDidChangeEffectiveAppearance {
    [self reloadData];
}

- (void)reloadAllProfiles:(NSNotification *)notification {
    if (_cached) {
        NSArray *currentTriggers = self.bookmark[KEY_TRIGGERS] ?: @[];
        const BOOL wasEqual = [_cached isEqual:currentTriggers];
        _cached = [currentTriggers copy];
        if (!wasEqual) {
            [self reloadData];
        }
    }
    [self updateUseInterpolatedStringParametersState];
}

- (NSString *)jsonForTriggerAtIndex:(NSInteger)i {
    NSDictionary *dict = self.triggerDictionariesForCurrentProfile[i];
    return [NSJSONSerialization it_jsonStringForObject:dict];
}

- (NSURL *)urlForSelectedTriggers {
    NSArray<NSString *> *parts = [_tableView.selectedRowIndexes.it_array mapWithBlock:^id _Nullable(NSNumber *indexNumber) {
        return [self jsonForTriggerAtIndex:indexNumber.integerValue];
    }];
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.scheme = @"iterm2";
    components.path = @"triggers";
    components.queryItems = [parts mapWithBlock:^id _Nullable(NSString *part) {
        return [[NSURLQueryItem alloc] initWithName:part value:nil];
    }];
    return components.URL;
}

+ (void)importTriggersFromURL:(NSURL *)url {
    NSURLComponents *components = [[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO];
    NSArray<Trigger *> *triggers = [components.queryItems mapWithBlock:^id _Nullable(NSURLQueryItem *item) {
        if (item.value) {
            return nil;
        }
        NSString *json = item.name;
        NSDictionary *dict = [NSDictionary castFrom:[NSJSONSerialization it_objectForJsonString:json]];
        if (!dict) {
            return nil;
        }
        return [Trigger triggerFromUntrustedDict:dict];
    }];
    if (!triggers.count) {
        return;
    }
    NSArray<NSString *> *guids = [self guidsForProfilesToImportTriggersInto:triggers];
    [guids enumerateObjectsUsingBlock:^(NSString *guid, NSUInteger idx, BOOL * _Nonnull stop) {
        [self addTriggers:triggers toProfileWithGUID:guid];
    }];
    [[NSNotificationCenter defaultCenter] postNotificationName:kReloadAllProfiles object:nil];
}

+ (NSArray<Trigger *> *)triggersFromFile:(NSString *)filename window:(NSWindow *)window {
    NSError *error = nil;
    NSString *content = [NSString stringWithContentsOfFile:filename
                                                 encoding:NSUTF8StringEncoding
                                                    error:&error];
    if (!content || error) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportLoadingError", nil, [NSBundle mainBundle], @"While loading %1$@: %2$@", @"Error message when loading an imported triggers file fails; first arg is a filename, second is the error"),
                                            filename, error.localizedDescription]
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:@"NoSyncImportTriggersFailed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"Triggers.ImportFailedHeading", nil, [NSBundle mainBundle], @"Import Failed", @"Heading of the warning shown when importing triggers fails")
                                    window:window];
        return nil;
    }

    id root = [NSJSONSerialization it_objectForJsonString:content error:&error];
    if (!root) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportParsingError", nil, [NSBundle mainBundle], @"While parsing %1$@: %2$@", @"Error message when parsing an imported triggers file fails; first arg is a filename, second is the error"),
                                            filename, error.localizedDescription]
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:@"NoSyncImportTriggersFailed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"Triggers.ImportFailedHeading", nil, [NSBundle mainBundle], @"Import Failed", @"Heading of the warning shown when importing triggers fails")
                                    window:window];
        return nil;
    }

    // Support both a single dict and an array of dicts.
    NSArray *array;
    NSDictionary *singleDict = [NSDictionary castFrom:root];
    if (singleDict) {
        array = @[ singleDict ];
    } else {
        array = [NSArray castFrom:root];
    }
    if (!array) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportMalformed", nil, [NSBundle mainBundle], @"Malformed file at %@", @"Error message when an imported triggers file is malformed; arg is a filename"), filename]
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:@"NoSyncTriggerEncodingError"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"Triggers.ImportFailedHeading", nil, [NSBundle mainBundle], @"Import Failed", @"Heading of the warning shown when importing triggers fails")
                                    window:window];
        return nil;
    }

    NSMutableArray<Trigger *> *triggers = [NSMutableArray array];
    for (id element in array) {
        NSDictionary *dict = [NSDictionary castFrom:element];
        if (!dict) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportMalformed", nil, [NSBundle mainBundle], @"Malformed file at %@", @"Error message when an imported triggers file is malformed; arg is a filename"), filename]
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:@"NoSyncTriggerEncodingError"
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"Triggers.ImportFailedHeading", nil, [NSBundle mainBundle], @"Import Failed", @"Heading of the warning shown when importing triggers fails")
                                        window:window];
            return nil;
        }
        Trigger *trigger = [Trigger triggerFromUntrustedDict:dict];
        if (!trigger) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportMalformed", nil, [NSBundle mainBundle], @"Malformed file at %@", @"Error message when an imported triggers file is malformed; arg is a filename"), filename]
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:@"NoSyncTriggerEncodingError"
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"Triggers.ImportFailedHeading", nil, [NSBundle mainBundle], @"Import Failed", @"Heading of the warning shown when importing triggers fails")
                                        window:window];
            return nil;
        }
        [triggers addObject:trigger];
    }
    return triggers;
}

+ (void)importTriggersFromFile:(NSString *)filename {
    NSArray<Trigger *> *triggers = [self triggersFromFile:filename window:nil];
    if (!triggers.count) {
        return;
    }
    NSArray<NSString *> *guids = [self guidsForProfilesToImportTriggersInto:triggers];
    [guids enumerateObjectsUsingBlock:^(NSString *guid, NSUInteger idx, BOOL * _Nonnull stop) {
        [self addTriggers:triggers toProfileWithGUID:guid];
    }];
    [[NSNotificationCenter defaultCenter] postNotificationName:kReloadAllProfiles object:nil];
}

+ (NSString *)importDescriptionForTrigger:(Trigger *)trigger {
    NSString *regex = [trigger.regex it_sanitized];
    NSString *description = [trigger.description it_sanitized];
    // Use a complete localized format per case rather than appending a translated “instantly”
    // adverb. The regex and the action description are self-contained values.
    if (trigger.partialLine) {
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportDescriptionInstantlyFormat", nil, [NSBundle mainBundle], @"On “%1$@”, %2$@ instantly", @"Description of an imported trigger that fires instantly on partial lines; %1$@ is the regex, %2$@ is the action description"), regex, description];
    }
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportDescriptionFormat", nil, [NSBundle mainBundle], @"On “%1$@”, %2$@", @"Description of a trigger being imported; %1$@ is the regex, %2$@ is the action description"), regex, description];
}

+ (NSArray<NSString *> *)guidsForProfilesToImportTriggersInto:(NSArray<Trigger *> *)triggers {
    NSAlert *alert = [[NSAlert alloc] init];
    const NSInteger maxShown = 10;
    NSArray<Trigger *> *shown = triggers.count > maxShown ? [triggers subarrayWithRange:NSMakeRange(0, maxShown)] : triggers;
    NSArray<NSString *> *descriptions = [shown mapWithBlock:^id _Nullable(Trigger *trigger) {
        return [@"• " stringByAppendingString:[self importDescriptionForTrigger:trigger]];
    }];
    if (triggers.count > maxShown) {
        descriptions = [descriptions arrayByAddingObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportMoreCount", nil, [NSBundle mainBundle], @"…and %@ more", @"Suffix shown when more triggers exist than are listed; arg is the additional count"),
                                                          @(triggers.count - maxShown)]];
    }
    NSString *joined = [descriptions componentsJoinedByString:@"\n"];
    NSString *message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ImportSelectProfiles", nil, [NSBundle mainBundle], @"Select the profiles into which these triggers should be imported:\n\n%@", @"Message asking the user to choose profiles to import triggers into; arg is the list of triggers"), joined];
    [alert setMessageText:message];
    [alert addButtonWithTitle:iTermLocalizedOK()];
    [alert addButtonWithTitle:iTermLocalizedCancel()];

    ProfileListView *profiles = [[ProfileListView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    [profiles disableArrowHandler];
    [profiles allowMultipleSelections];

    alert.accessoryView = profiles;

    const NSInteger button = [alert runModal];
    if (button == NSAlertFirstButtonReturn) {
        return profiles.selectedGuids.allObjects;
    }
    return nil;
}

+ (void)addTriggers:(NSArray<Trigger *> *)triggers toProfileWithGUID:(NSString *)guid {
    ProfileModel *model = [ProfileModel sharedInstance];
    [self addTriggers:triggers
    toProfileWithGUID:guid
              inModel:model];
    // The shared model writes the profile list to the user defaults only when
    // it is flushed. Without this, the added triggers would be lost when the
    // app quits unless some later change happened to save the list.
    [model flush];
}

+ (void)addTriggers:(NSArray<Trigger *> *)triggers
  toProfileWithGUID:(NSString *)guid
            inModel:(ProfileModel *)model {
    Profile *profile = [model bookmarkWithGuid:guid];
    if (!profile) {
        return;
    }
    NSArray *existing = profile[KEY_TRIGGERS] ?: @[];
    NSArray *existingCanonical = [existing mapWithBlock:^id _Nullable(NSDictionary *dict) {
        Trigger *t = [Trigger triggerFromUntrustedDict:dict];
        return t ? t.dictionaryValue : nil;
    }];
    NSArray *newDicts = [triggers mapWithBlock:^id _Nullable(Trigger *trigger) {
        NSDictionary *dict = trigger.dictionaryValue;
        if ([existingCanonical containsObject:dict]) {
            return nil;
        }
        return dict;
    }];
    NSArray *updated = [existing arrayByAddingObjectsFromArray:newDicts];
    [model setObject:updated forKey:KEY_TRIGGERS inBookmark:profile];
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)aTableView {
    [self updateCopyToProfileButtonVisibility];
    return [[self triggerDictionariesForCurrentProfile] count];
}

#pragma mark Drag/Drop

- (BOOL)tableView:(NSTableView *)tableView
    writeRowsWithIndexes:(NSIndexSet *)rowIndexes
     toPasteboard:(NSPasteboard*)pasteboard {
    NSMutableArray *indexes = [NSMutableArray array];
    [rowIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [indexes addObject:@(idx)];
    }];

    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:indexes
                                         requiringSecureCoding:NO
                                                         error:nil];
    [pasteboard declareTypes:@[ kiTermTriggerControllerPasteboardType ] owner:self];
    [pasteboard setData:data forType:kiTermTriggerControllerPasteboardType];
    return YES;
}

- (NSDragOperation)tableView:(NSTableView *)aTableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    if ([info draggingSource] != aTableView) {
        return NSDragOperationNone;
    }

    // Add code here to validate the drop
    switch (operation) {
        case NSTableViewDropOn:
            return NSDragOperationNone;

        case NSTableViewDropAbove:
            return NSDragOperationMove;

        default:
            return NSDragOperationNone;
    }
}

- (BOOL)tableView:(NSTableView *)aTableView
       acceptDrop:(id <NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    NSPasteboard *pasteboard = [info draggingPasteboard];
    NSData *rowData = [pasteboard dataForType:kiTermTriggerControllerPasteboardType];
    NSError *error = nil;
    NSArray *indexes = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSArray class]
                                                         fromData:rowData
                                                            error:&error];
    if (error) {
        RLog(@"Drop failed: %@", error);
        return NO;
    }

    // This code assumes you can only select one trigger at a time.
    int sourceRow = [indexes[0] intValue];
    [self moveTriggerOnRow:sourceRow toRow:row];

    return YES;
}

#pragma mark NSTableViewDelegate

+ (NSView *)viewForParameterForTrigger:(Trigger *)trigger
                                  size:(CGSize)size
                                 value:(id)value
                              receiver:(id<iTermTriggerParameterController>)receiver
                   interpolatedStrings:(BOOL)interpolatedStrings
                             tableView:(NSTableView *)tableView
                           delegateOut:(out id *)delegateOut
                           wellFactory:(CPKColorWell *(^ NS_NOESCAPE)(NSRect, NSColor *))wellFactory {
    if (![trigger takesParameter]) {
        return [[NSView alloc] initWithFrame:NSZeroRect];
    }
    id<iTermFocusReportingTextFieldDelegate> delegate = *delegateOut ?: receiver;

    if ([trigger paramIsTwoColorWells]) {
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0,
                                                                     0,
                                                                     size.width,
                                                                     size.height)];
        CGFloat x = 4;
        NSTextField *label = [self labelWithString:NSLocalizedStringWithDefaultValue(@"Triggers.LabelText", nil, [NSBundle mainBundle], @"Text:", @"Label for the text color well of a trigger") origin:NSMakePoint(x, 0)];
        [container addSubview:label];
        x += label.frame.size.width;
        const CGFloat kWellWidth = 30;
        CPKColorWell *well = wellFactory(NSMakeRect(x,
                                                    0,
                                                    kWellWidth,
                                                    size.height),
                                         [trigger textColorInParam:value]);
        well.identifier = kTextColorWellIdentifier;

        [container addSubview:well];

        x += 10 + kWellWidth;
        label = [self labelWithString:NSLocalizedStringWithDefaultValue(@"Triggers.LabelBackground", nil, [NSBundle mainBundle], @"Background:", @"Label for the background color well of a trigger") origin:NSMakePoint(x, 0)];
        [container addSubview:label];
        x += label.frame.size.width;

        well = wellFactory(NSMakeRect(x,
                                      0,
                                      kWellWidth,
                                      size.height),
                           [trigger backgroundColorInParam:value]);
        [container addSubview:well];
        well.identifier = kBackgroundColorWellIdentifier;
        return container;
    }
    if ([trigger paramIsComboBoxAndTwoColorWells]) {
        // Three rows: the status text, then each color well on its own line
        // with its label, so long translations of any of them have room.
        const CGFloat kRowHeight = 25;
        const CGFloat kRowSpacing = 6;
        const CGFloat kWellWidth = 30;
        const CGFloat kWellHeight = 21;
        const CGFloat kLabelSpacing = 6;
        const CGFloat kLeftMargin = 4;
        const CGFloat height = kRowHeight * 3 + kRowSpacing * 2;
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, height)];

        // Status text, on the top row. Containers aren't flipped, so the top
        // row has the largest y.
        NSComboBox *comboBox = [[NSComboBox alloc] initWithFrame:NSMakeRect(kLeftMargin,
                                                                            height - kRowHeight,
                                                                            size.width - kLeftMargin,
                                                                            kRowHeight)];
        comboBox.usesDataSource = NO;
        comboBox.completes = YES;
        comboBox.editable = YES;
        comboBox.identifier = kStatusTextComboBoxIdentifier;
        NSArray<NSString *> *items = [trigger comboBoxItems];
        for (NSString *item in items) {
            [comboBox addItemWithObjectValue:item];
        }
        comboBox.numberOfVisibleItems = MAX(comboBox.numberOfVisibleItems, (NSInteger)items.count);
        NSString *comboValue = [trigger comboBoxValueInParam:value];
        comboBox.stringValue = comboValue ?: @"";
        comboBox.target = receiver;
        comboBox.action = @selector(parameterPopUpButtonDidChange:);
        comboBox.delegate = (id)receiver;
        comboBox.autoresizingMask = NSViewWidthSizable;
        [container addSubview:comboBox];

        NSTextField *dotLabel = [self labelWithString:NSLocalizedStringWithDefaultValue(@"Triggers.LabelDot", nil, [NSBundle mainBundle], @"Dot:", @"Label for the status dot color well of a trigger") origin:NSZeroPoint];
        NSTextField *textLabel = [self labelWithString:NSLocalizedStringWithDefaultValue(@"Triggers.LabelText", nil, [NSBundle mainBundle], @"Text:", @"Label for the text color well of a trigger") origin:NSZeroPoint];
        // Line the wells up in a column after the wider label.
        const CGFloat wellX = kLeftMargin + MAX(NSWidth(dotLabel.frame), NSWidth(textLabel.frame)) + kLabelSpacing;

        CPKColorWell *dotWell = wellFactory(NSMakeRect(wellX, 0, kWellWidth, kWellHeight),
                                            [trigger textColorInParam:value]);
        dotWell.identifier = kTextColorWellIdentifier;
        CPKColorWell *textWell = wellFactory(NSMakeRect(wellX, 0, kWellWidth, kWellHeight),
                                             [trigger backgroundColorInParam:value]);
        textWell.identifier = kBackgroundColorWellIdentifier;

        const CGFloat dotRowY = kRowHeight + kRowSpacing;
        const CGFloat textRowY = 0;
        NSArray *rows = @[ @[ dotLabel, dotWell, @(dotRowY) ],
                           @[ textLabel, textWell, @(textRowY) ] ];
        for (NSArray *row in rows) {
            NSTextField *label = row[0];
            NSView *well = row[1];
            const CGFloat rowY = [row[2] doubleValue];
            [label setFrameOrigin:NSMakePoint(kLeftMargin,
                                              rowY + round((kRowHeight - NSHeight(label.frame)) / 2))];
            [well setFrameOrigin:NSMakePoint(wellX,
                                             rowY + round((kRowHeight - kWellHeight) / 2))];
            [container addSubview:label];
            [container addSubview:well];
        }
        return container;
    }
    if ([trigger paramIsSettingPicker]) {
        iTermProfileBoolSettingPickerView *picker =
            [[iTermProfileBoolSettingPickerView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        picker.param = [NSString castFrom:value] ?: @"";
        __weak id<iTermTriggerParameterController> weakReceiver = receiver;
        __weak iTermProfileBoolSettingPickerView *weakPicker = picker;
        picker.onChange = ^{
            [weakReceiver settingPickerDidChange:weakPicker];
        };
        return picker;
    }
    if ([trigger paramIsTwoStrings]) {
        const CGFloat margin = 5;
        const NSSize subsize = NSMakeSize((size.width - margin) / 2, size.height);
        iTermTuple<NSString *, NSString *> *pair = [iTermTwoParameterTriggerCodec tupleFromString:[NSString castFrom:value]];
        NSTextField *nameTextField = [self newTextFieldOfSize:subsize
                                                        value:pair.firstObject
                                                  placeholder:NSLocalizedStringWithDefaultValue(@"Triggers.PlaceholderName", nil, [NSBundle mainBundle], @"Name", @"Placeholder for the name field of a two-parameter trigger")
                                                   identifier:kTwoPraramNameColumnIdentifier];
        nameTextField.delegate = delegate;

        NSTextField *valueTextField = [self newTextFieldOfSize:subsize
                                                         value:pair.secondObject
                                                   placeholder:NSLocalizedStringWithDefaultValue(@"Triggers.PlaceholderValue", nil, [NSBundle mainBundle], @"Value", @"Placeholder for the value field of a two-parameter trigger")
                                                    identifier:kTwoPraramValueColumnIdentifier];
        valueTextField.delegate = delegate;

        iTermTwoStringView *container = [[iTermTwoStringView alloc] initWithFirst:nameTextField
                                                                           second:valueTextField];
        container.frame = NSMakeRect(0, 0, size.width, size.height);
        return container;

    }
    if ([trigger paramIsPopupButton]) {
        NSPopUpButton *popUpButton = [[NSPopUpButton alloc] init];
        [popUpButton setTitle:@""];
        popUpButton.bordered = NO;

        NSMenu *theMenu = popUpButton.menu;
        BOOL isFirst = YES;
        for (NSDictionary *items in [trigger groupedMenuItemsForPopupButton]) {
            if (!isFirst) {
                [theMenu addItem:[NSMenuItem separatorItem]];
            }
            isFirst = NO;
            for (id key in [trigger objectsSortedByValueInDict:items]) {
                NSString *theTitle = [items objectForKey:key];
                if (theTitle) {
                    NSMenuItem *anItem = [[NSMenuItem alloc] initWithTitle:theTitle
                                                                    action:nil
                                                             keyEquivalent:@""];
                    [theMenu addItem:anItem];
                }
            }
        }

        NSString *placeholder = trigger.placeholderForEmptyPopup;
        if (theMenu.numberOfItems == 0 && placeholder) {
            // Say why there is nothing to choose rather than show an empty popup.
            theMenu.autoenablesItems = NO;
            NSMenuItem *placeholderItem = [[NSMenuItem alloc] initWithTitle:placeholder
                                                                     action:nil
                                                              keyEquivalent:@""];
            placeholderItem.enabled = NO;
            [theMenu addItem:placeholderItem];
        }

        id param = value;
        if (!param) {
            // Force popup buttons to have the first item selected by default
            [popUpButton selectItemAtIndex:trigger.defaultIndex];
        } else {
            const NSInteger i = [trigger indexForObject:param];
            if (i >= 0) {
                [popUpButton selectItemAtIndex:i];
            } else {
                [popUpButton selectItemAtIndex:trigger.defaultIndex];
            }
        }
        popUpButton.target = receiver;
        popUpButton.action = @selector(parameterPopUpButtonDidChange:);

        NSRect frame = popUpButton.frame;
        frame.size.width = size.width;
        popUpButton.frame = frame;
        
        return popUpButton;
    }

    // If not a popup button, then text by default.
    iTermFocusReportingTextField *textField = [self newTextFieldOfSize:size
                                                                 value:value
                                                           placeholder:[trigger triggerOptionalParameterPlaceholderWithInterpolation:interpolatedStrings]
                                                            identifier:kParameterColumnIdentifier];
    *delegateOut = [trigger newParameterDelegateWithPassthrough:receiver];
    textField.delegate = delegate;
    textField.identifier = kParameterColumnIdentifier;

    if (trigger.helpText) {
        NSRect wrapperFrame = NSMakeRect(0, 0, 300, 30);
        NSView *wrapper = [[NSView alloc] initWithFrame:wrapperFrame];
        wrapper.autoresizesSubviews = YES;

        textField.autoresizingMask = NSViewWidthSizable | NSViewMaxXMargin;
        [textField sizeToFit];
        [wrapper addSubview:textField];
        wrapper.frame = NSMakeRect(0, 0, 300, textField.frame.size.height);

        CGFloat helpButtonWidth = 24;
        iTermPopoverHelpButton *helpButton = [[iTermPopoverHelpButton alloc] initWithFrame:NSMakeRect(NSMaxX(wrapperFrame) - helpButtonWidth,
                                                                                                      NSMinY(wrapperFrame),
                                                                                                      helpButtonWidth,
                                                                                                      wrapperFrame.size.height)];
        helpButton.bezelStyle = NSBezelStyleHelpButton;
        helpButton.buttonType = NSButtonTypeMomentaryPushIn;
        helpButton.bordered = YES;
        helpButton.helpText = trigger.helpText;
        [helpButton sizeToFit];
        NSRect rect = helpButton.frame;
        rect.origin.y = (wrapper.bounds.size.height - rect.size.height) / 2;
        rect.origin.x = (wrapper.bounds.size.width - rect.size.width);
        helpButton.frame = rect;
        helpButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin | NSViewMaxYMargin;
        [wrapper addSubview:helpButton];

        // Adjust textField's frame to occupy the remaining space.
        NSRect textFieldFrame = textField.frame;
        textFieldFrame.size.width = wrapperFrame.size.width - helpButtonWidth;
        textField.frame = textFieldFrame;
        return wrapper;
    }
    return textField;
}

+ (iTermFocusReportingTextField *)newTextFieldOfSize:(NSSize)size
                                               value:(NSString *)value
                                         placeholder:(NSString *)placeholder
                                          identifier:(NSString *)identifier {
    iTermFocusReportingTextField *textField =
    [[iTermFocusReportingTextField alloc] initWithFrame:NSMakeRect(0,
                                                                   0,
                                                                   size.width,
                                                                   size.height)];
    textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    textField.stringValue = value ?: @"";
    textField.editable = YES;
    textField.selectable = YES;
    textField.bordered = YES;
    textField.drawsBackground = YES;
    textField.placeholderString = placeholder;
    textField.identifier = identifier;
    textField.lineBreakMode = NSLineBreakByCharWrapping;
    
    return textField;
}

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    NSDictionary *triggerDictionary = [self triggerDictionariesForCurrentProfile][row];
    Trigger *trigger = [Trigger triggerFromUntrustedDict:triggerDictionary];
    if (!trigger) {
        return 12.0;
    }
    NSAttributedString *attributedString = trigger.attributedString;
    return [attributedString heightForWidth:tableView.tableColumns[0].width] + 8;
}

- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    NSDictionary *triggerDictionary = [self triggerDictionariesForCurrentProfile][row];
    Trigger *trigger = [Trigger triggerFromUntrustedDict:triggerDictionary];
    iTermTableCellViewWithTextField *view = [tableView newTableCellViewWithTextFieldUsingIdentifier:@"Trigger Tableview Entry"
                                                                                   attributedString:trigger.attributedString];
    view.alphaValue = trigger.disabled ? 0.5 : 1.0;
    return view;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateDetailViewController];
    self.hasSelection = [_tableView numberOfSelectedRows] > 0;
    _removeTriggerButton.enabled = self.hasSelection;
    [self updateShareButtonEnabled];
}

- (void)updateDetailViewController {
    if (_tableView.selectedRowIndexes.count != 1) {
        [self hideDetailView];
        return;
    }
    _noTriggerSelected.hidden = YES;

    // Create detail view controller lazily when we actually need to show it
    if (!_detailViewController) {
        [self createDetailViewController];
    }
    
    _detailViewController.view.hidden = NO;
    NSInteger i = _tableView.selectedRow;
    NSArray *triggers = [self triggerDictionariesForCurrentProfile];
    NSDictionary *dict = triggers[i];
    Trigger *trigger = [Trigger triggerFromUntrustedDict:dict];
    if (trigger) {
        [_detailViewController setTrigger:trigger];
    } else {
        [self hideDetailView];
    }
}

- (void)hideDetailView {
    if (_detailViewController) {
        [_detailViewController willHide];
        _detailViewController.view.hidden = YES;
    }
    _noTriggerSelected.hidden = NO;
}

#pragma mark NSWindowDelegate

- (void)windowWillClose:(NSNotification *)notification {
    if ([[[NSColorPanel sharedColorPanel] accessoryView] isKindOfClass:[iTermNoColorAccessoryButton class]]) {
        [[NSColorPanel sharedColorPanel] setAccessoryView:nil];
        [[NSColorPanel sharedColorPanel] close];
    }
}

#pragma mark - Actions

- (IBAction)share:(id)sender {
    const NSPoint windowPoint = [[NSApp currentEvent] locationInWindow];
    const NSPoint screenPoint = [[[NSApp currentEvent] window] convertPointToScreen:windowPoint];

    iTermSimpleContextMenu *menu = [[iTermSimpleContextMenu alloc] init];
    NSURL *url = [self urlForSelectedTriggers];
    [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"Triggers.CopyAsURL", nil, [NSBundle mainBundle], @"Copy Trigger as URL to Clipboard", @"Menu item to copy the selected trigger as a URL") action:^{
        NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
        [pasteboard clearContents];
        NSArray *objects = @[ url, url.absoluteString ];
        [pasteboard writeObjects:objects];
        [ToastWindowController showToastWithMessage:NSLocalizedStringWithDefaultValue(@"Triggers.Copied", nil, [NSBundle mainBundle], @"Copied", @"Toast shown after copying a trigger URL to the clipboard")
                                           duration:1
                            topLeftScreenCoordinate:screenPoint
                                          pointSize:12];
    }];
    [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"Triggers.ExportToFile", nil, [NSBundle mainBundle], @"Export to File", @"Menu item to export the selected triggers to a file") action:^{
        [self exportSelectedTriggers];
    }];
    [menu showInView:_tableView forEvent:[NSApp currentEvent]];
}

- (void)exportSelectedTriggers {
    NSIndexSet *indexes = _tableView.selectedRowIndexes;
    NSArray *allTriggers = [self triggerDictionariesForCurrentProfile];
    NSMutableArray<NSDictionary *> *array = [NSMutableArray array];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL * _Nonnull stop) {
        [array addObject:allTriggers[i]];
    }];
    iTermModernSavePanel *panel = [[iTermModernSavePanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2triggers"] ];
    panel.preferredSSHIdentity = SSHIdentity.localhost;
    [panel beginWithFallbackWindow:self.presentingWindow handler:^(NSModalResponse response, iTermSavePanelItem *item) {
        if (response != NSModalResponseOK) {
            return;
        }
        NSString *json = [NSJSONSerialization it_jsonStringForObject:array];
        [json writeToSaveItem:item completionHandler:^(NSError *error) {
            if (error) {
                [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Triggers.ExportSaveError", nil, [NSBundle mainBundle], @"Error saving to %1$@: %2$@", @"Error message when writing an exported triggers file fails; first arg is a filename, second is the error"),
                                                    item.displayName, error.localizedDescription]
                                           actions:@[ iTermLocalizedOK() ]
                                         accessory:nil
                                        identifier:@"NoSyncTriggerWritingError"
                                       silenceable:kiTermWarningTypePersistent
                                           heading:NSLocalizedStringWithDefaultValue(@"Triggers.ExportFailedHeading", nil, [NSBundle mainBundle], @"Export Failed", @"Heading of the warning shown when exporting triggers fails")
                                            window:self.presentingWindow];
            } else {
                [item revealInFinderIfLocal];
            }
        }];
    }];
}

- (IBAction)import:(id)sender {
    iTermOpenPanel *panel = [[iTermOpenPanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2triggers"] ];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = YES;
    panel.preferredSSHIdentity = [SSHIdentity localhost];
    [panel beginWithFallbackWindow:self.presentingWindow handler:^(NSModalResponse response, NSArray<NSURL *> *urls) {
        if (response != NSModalResponseOK) {
            return;
        }
        for (NSURL *url in urls) {
            [self importTriggersFromFileURL:url];
        }
    }];
}

- (void)importTriggersFromFileURL:(NSURL *)url {
    NSArray<Trigger *> *triggers = [TriggerController triggersFromFile:url.path window:self.presentingWindow];
    if (!triggers.count) {
        return;
    }
    NSSet<NSDictionary *> *existingCanonical = [NSSet setWithArray:[[self triggerDictionariesForCurrentProfile] mapWithBlock:^id _Nullable(NSDictionary *dict) {
        Trigger *t = [Trigger triggerFromUntrustedDict:dict];
        return t ? t.dictionaryValue : nil;
    }]];
    for (Trigger *trigger in triggers) {
        NSDictionary *canonicalDict = trigger.dictionaryValue;
        if (![existingCanonical containsObject:canonicalDict]) {
            [self setTriggerDictionary:canonicalDict forRow:-1 reloadData:YES];
        }
    }
}

- (IBAction)addTrigger:(id)sender {
    [self setTriggerDictionary:[self defaultTriggerDictionary] forRow:-1 reloadData:YES];
    [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:_tableView.numberOfRows - 1]
            byExtendingSelection:NO];
}

- (IBAction)removeTrigger:(id)sender {
    if (_tableView.selectedRowIndexes.count == 0) {
        RLog(@"This shouldn't happen: you pressed the button to remove a trigger but no row is selected");
        return;
    }
    NSIndexSet *indexes = [_tableView.selectedRowIndexes copy];

    NSMutableArray *triggerDictionaries = [[self triggerDictionariesForCurrentProfile] mutableCopy];
    [triggerDictionaries removeObjectsAtIndexes:indexes];
    [_delegate triggerChanged:self newValue:triggerDictionaries];
    [self reloadData];
    self.hasSelection = [_tableView numberOfSelectedRows] > 0;
    _removeTriggerButton.enabled = self.hasSelection;
    [self updateDetailViewController];
    [self updateShareButtonEnabled];
}

- (IBAction)toggleUseInterpolatedStrings:(id)sender {
    const BOOL wasEnabled = [iTermProfilePreferences boolForKey:KEY_TRIGGERS_USE_INTERPOLATED_STRINGS inProfile:[self bookmark]];
    _interpolatedStringParameters.state = (!wasEnabled) ? NSControlStateValueOn : NSControlStateValueOff;
    [self.delegate triggerSetUseInterpolatedStrings:_interpolatedStringParameters.state == NSControlStateValueOn];
    [self useInterpolatedStringsDidChange];
}

- (void)useInterpolatedStringsDidChange {
    [self updateUseInterpolatedStringParametersState];
    // The selected trigger stays selected.
    NSIndexSet *selection = _tableView.selectedRowIndexes;
    [_tableView reloadData];
    [_tableView selectRowIndexes:selection byExtendingSelection:NO];
}

- (NSWindow *)presentingWindow {
    return self.hostWindow ?: self.window;
}

- (void)doubleClick:(id)sender {
    NSPoint screenLocation = [NSEvent mouseLocation];
    NSPoint windowLocation = [_tableView.window convertRectFromScreen:NSMakeRect(screenLocation.x,
                                                                           screenLocation.y,
                                                                           0,
                                                                           0)].origin;
    NSPoint tableLocation = [_tableView convertPoint:windowLocation fromView:nil];
    NSInteger row = [_tableView rowAtPoint:tableLocation];
    NSInteger column = [_tableView columnAtPoint:tableLocation];
    if (row >= 0 && column >= 0) {
        NSView *view = [_tableView viewAtColumn:column row:row makeIfNecessary:NO];
        if (view && [view isKindOfClass:[NSTextField class]] && [(NSTextField *)view isEditable]) {
            [[view window] makeFirstResponder:view];
        }
    }
}

- (IBAction)help:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://www.iterm2.com/triggers.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.presentingWindow];
}

- (void)colorWellDidChange:(CPKColorWell *)colorWell {
    NSArray *triggerDicts = [self triggerDictionariesForCurrentProfile];
    NSInteger row = colorWell.tag;
    if (row < 0 || row >= triggerDicts.count) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][row] mutableCopy];
    Trigger<iTermColorSettable> *trigger = (id)[Trigger triggerFromUntrustedDict:triggerDictionary];
    if (!trigger) {
        RLog(@"Invalid trigger dict: %@", triggerDictionary);
        return;
    }
    if ([colorWell.identifier isEqual:kTextColorWellIdentifier]) {
        [trigger setTextColor:colorWell.color];
    } else {
        [trigger setBackgroundColor:colorWell.color];
    }
    if (trigger.param) {
        triggerDictionary[kTriggerParameterKey] = trigger.param;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerParameterKey];
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    // Don't reload data. If this was called because another color picker was opening, reloading the
    // table will cause the presenting view to disappear. That prevents the new popover from
    // appearing correctly.
    [self setTriggerDictionary:triggerDictionary forRow:row reloadData:NO];
}

- (void)instantDidChange:(NSButton *)checkbox {
    NSNumber *newValue = checkbox.state == NSControlStateValueOn ? @(YES) : @(NO);
    NSInteger row = [_tableView rowForView:checkbox];

    NSArray *triggerDicts = [self triggerDictionariesForCurrentProfile];
    if (row < 0 || row >= triggerDicts.count) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][row] mutableCopy];
    triggerDictionary[kTriggerPartialLineKey] = newValue;
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:row reloadData:NO];
}

- (void)enabledDidChange:(NSButton *)checkbox {
    NSNumber *newValue = checkbox.state == NSControlStateValueOff ? @YES : @NO;
    NSInteger row = [_tableView rowForView:checkbox];

    NSArray *triggerDicts = [self triggerDictionariesForCurrentProfile];
    if (row < 0 || row >= triggerDicts.count) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][row] mutableCopy];
    triggerDictionary[kTriggerDisabledKey] = newValue;
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:row reloadData:NO];
}

- (void)actionDidChange:(NSPopUpButton *)sender {
    NSInteger rowIndex = [_tableView rowForView:sender];
    if (rowIndex < 0) {
        return;
    }
    NSInteger indexOfSelectedAction = [sender indexOfSelectedItem];

    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][rowIndex] mutableCopy];
    Trigger *theTrigger = _triggers[indexOfSelectedAction];
    triggerDictionary[kTriggerActionKey] = [theTrigger action];
    [triggerDictionary removeObjectForKey:kTriggerParameterKey];
    Trigger *triggerObj = [self triggerWithAction:triggerDictionary[kTriggerActionKey]];
    if ([triggerObj paramIsPopupButton]) {
        triggerDictionary[kTriggerParameterKey] = [triggerObj defaultPopupParameterObject];
    } else if ([triggerObj triggerOptionalDefaultParameterValueWithInterpolation:_interpolatedStringParameters.state == NSControlStateValueOn]) {
        triggerDictionary[kTriggerParameterKey] = [triggerObj triggerOptionalDefaultParameterValueWithInterpolation:_interpolatedStringParameters.state == NSControlStateValueOn];
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:rowIndex reloadData:NO];
}

- (void)settingPickerDidChange:(iTermProfileBoolSettingPickerView *)picker {
    NSInteger rowIndex = [_tableView rowForView:picker];
    if (rowIndex < 0) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][rowIndex] mutableCopy];
    NSString *parameter = picker.param;
    if (parameter.length) {
        triggerDictionary[kTriggerParameterKey] = parameter;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerParameterKey];
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:rowIndex reloadData:NO];
}

- (void)parameterPopUpButtonDidChange:(id)sender {
    if ([sender isKindOfClass:[NSComboBox class]]) {
        NSComboBox *comboBox = sender;
        NSInteger rowIndex = [_tableView rowForView:comboBox];
        if (rowIndex < 0) {
            return;
        }
        NSMutableDictionary *triggerDictionary =
            [[self triggerDictionariesForCurrentProfile][rowIndex] mutableCopy];
        Trigger *triggerObj = [self triggerWithAction:triggerDictionary[kTriggerActionKey]];
        NSString *value = [comboBox objectValueOfSelectedItem] ?: comboBox.stringValue;
        id parameter = [triggerObj paramByReplacingComboBoxValue:value
                                                        inParam:triggerDictionary[kTriggerParameterKey]];
        [TriggerController updateColorWellsBesideComboBox:comboBox trigger:triggerObj param:parameter];
        if (parameter) {
            triggerDictionary[kTriggerParameterKey] = parameter;
        } else {
            [triggerDictionary removeObjectForKey:kTriggerParameterKey];
        }
        [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
        [self setTriggerDictionary:triggerDictionary forRow:rowIndex reloadData:NO];
        return;
    }
    NSInteger rowIndex = [_tableView rowForView:sender];
    if (rowIndex < 0) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][rowIndex] mutableCopy];
    Trigger *triggerObj = [self triggerWithAction:triggerDictionary[kTriggerActionKey]];
    id parameter = [triggerObj objectAtIndex:[sender indexOfSelectedItem]];
    if (parameter) {
        triggerDictionary[kTriggerParameterKey] = parameter;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerParameterKey];
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:rowIndex reloadData:NO];
}

- (void)comboBoxSelectionDidChange:(NSNotification *)notification {
    NSComboBox *comboBox = notification.object;
    NSInteger rowIndex = [_tableView rowForView:comboBox];
    if (rowIndex < 0) {
        return;
    }
    NSString *value = [comboBox objectValueOfSelectedItem];
    if (!value) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][rowIndex] mutableCopy];
    Trigger *triggerObj = [self triggerWithAction:triggerDictionary[kTriggerActionKey]];
    id parameter = [triggerObj paramByReplacingComboBoxValue:value
                                                    inParam:triggerDictionary[kTriggerParameterKey]];
    [TriggerController updateColorWellsBesideComboBox:comboBox trigger:triggerObj param:parameter];
    if (parameter) {
        triggerDictionary[kTriggerParameterKey] = parameter;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerParameterKey];
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    [self setTriggerDictionary:triggerDictionary forRow:rowIndex reloadData:NO];
}

- (IBAction)closeTriggersSheet:(id)sender {
    [self.delegate triggersCloseSheet];
}

- (IBAction)copyToProfile:(id)sender {
    if ([self.delegate respondsToSelector:@selector(triggersCopyToProfile)]) {
        [self.delegate triggersCopyToProfile];
        [self updateCopyToProfileButtonVisibility];
    }
}

#pragma mark - NSTextFieldDelegate

- (void)profileDidChange {
    [self reloadData];
}

- (void)detailViewControllerDidChange {
    const NSInteger row = [_tableView selectedRow];
    if (row < 0) {
        return;
    }
    NSMutableDictionary *triggerDictionary =
        [[self triggerDictionariesForCurrentProfile][row] mutableCopy];
    triggerDictionary[kTriggerMatchTypeKey] = @(_detailViewController.matchType);
    triggerDictionary[kTriggerRegexKey] = _detailViewController.regex;
    triggerDictionary[kTriggerContentRegexKey] = _detailViewController.contentRegex ?: @"";
    triggerDictionary[kTriggerParameterKey] = _detailViewController.parameter;
    triggerDictionary[kTriggerActionKey] = _detailViewController.action;
    triggerDictionary[kTriggerDisabledKey] = @(!_detailViewController.enabled);
    triggerDictionary[kTriggerPartialLineKey] = @(_detailViewController.instant);
    if (_detailViewController.name) {
        triggerDictionary[kTriggerNameKey] = _detailViewController.name;
    }
    [triggerDictionary removeObjectForKey:kTriggerProvenanceKey];
    DLog(@"detailViewControllerDidChange: job=%@", _detailViewController.job);
    if (_detailViewController.job.length > 0) {
        triggerDictionary[kTriggerJobKey] = _detailViewController.job;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerJobKey];
    }
    NSDictionary *eventParams = _detailViewController.eventParams;
    if (eventParams.count > 0) {
        triggerDictionary[kTriggerEventParamsKey] = eventParams;
    } else {
        [triggerDictionary removeObjectForKey:kTriggerEventParamsKey];
    }

    [self setTriggerDictionary:triggerDictionary forRow:row reloadData:NO];
}

#pragma mark - iTermTriggerDelegate

- (void)triggerDidChangeParameterOptions:(Trigger *)sender {
    NSIndexSet *rowIndexes = [self.triggerDictionariesForCurrentProfile indexesOfObjectsPassingTest:^BOOL(NSDictionary *_Nonnull dict, NSUInteger idx, BOOL * _Nonnull stop) {
        return [NSStringFromClass([sender class]) isEqual:dict[kTriggerActionKey]];
    }];
    [_tableView reloadDataForRowIndexes:rowIndexes
                          columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    [_tableView noteHeightOfRowsWithIndexesChanged:rowIndexes];
}

@end

