//
//  ArrangementsDataSource.m
//  iTerm
//
//  Created by George Nachman on 8/6/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

#import "WindowArrangements.h"

#import "NSObject+iTerm.h"
#import "NSTextField+iTerm.h"
#import "PreferencePanel.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermApplicationDelegate.h"
#import "iTermSavePanel.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"

static NSString* WINDOW_ARRANGEMENTS = @"Window Arrangements";
static NSString* DEFAULT_ARRANGEMENT_KEY = @"Default Arrangement Name";
static NSString *const kSavedArrangementWillChangeNotification = @"kSavedArrangementWillChangeNotification";

@interface iTermWorkgroupTabView: NSView
@end

@implementation iTermWorkgroupTabView
@end

@interface iTermWorkgroupWrapperView: NSView
@end

@implementation iTermWorkgroupWrapperView
@end


@interface WindowArrangements()<NSTextFieldDelegate>
@end

@implementation WindowArrangements {
    IBOutlet NSTableColumn *defaultColumn_;
    IBOutlet NSTableColumn *titleColumn_;
    IBOutlet NSTableView *tableView_;
    IBOutlet ArrangementPreviewView *previewView_;
    IBOutlet NSButton *deleteButton_;
    IBOutlet NSButton *defaultButton_;
    IBOutlet iTermWorkgroupsEditingViewController *_workgroupsViewController;
    IBOutlet NSView *_workgroupsContainer;
    // In PreferencePanel.xib: where the classic window's Arrangements tab shows the editor.
    IBOutlet NSView *_arrangementsContainer;
    // In WindowArrangementsEditor.xib: the editor.
    IBOutlet NSView *_editorView;
    BOOL _setUp;
}

+ (WindowArrangements *)sharedInstance {
    return [[PreferencePanel sharedInstance] arrangements];
}

- (void)updateActionsEnabled {
    [deleteButton_ setEnabled:([WindowArrangements count] > 0) && ([tableView_ numberOfSelectedRows] > 0)];
    [defaultButton_ setEnabled:([WindowArrangements count] > 0) && ([tableView_ numberOfSelectedRows] == 1)];
}

- (void)loadEditorIntoContainer:(NSView *)container {
    if (_editorView) {
        return;
    }
    // Wakes this object up again, with the editor's outlets connected.
    if (![[NSBundle bundleForClass:self.class] loadNibNamed:@"WindowArrangementsEditor" owner:self topLevelObjects:nil]) {
        ITAssertWithMessage(NO, @"Couldn't load WindowArrangementsEditor");
        return;
    }
    _editorView.frame = container.bounds;
    _editorView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    container.autoresizesSubviews = YES;
    [container addSubview:_editorView];
    if (!self.isViewLoaded) {
        // The new window's instance has no view of its own.
        self.view = _editorView;
    }
}

- (void)awakeFromNib {
    if (_arrangementsContainer && !_editorView) {
        // PreferencePanel.xib woke this up; the editor's nib wakes it again, connected.
        [self loadEditorIntoContainer:_arrangementsContainer];
        return;
    }
    if (_setUp || !tableView_) {
        return;
    }
    _setUp = YES;
    [self updateActionsEnabled];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateTableView:)
                                                 name:kSavedArrangementDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pushUndo)
                                                 name:kSavedArrangementWillChangeNotification
                                               object:nil];
    if (_workgroupsViewController && _workgroupsContainer) {
        [_workgroupsViewController defineControlsInContainerView:_workgroupsContainer];
    }
}

+ (BOOL)hasWindowArrangement:(NSString *)name {
    NSDictionary *arrangements = [[iTermUserDefaults userDefaults] objectForKey:WINDOW_ARRANGEMENTS];
    return [arrangements objectForKey:name] != nil;
}

+ (int)count {
    NSDictionary *arrangements = [[iTermUserDefaults userDefaults] objectForKey:WINDOW_ARRANGEMENTS];
    return [arrangements count];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)aTableView {
    int n = [WindowArrangements count];
    return n;
}

+ (NSDictionary *)arrangements {
    return [[iTermUserDefaults userDefaults] objectForKey:WINDOW_ARRANGEMENTS];
}

static NSInteger sWindowArrangementGeneration;
+ (NSInteger)generation {
    return sWindowArrangementGeneration;
}

+ (void)postChangeNotification {
    sWindowArrangementGeneration += 1;
    [[NSNotificationCenter defaultCenter] postNotificationName:kSavedArrangementDidChangeNotification
                                                        object:nil
                                                      userInfo:nil];
}

+ (void)setArrangement:(NSArray *)arrangement withName:(NSString *)name {
    [[NSNotificationCenter defaultCenter] postNotificationName:kSavedArrangementWillChangeNotification
                                                        object:nil
                                                      userInfo:nil];

    NSMutableDictionary *arrangements = [NSMutableDictionary dictionaryWithDictionary:[WindowArrangements arrangements]];
    [arrangements setObject:arrangement forKey:name];
    @try {
        [[iTermUserDefaults userDefaults] setObject:arrangements forKey:WINDOW_ARRANGEMENTS];
    }
    @catch (NSException *e) {
        NSString *oops = [arrangements it_invalidPathInPlist];
        ITCriticalError(NO,
                        @"Exception %@ while saving arrangement. Invalid path is %@\n%@", e, oops, [arrangement debugDescription]);
        return;
    }

    if ([WindowArrangements count] == 1) {
        [WindowArrangements makeDefaultArrangement:name];
    }

    [WindowArrangements postChangeNotification];
}

- (NSString *)nameAtIndex:(NSUInteger)rowIndex {
    NSArray *keys = [WindowArrangements allNames];
    return keys[rowIndex];
}

- (void)updatePreviewView {
    NSIndexSet *selection = tableView_.selectedRowIndexes;
    if (selection.count == 1) {
        const NSUInteger rowIndex = selection.firstIndex;
        [previewView_ setArrangement:[WindowArrangements arrangementWithName:[self nameAtIndex:rowIndex]]];
        [previewView_ setNeedsDisplay:YES];
        return;
    }
    [previewView_ setArrangement:nil];
    [previewView_ setNeedsDisplay:YES];
}

- (void)updateTableView:(id)sender {
    [tableView_ reloadData];
    [self updateActionsEnabled];
    [self updatePreviewView];
}

+ (void)makeDefaultArrangement:(NSString *)name {
    [[iTermUserDefaults userDefaults] setObject:name forKey:DEFAULT_ARRANGEMENT_KEY];
    [WindowArrangements postChangeNotification];
}

+ (NSString *)defaultArrangementName {
    return [[iTermUserDefaults userDefaults] objectForKey:DEFAULT_ARRANGEMENT_KEY];
}

- (NSArray *)defaultArrangement {
    return [[WindowArrangements arrangements] objectForKey:[WindowArrangements defaultArrangementName]];
}

+ (NSArray *)arrangementWithName:(NSString *)name {
    if (!name) {
        name = [WindowArrangements defaultArrangementName];
    }
    return [[WindowArrangements arrangements] objectForKey:name];
}

+ (NSArray *)allNames {
    NSArray *keys = [[WindowArrangements arrangements] allKeys];
    return [keys sortedArrayUsingSelector:@selector(compare:)];
}

+ (void)refreshRestoreArrangementsMenu:(NSMenuItem *)menuItem
                          withSelector:(SEL)selector
                       defaultShortcut:(NSString *)defaultShortcut
                            identifier:(NSString *)identifier {
    while ([[menuItem submenu] numberOfItems]) {
        [[menuItem submenu] removeItemAtIndex:0];
    }

    NSString *defaultName = [self defaultArrangementName];

    for (NSString *theName in [self allNames]) {
        NSString *theShortcut;
        if ([theName isEqualToString:defaultName]) {
            theShortcut = defaultShortcut;
        } else {
            theShortcut = @"";
        }
        NSMenuItem *individualItem = [[menuItem submenu] addItemWithTitle:theName
                                                                   action:selector
                                                            keyEquivalent:theShortcut];
        individualItem.identifier = [NSString stringWithFormat:@"%@:%@", theName, identifier];
    }
}

+ (NSString *)nameForNewArrangement {
    NSDate *now = [NSDate date];
    NSLocale *locale = [NSLocale currentLocale];

    NSArray<NSString *> *templates = @[
        @"MM d, yyyy",
        @"MM d, yyyy, j:mm",
        @"MM d, yyyy, j:mm:ss",
        @"MM d, yyyy, j:mm:ss.SSS"
    ];

    for (NSString *templ in templates) {
        NSString *format = [NSDateFormatter dateFormatFromTemplate:templ options:0 locale:locale];
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.locale = locale;
        df.dateFormat = format;

        NSString *dateString = [df stringFromDate:now];
        NSString *name = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowArrangements.DefaultName", nil, [NSBundle mainBundle], @"Arrangement (%@)", @"Default name for a new window arrangement. %@ is a date/time."), dateString];

        if (![WindowArrangements hasWindowArrangement:name]) {
            return name;
        }
    }

    // Fallback if even millisecond-precision collides: append a counter.
    NSString *msFormat = [NSDateFormatter dateFormatFromTemplate:@"EEEE, MMMM d, yyyy, j:mm:ss.SSS" options:0 locale:locale];
    NSDateFormatter *msDF = [[NSDateFormatter alloc] init];
    msDF.locale = locale;
    msDF.dateFormat = msFormat;

    for (NSInteger i = 2; ; i++) {
        NSString *dateString = [msDF stringFromDate:now];
        NSString *name = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowArrangements.NameWithCounter", nil, [NSBundle mainBundle], @"Arrangement (%1$@) %2$ld", @"Default name for a new window arrangement with a disambiguating counter. %@ is a date/time, %ld is a counter."), dateString, (long)i];

        if (![WindowArrangements hasWindowArrangement:name]) {
            return name;
        }
    }
}

+ (void)nameForNewArrangement:(void (^)(NSString *))completion {
    [self promptForNameOfferingExport:NO
                          offerSpaces:NO
                           completion:^(NSString *name, iTermSavePanelItem *saveItem, BOOL remembersSpaces) {
        if (!name) {
            completion(nil);
            return;
        }
        if ([WindowArrangements hasWindowArrangement:name]) {
            NSString *const heading = NSLocalizedStringWithDefaultValue(@"WindowArrangements.ReplaceExistingTitle", nil, [NSBundle mainBundle], @"Replace Existing Saved Window Arrangement?", @"Alert title asking whether to replace an existing saved window arrangement.");
            NSString *const title = NSLocalizedStringWithDefaultValue(@"WindowArrangements.ReplaceExistingBody", nil, [NSBundle mainBundle], @"There is an existing saved window arrangement with this name. Would you like to replace it with the current arrangement?", @"Alert body asking whether to replace an existing saved window arrangement with the current one.");
            const iTermWarningSelection selection =
                [iTermWarning showWarningWithTitle:title
                                           actions:@[ iTermLocalizedYes(), iTermLocalizedNo() ]
                                         accessory:nil
                                        identifier:nil
                                       silenceable:kiTermWarningTypePersistent
                                           heading:heading
                                            window:nil];
            if (selection == kiTermWarningSelection1) {
                completion(nil);
                return;
            }
        }
        completion(name);
    }];
}

+ (void)selectNameAndWhetherToIncludeContentsWithCompletion:(void (^)(NSString *name, iTermSavePanelItem *saveItem, BOOL remembersSpaces))completion {
    [self promptForNameOfferingExport:YES offerSpaces:YES completion:completion];
}

// Not called if the user cancels the prompt. Called with neither a name nor a save item if they
// cancel the save panel.
+ (void)promptForNameOfferingExport:(BOOL)offerExport
                        offerSpaces:(BOOL)offerSpaces
                         completion:(void (^)(NSString *name, iTermSavePanelItem *saveItem, BOOL remembersSpaces))completion {
    iTermWindowArrangementNamePromptResult *result =
        [iTermWindowArrangementNamePrompt showWithPrompt:NSLocalizedStringWithDefaultValue(@"WindowArrangements.NamePrompt", nil, [NSBundle mainBundle], @"Name for saved window arrangement:", @"Prompt asking the user to name a saved window arrangement.")
                                             defaultName:[self nameForNewArrangement]
                                             offerExport:offerExport
                                             offerSpaces:offerSpaces];
    if (!result) {
        return;
    }
    const BOOL remembersSpaces = result.remembersSpaces;
    if (!result.wantsExport) {
        completion(result.name, nil, remembersSpaces);
        return;
    }
    // The save panel's API takes Swift classes from this module, so Swift can't call it.
    [iTermSavePanel asyncShowWithOptions:kSavePanelOptionDefaultToLocalhost
                              identifier:@"NoSyncExportWindowArrangements"
                        initialDirectory:NSHomeDirectory()
                         defaultFilename:[result.name stringByAppendingPathExtension:@"iterm2arrangement"]
                        allowedFileTypes:@[ @"iterm2arrangement" ]
                                  window:nil
                              completion:^(iTermModernSavePanel *panel, iTermSavePanel *savePanel) {
        completion(nil, panel.item, remembersSpaces);
    }];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if ([tableColumn.identifier isEqualToString:@"default"]) {
        static NSString *const identifier = @"WindowArrangementDefaultIdentifier";
        NSTextField *result = [tableView makeViewWithIdentifier:identifier owner:self];
        if (result == nil) {
            result = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
            result.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
        }
        NSString *key = [self nameAtIndex:row];
        if ([key isEqualToString:[WindowArrangements defaultArrangementName]]) {
            result.stringValue = @"★";
        // Localization unneeded
        } else {
            result.stringValue = @"";
        }
        result.editable = NO;
        return result;
    }

    static NSString *const identifier = @"WindowArrangementTitleIdentifier";
    NSTextField *result = [tableView makeViewWithIdentifier:identifier owner:self];
    if (result == nil) {
        result = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        result.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }

    NSString *value = [self nameAtIndex:row];
    result.stringValue = value;
    result.delegate = self;
    result.editable = YES;
    return result;
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    const NSInteger row = [tableView_ selectedRow];
    if (row < 0) {
        return;
    }
    NSTextField *textField = obj.object;
    NSString *newName = textField.stringValue;
    NSString *oldName = [self nameAtIndex:row];
    if ([oldName isEqual:newName]) {
        return;
    }
    const BOOL wasDefault = [oldName isEqualToString:[WindowArrangements defaultArrangementName]];
    NSMutableDictionary *dict = [[[iTermUserDefaults userDefaults] objectForKey:WINDOW_ARRANGEMENTS] mutableCopy];
    NSDictionary *value = [dict[oldName] copy];
    if (dict[newName]) {
        iTermWarning *warning = [[iTermWarning alloc] init];
        warning.heading = NSLocalizedStringWithDefaultValue(@"WindowArrangements.ReplaceArrangementTitle", nil, [NSBundle mainBundle], @"Replace Arrangement?", @"Alert title asking whether to replace an existing window arrangement when renaming.");
        warning.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowArrangements.ReplaceArrangementBody", nil, [NSBundle mainBundle], @"An arrangement named “%@” already exists. Would you like to replace it?", @"Alert body when renaming to a name that already exists. %@ is the arrangement name."), newName];
        warning.actionLabels = @[ iTermLocalizedOK(), iTermLocalizedCancel() ];
        warning.cancelLabel = iTermLocalizedCancel();
        warning.warningType = kiTermWarningTypePersistent;
        warning.window = self.view.window;
        if ([warning runModal] == kiTermWarningSelection1) {
            textField.stringValue = oldName;
            return;
        }
        [dict removeObjectForKey:oldName];
    }
    [self pushUndo];
    [dict removeObjectForKey:oldName];
    dict[newName] = value;
    [[iTermUserDefaults userDefaults] setObject:dict forKey:WINDOW_ARRANGEMENTS];
    if (wasDefault) {
        [[iTermUserDefaults userDefaults] setObject:newName forKey:DEFAULT_ARRANGEMENT_KEY];
    }
    [tableView_ reloadData];
    [WindowArrangements postChangeNotification];

    // Select row again
    NSUInteger index = [self indexOfRowNamed:newName];
    if (index != NSNotFound) {
        [tableView_ selectRowIndexes:[NSIndexSet indexSetWithIndex:index]
                byExtendingSelection:NO];
    }
}

- (NSUInteger)indexOfRowNamed:(NSString *)name {
    return [WindowArrangements.allNames indexOfObject:name];
}


- (IBAction)setDefault:(id)sender
{
    int rowid = [tableView_ selectedRow];
    if (rowid < 0) {
        return;
    }
    [WindowArrangements makeDefaultArrangement:[self nameAtIndex:rowid]];

    [tableView_ reloadData];
}

- (void)setDefaultIfNeededAtRow:(int)rowid {
    if ([WindowArrangements count] > 0) {
        if ([WindowArrangements arrangementWithName:[WindowArrangements defaultArrangementName]] == nil) {
            int newDefault = rowid;
            if (newDefault >= [WindowArrangements count]) {
                newDefault = [WindowArrangements count] - 1;
            }
            [WindowArrangements makeDefaultArrangement:[[WindowArrangements allNames] objectAtIndex:newDefault]];
        }
    }
}

- (IBAction)deleteSelectedArrangement:(id)sender {
    NSIndexSet *rows = tableView_.selectedRowIndexes;
    if (rows.count == 0) {
        return;
    }
    [self pushUndo];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    [rows enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL * _Nonnull stop) {
        [names addObject:[self nameAtIndex:idx]];
    }];
    NSMutableDictionary *temp = [NSMutableDictionary dictionaryWithDictionary:[WindowArrangements arrangements]];
    [names enumerateObjectsUsingBlock:^(NSString * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [temp removeObjectForKey:obj];
    }];
    [[iTermUserDefaults userDefaults] setObject:temp forKey:WINDOW_ARRANGEMENTS];
    [self setDefaultIfNeededAtRow:rows.firstIndex];

    [tableView_ reloadData];
    [WindowArrangements postChangeNotification];
}

- (void)keyDown:(NSEvent *)event {
    const unichar key = [[event charactersIgnoringModifiers] characterAtIndex:0];
    if (key == NSDeleteCharacter) {
        [self deleteSelectedArrangement:nil];
    } else {
        [super keyDown:event];
    }
}

- (void)setArrangements:(NSDictionary *)saved {
    [self pushUndo];

    NSString *defaultArrangementName = [NSString castFrom:saved[@"default"]];
    NSDictionary *arrangements = [NSDictionary castFrom:saved[@"arrangements"]];
    [[iTermUserDefaults userDefaults] setObject:arrangements forKey:WINDOW_ARRANGEMENTS];
    [[iTermUserDefaults userDefaults] setObject:defaultArrangementName forKey:DEFAULT_ARRANGEMENT_KEY];
    [WindowArrangements postChangeNotification];
}

- (void)pushUndo {
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setArrangements:)
                                        object:@{ @"default": [WindowArrangements defaultArrangementName] ?: [NSNull null],
                                                  @"arrangements": [[iTermUserDefaults userDefaults] objectForKey:WINDOW_ARRANGEMENTS] ?: @{} }];
}

#pragma mark Delegate methods

- (void)tableViewSelectionDidChange:(NSNotification *)aNotification {
    [self updatePreviewView];
    [self updateActionsEnabled];
}

@end
