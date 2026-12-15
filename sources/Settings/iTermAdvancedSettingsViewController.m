//
//  iTermAdvancedSettingsController.m
//  iTerm
//
//  Created by George Nachman on 3/18/14.
//
//

#import "iTermAdvancedSettingsViewController.h"

#import "DebugLogging.h"
#import "NSApplication+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSTextField+iTerm.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermUserDefaults.h"
#import "iTerm2SharedARC-Swift.h"
#import <objc/runtime.h>

static char iTermAdvancedSettingsTableKey;

@interface iTermTableViewTextField : NSTextField
@property (nonatomic, strong) NSAttributedString *regularAttributedString;
@property (nonatomic, strong) NSAttributedString *selectedAttributedString;

// Called when self is dealloc'ed or when you assign NO to editing.
@property (nonatomic, copy) void (^onEndEditing)(NSString *);

// You're responsible for setting this in controlTextDidBeginEditing and controlTextDidEndEditing
@property (nonatomic) BOOL editing;
@end

@implementation iTermTableViewTextField {
    BOOL _editing;
}

- (void)dealloc {
    [self setEditing:NO];
}

- (void)setEditing:(BOOL)editing {
    if (editing == _editing) {
        return;
    }
    _editing = editing;
    if (!_editing && _onEndEditing) {
        _onEndEditing(self.stringValue);
    }
}

- (BOOL)becomeFirstResponder {
    self.textColor = [NSColor labelColor];
    return YES;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    if (self.editable) {
        return;
    }
    switch (backgroundStyle) {
        case NSBackgroundStyleNormal:
            self.textColor = [NSColor labelColor];
            if (self.regularAttributedString) {
                self.attributedStringValue = self.regularAttributedString;
            }
            break;
        case NSBackgroundStyleEmphasized:
            self.textColor = [NSColor selectedMenuItemTextColor];
            if (self.selectedAttributedString) {
                self.attributedStringValue = self.selectedAttributedString;
            }
            break;

        case NSBackgroundStyleRaised:
        case NSBackgroundStyleLowered:
            break;
    }
}

@end

@interface iTermTableViewTextFieldWrapper : NSTableCellView
@property (nonatomic, copy) void (^onEndEditing)(NSString *);
@property (nonatomic) BOOL ignoreBackgroundStyle;
@end

@implementation iTermTableViewTextFieldWrapper

- (iTermTableViewTextField *)it_textField {
    return self.subviews.firstObject;
}
- (void)setOnEndEditing:(void (^)(NSString *))onEndEditing {
    self.it_textField.onEndEditing = onEndEditing;
}

- (void (^)(NSString *))onEndEditing {
    return self.it_textField.onEndEditing;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    if (self.ignoreBackgroundStyle) {
        return;
    }
    iTermTableViewTextField *textField = self.it_textField;
    [textField setBackgroundStyle:backgroundStyle];
}

@end

@interface NSDictionary (AdvancedSettings)
- (iTermAdvancedSettingType)advancedSettingType;
- (NSComparisonResult)compareAdvancedSettingDicts:(NSDictionary *)other;
@end

// Maps a stable English advanced-settings category name (from kAdvancedSettingCategory, i.e. the
// SECTION_* value) to its localized display name. Used for the category header rows; the English
// value remains the stable grouping/sort key so translation cannot fragment the groups.
static NSString *iTermLocalizedAdvancedSettingCategory(NSString *english) {
    static NSDictionary *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"Tabs": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Tabs", nil, [NSBundle mainBundle], @"Tabs", @"Advanced settings category header"),
            @"Mouse": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Mouse", nil, [NSBundle mainBundle], @"Mouse", @"Advanced settings category header"),
            @"Terminal": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Terminal", nil, [NSBundle mainBundle], @"Terminal", @"Advanced settings category header"),
            @"Hotkey": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Hotkey", nil, [NSBundle mainBundle], @"Hotkey", @"Advanced settings category header"),
            @"General": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.General", nil, [NSBundle mainBundle], @"General", @"Advanced settings category header"),
            @"Drawing": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Drawing", nil, [NSBundle mainBundle], @"Drawing", @"Advanced settings category header"),
            @"Semantic History": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.SemanticHistory", nil, [NSBundle mainBundle], @"Semantic History", @"Advanced settings category header"),
            @"Debugging": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Debugging", nil, [NSBundle mainBundle], @"Debugging", @"Advanced settings category header"),
            @"Session": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Session", nil, [NSBundle mainBundle], @"Session", @"Advanced settings category header"),
            @"Windows": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Windows", nil, [NSBundle mainBundle], @"Windows", @"Advanced settings category header"),
            @"Tmux Integration": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.TmuxIntegration", nil, [NSBundle mainBundle], @"Tmux Integration", @"Advanced settings category header"),
            @"SSH Integration": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.SSHIntegration", nil, [NSBundle mainBundle], @"SSH Integration", @"Advanced settings category header"),
            @"Warnings": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Warnings", nil, [NSBundle mainBundle], @"Warnings", @"Advanced settings category header"),
            @"Pasteboard": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Pasteboard", nil, [NSBundle mainBundle], @"Pasteboard", @"Advanced settings category header"),
            @"Tip of the Day": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.TipOfTheDay", nil, [NSBundle mainBundle], @"Tip of the Day", @"Advanced settings category header"),
            @"Badge": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Badge", nil, [NSBundle mainBundle], @"Badge", @"Advanced settings category header"),
            @"Web Browser": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.WebBrowser", nil, [NSBundle mainBundle], @"Web Browser", @"Advanced settings category header"),
            @"Experimental Features": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.ExperimentalFeatures", nil, [NSBundle mainBundle], @"Experimental Features", @"Advanced settings category header"),
            @"Scripting": NSLocalizedStringWithDefaultValue(@"AdvancedSettingsCategory.Scripting", nil, [NSBundle mainBundle], @"Scripting", @"Advanced settings category header"),
        };
    });
    return map[english] ?: english;
}

@implementation NSDictionary (AdvancedSettings)

- (iTermAdvancedSettingType)advancedSettingType {
    return (iTermAdvancedSettingType)[[self objectForKey:kAdvancedSettingType] intValue];
}

- (NSComparisonResult)compareAdvancedSettingDicts:(NSDictionary *)other {
    // Group by category first, then alphabetize within a category by description. The category
    // headers display the localized category name, so order the groups by that localized name
    // (not the stable English key) so the on-screen group order is alphabetical for the user. The
    // English-to-localized mapping is deterministic, so grouping stays stable.
    return [iTermAdvancedSettingsViewController compareAdvancedSettingDict:self
                                                                   toDict:other
                                                   localizedCategoryBlock:^NSString *(NSString *englishCategory) {
        return iTermLocalizedAdvancedSettingCategory(englishCategory);
    }];
}

@end

static NSDictionary *gIntrospection;

@interface iTermAdvancedSettingsViewController()<NSTextFieldDelegate>
@end

@interface iTermAdvancedSettingsTableView: NSTableView
@end

@implementation iTermAdvancedSettingsTableView

// Corbin Dunn is my hero
// https://stackoverflow.com/questions/7101237/respond-to-mouse-events-in-text-field-in-view-based-table-view
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if ([responder isKindOfClass:[iTermTableViewTextField class]]) {
        return YES;
    }
    return [super validateProposedFirstResponder:responder forEvent:event];
}

@end

@implementation iTermAdvancedSettingsViewController {
    IBOutlet NSTableColumn *_settingColumn;
    IBOutlet NSTableColumn *_valueColumn;
    IBOutlet NSSearchField *_searchField;
    IBOutlet NSTableView *_tableView;
    IBOutlet NSButton *_excludeDefaults;
    BOOL _setUp;

    NSArray *_filteredAdvancedSettings;
    NSArray<iTermPreferencesSearchDocument *> *_docs;
}

+ (NSDictionary *)settingsDictionary {
    static NSDictionary *settings;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary *temp = [NSMutableDictionary dictionary];
        for (NSDictionary *setting in [self advancedSettings]) {
            temp[setting[kAdvancedSettingIdentifier]] = setting;
        }
        settings = temp;
    });
    return settings;
}

+ (NSComparisonResult)compareAdvancedSettingDict:(NSDictionary *)lhs
                                          toDict:(NSDictionary *)rhs
                          localizedCategoryBlock:(NSString *(^)(NSString *englishCategory))localizedCategoryBlock {
    NSString *lhsCategory = localizedCategoryBlock(lhs[kAdvancedSettingCategory]);
    NSString *rhsCategory = localizedCategoryBlock(rhs[kAdvancedSettingCategory]);
    // Locale-aware, Finder-style ordering (handles accents/CJK and embedded numbers naturally)
    // since both the category and description are localized text.
    NSComparisonResult categoryOrder = [lhsCategory localizedStandardCompare:rhsCategory];
    if (categoryOrder != NSOrderedSame) {
        return categoryOrder;
    }
    return [lhs[kAdvancedSettingDescription] localizedStandardCompare:rhs[kAdvancedSettingDescription]];
}

+ (NSArray<NSDictionary *> *)sortedAdvancedSettings {
    static NSArray *sortedAdvancedSettings;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray *advancedSettings = [self advancedSettings];
        sortedAdvancedSettings = [advancedSettings sortedArrayUsingSelector:@selector(compareAdvancedSettingDicts:)];
    });
   return sortedAdvancedSettings;
}

+ (NSString *)localizedCategory:(NSString *)englishCategory {
    return iTermLocalizedAdvancedSettingCategory(englishCategory);
}

+ (NSArray *)groupedSettingsArrayFromSortedArray:(NSArray *)sorted {
    // Insert a category header (a bare NSString row) whenever the category changes. Dedupe on
    // the stable English category from kAdvancedSettingCategory; display the localized name. The
    // description is already just the body text (no "Category: " prefix), so it is used as-is.
    NSString *previousCategory = nil;
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *dict in sorted) {
        NSString *category = dict[kAdvancedSettingCategory];
        // previousCategory is nil for the first setting. -isEqualToString: is declared
        // nonnull and returns NO for nil, so the first setting always starts a category.
        if (!previousCategory || ![category isEqualToString:previousCategory]) {
            previousCategory = [category copy];
            [result addObject:iTermLocalizedAdvancedSettingCategory(category)];
        }
        [result addObject:dict];
    }
    return result;
}

+ (NSArray<NSDictionary *> *)advancedSettings {
    static NSMutableArray *settings;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        settings = [NSMutableArray array];
        [iTermAdvancedSettingsModel enumerateDictionaries:^(NSDictionary *dict) {
            [settings addObject:dict];
        }];
    });

    return settings;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // For reasons I don't understand the tableview outlives this view by a small amount.
    // To reproduce, select a row in advanced prefs. Switch to the profiles tab. Press esc to close
    // the prefs window. Doesn't reproduce all the time.
    _tableView.delegate = nil;
    _tableView.dataSource = nil;
}

- (void)awakeFromNib {
    // Its view is in iTermAdvancedSettingsViewController.xib, loaded on first use: the classic
    // window's PreferencePanel.xib wakes this before that, without outlets.
    if (_setUp || !_tableView) {
        return;
    }
    _setUp = YES;
    [_tableView setFloatsGroupRows:YES];
    [_tableView setGridColor:[NSColor clearColor]];
    [_tableView setGridStyleMask:NSTableViewGridNone];
    [_tableView setIntercellSpacing:NSMakeSize(0, 0)];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(advancedSettingsDidChange:)
                                                 name:iTermAdvancedSettingsDidChange
                                               object:nil];
    // Rows are as tall as their wrapped descriptions, which rewrap when the columns resize (the
    // new Settings window fits them to its width).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(columnDidResize:)
                                                 name:NSTableViewColumnDidResizeNotification
                                               object:_tableView];
}

- (void)columnDidResize:(NSNotification *)notification {
    [_tableView noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _tableView.numberOfRows)]];
}

- (NSMutableAttributedString *)attributedStringForString:(NSString *)string
                                                    size:(CGFloat)size
                                               topMargin:(CGFloat)topMargin
                                                selected:(BOOL)selected
                                                    bold:(BOOL)bold {
    NSDictionary *spacerAttributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:topMargin] };
    NSAttributedString *topSpacer = [[NSAttributedString alloc] initWithString:@"\n"
                                                                    attributes:spacerAttributes];
    NSColor *textColor;
    if (selected) {
        textColor = [NSColor selectedMenuItemTextColor];
    } else {
        textColor = [NSColor labelColor];
    }
    NSDictionary *attributes =
        @{ NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
           NSForegroundColorAttributeName: textColor };
    NSAttributedString *title = [[NSAttributedString alloc] initWithString:string
                                                                attributes:attributes];
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    [result appendAttributedString:topSpacer];
    [result appendAttributedString:title];
    return result;
}

- (NSAttributedString *)attributedStringForGroupNamed:(NSString *)groupName {
    return [self attributedStringForString:groupName size:20 topMargin:8 selected:NO bold:YES];
}

- (iTermTableViewTextField *)viewForImmutableAttributedString:(NSAttributedString *)attributedString
                                                     selected:(NSAttributedString *)selectedAttributedString{
    iTermTableViewTextField *textField = [_tableView makeViewWithIdentifier:@"attributedstring" owner:self] ?: [[iTermTableViewTextField alloc] init];
    textField.delegate = nil;
    textField.identifier = @"attributedstring";
    textField.usesSingleLineMode = NO;
    textField.regularAttributedString = attributedString;
    textField.selectedAttributedString = selectedAttributedString;
    textField.bezeled = NO;
    textField.editable = NO;
    textField.selectable = NO;
    textField.drawsBackground = NO;
    return textField;
}

- (NSView *)onOffViewWithValue:(BOOL)on row:(int)row {
    NSPopUpButton *button = [_tableView makeViewWithIdentifier:@"onoff" owner:self] ?: [[NSPopUpButton alloc] init];
    [button it_setAssociatedObject:@(row) forKey:&iTermAdvancedSettingsTableKey];
    [button setTarget:self];
    [button setAction:@selector(toggleOnOff:)];
    button.identifier = @"onoff";
    [button.menu removeAllItems];
    [button.menu addItemWithTitle:iTermLocalizedNo() action:nil keyEquivalent:@""];
    [button.menu addItemWithTitle:iTermLocalizedYes() action:nil keyEquivalent:@""];
    [button selectItemAtIndex:on ? 1 : 0];
    return button;
}

- (void)toggleOnOff:(NSPopUpButton *)sender {
    const int row = [[sender it_associatedObjectForKey:&iTermAdvancedSettingsTableKey] intValue];
    const NSInteger index = sender.indexOfSelectedItem;
    const BOOL value = index == 0 ? NO : YES;
    NSArray *settings = [self filteredAdvancedSettings];
    NSDictionary *dict = settings[row];
    NSString *identifier = dict[kAdvancedSettingIdentifier];
    NSString *selectorName = dict[kAdvancedSettingSetter];
    if (selectorName) {
        SEL selector = NSSelectorFromString(selectorName);
        id newValue = [iTermAdvancedSettingsModel performSelector:selector withObject:@(value)];
        [sender selectItemAtIndex:[newValue boolValue] ? 1 : 0];
    } else {
        [[iTermUserDefaults userDefaults] setBool:value
                                                forKey:identifier];
    }
}

- (id)objectForRow:(int)row {
    NSArray *settings = [self filteredAdvancedSettings];
    NSDictionary *dict = settings[row];
    NSString *identifier = dict[kAdvancedSettingIdentifier];
    // TODO: Update this when there are tristate secure defaults.
    return [[iTermUserDefaults userDefaults] objectForKey:identifier];
}

// 0 = unknown, 1 = off, 2 = on
- (NSView *)tristateViewWithValue:(int)tristate row:(int)row {
    NSPopUpButton *button = [_tableView makeViewWithIdentifier:@"tristate" owner:self] ?: [[NSPopUpButton alloc] init];
    [button it_setAssociatedObject:@(row) forKey:&iTermAdvancedSettingsTableKey];
    [button setTarget:self];
    [button setAction:@selector(toggleTristate:)];
    button.identifier = @"tristate";
    [button.menu removeAllItems];
    [button.menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AdvancedSettings.Unspecified", nil, [NSBundle mainBundle], @"Unspecified", @"Tristate advanced setting value meaning not yet set") action:nil keyEquivalent:@""];
    [button.menu addItemWithTitle:iTermLocalizedNo() action:nil keyEquivalent:@""];
    [button.menu addItemWithTitle:iTermLocalizedYes() action:nil keyEquivalent:@""];

    NSNumber *value = [self objectForRow:row];
    if (!value) {
        [button selectItemAtIndex:0];
    } else {
        [button selectItemAtIndex:value.boolValue ? 2 : 1];
    }
    return button;
}

- (void)toggleTristate:(NSPopUpButton *)sender {
    const int row = [[sender it_associatedObjectForKey:&iTermAdvancedSettingsTableKey] intValue];
    const NSInteger value = sender.indexOfSelectedItem;
    NSArray *settings = [self filteredAdvancedSettings];
    NSDictionary *dict = settings[row];
    NSString *identifier = dict[kAdvancedSettingIdentifier];
    // TODO: Update this when there are tristate secure defaults.
    if (value == 0) {
        [[iTermUserDefaults userDefaults] removeObjectForKey:identifier];
    } else {
        [[iTermUserDefaults userDefaults] setBool:value == 2
                                                forKey:identifier];
    }
}

- (NSView *)enumViewWithValue:(int)value options:(NSArray<NSString *> *)options row:(int)row {
    NSPopUpButton *button = [_tableView makeViewWithIdentifier:@"enum" owner:self] ?: [[NSPopUpButton alloc] init];
    [button it_setAssociatedObject:@(row) forKey:&iTermAdvancedSettingsTableKey];
    [button setTarget:self];
    [button setAction:@selector(changeEnum:)];
    button.identifier = @"enum";
    [button.menu removeAllItems];
    for (NSString *title in options) {
        [button.menu addItemWithTitle:title action:nil keyEquivalent:@""];
    }
    if (value >= 0 && value < options.count) {
        [button selectItemAtIndex:value];
    }
    return button;
}

- (void)changeEnum:(NSPopUpButton *)sender {
    const int row = [[sender it_associatedObjectForKey:&iTermAdvancedSettingsTableKey] intValue];
    const NSInteger index = sender.indexOfSelectedItem;
    NSArray *settings = [self filteredAdvancedSettings];
    NSDictionary *dict = settings[row];
    NSString *identifier = dict[kAdvancedSettingIdentifier];
    [[iTermUserDefaults userDefaults] setInteger:index forKey:identifier];
}

- (iTermTableViewTextFieldWrapper *)viewForMutableString:(NSString *)string row:(int)row {
    iTermTableViewTextFieldWrapper *wrapper = [_tableView makeViewWithIdentifier:@"mutablestring" owner:self] ?: [[iTermTableViewTextFieldWrapper alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    wrapper.ignoreBackgroundStyle = YES;
    wrapper.frame = NSMakeRect(0, 0, 100, 100);
    iTermTableViewTextField *textField = wrapper.subviews.firstObject ?: [[iTermTableViewTextField alloc] init];
    [wrapper addSubview:textField];
    [textField it_setAssociatedObject:@(row) forKey:&iTermAdvancedSettingsTableKey];
    textField.delegate = self;
    textField.identifier = @"mutablestring";
    textField.editable = YES;
    textField.selectable = YES;
    textField.stringValue = string;
    textField.bezeled = YES;
    textField.drawsBackground = YES;
    textField.backgroundColor = [NSColor textBackgroundColor];
    textField.textColor = [NSColor labelColor];
    textField.usesSingleLineMode = YES;
    [textField sizeToFit];
    textField.frame = NSMakeRect(0, (wrapper.frame.size.height - textField.frame.size.height) / 2.0, wrapper.frame.size.width, textField.frame.size.height);
    wrapper.autoresizesSubviews = YES;
    textField.autoresizingMask = (NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin);
    return wrapper;
}

- (BOOL)description:(NSString *)description matchesQuery:(NSArray *)queryWords {
    for (NSString *word in queryWords) {
        if (word.length == 0) {
            continue;
        }
        if ([description rangeOfString:word options:NSCaseInsensitiveSearch].location == NSNotFound) {
            return NO;
        }
    }
    return YES;
}

- (NSArray *)filteredAdvancedSettings {
    if (!_filteredAdvancedSettings) {
        NSArray *settings;

        if (_searchField.stringValue.length == 0) {
            settings = [[self class] sortedAdvancedSettings];
        } else {
            NSMutableArray *result = [NSMutableArray array];
            NSArray *parts = [_searchField.stringValue componentsSeparatedByString:@" "];
            NSArray *sortedSettings = [[self class] sortedAdvancedSettings];
            for (NSDictionary *dict in sortedSettings) {
                // Match against the description plus both the English category (stable key) and its
                // localized display name, so searching for a category word finds all its settings.
                NSString *category = dict[kAdvancedSettingCategory];
                NSString *searchable = [NSString stringWithFormat:@"%@ %@ %@",
                                        [iTermSettingsPath searchableDescriptionOfAdvancedSetting:dict[kAdvancedSettingIdentifier]
                                                                                      description:dict[kAdvancedSettingDescription]],
                                        category,
                                        iTermLocalizedAdvancedSettingCategory(category)];
                if ([self description:searchable matchesQuery:parts]) {
                    [result addObject:dict];
                }
            }

            settings = result;
        }
        if (_excludeDefaults.state == NSControlStateValueOn) {
            settings = [settings filteredArrayUsingBlock:^BOOL(id obj) {
                NSDictionary *dict = [NSDictionary castFrom:obj];
                if (!dict) {
                    return YES;
                }
                id defaultValue = dict[kAdvancedSettingDefaultValue];
                NSObject *value = [self valueInDictionary:dict];
                if (value == nil || [NSObject object:defaultValue isApproximatelyEqualToObject:value epsilon:0.0001]) {
                    return NO;
                }
                return YES;
            }];
        }
        _filteredAdvancedSettings = [[self class] groupedSettingsArrayFromSortedArray:settings];
    }

    return _filteredAdvancedSettings;
}

- (void)advancedSettingsDidChange:(NSNotification *)notification {
    if (dispatch_queue_get_label(NULL) != dispatch_queue_get_label(dispatch_get_main_queue())) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self advancedSettingsDidChange:notification];
        });
        return;
    }
    id firstResponder = self.view.window.firstResponder;
    if ([firstResponder isKindOfClass:[NSTextView class]]) {
        if ([[firstResponder delegate] isKindOfClass:[iTermTableViewTextField class]]) {
            return;
        }
    }
    _filteredAdvancedSettings = nil;
    [_tableView reloadData];
}

#pragma mark - Actions

- (IBAction)toggleExcludeDefaults:(id)sender {
    [self reloadForNewFilter];
}

// Shows what the filter matches from the top. The old scroll position would leave the first
// match wherever the old list had it, perhaps under a floating section header.
- (void)reloadForNewFilter {
    _filteredAdvancedSettings = nil;
    [_tableView reloadData];
    if (_tableView.numberOfRows > 0) {
        [_tableView scrollRowToVisible:0];
    }
}

#pragma mark - NSTableViewDelegate

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    NSArray *settings = [self filteredAdvancedSettings];
    id obj = settings[row];
    if ([obj isKindOfClass:[NSString class]]) {
        return [[self attributedStringForGroupNamed:obj] size].height + 14;
    } else {
        NSAttributedString *attributedString = [self attributedStringForSettingAtRow:row selected:NO];
        CGFloat height = [attributedString heightForWidth:tableView.tableColumns[0].width] + 8;
        return MAX(30, height);
    }
}

- (NSAttributedString *)attributedStringForSettingWithName:(NSString *)description
                                                  subtitle:(NSString *)subtitle
                                                  selected:(BOOL)selected {
    NSMutableAttributedString *attributedDescription =
    [self attributedStringForString:description
                               size:[NSFont systemFontSize]
                          topMargin:2
                           selected:selected
                               bold:NO];
    if (subtitle) {
        NSColor *color;
        if (selected) {
            color = [[NSColor selectedMenuItemTextColor] colorWithAlphaComponent:0.5];
        } else {
            color = [NSColor secondaryLabelColor];
        }
        NSDictionary *attributes = @{ NSForegroundColorAttributeName: color,
                                      NSFontAttributeName: [NSFont systemFontOfSize:11] };
        NSAttributedString *attributedSubtitle =
        [[NSAttributedString alloc] initWithString:subtitle
                                        attributes:attributes];
        [attributedDescription appendAttributedString:attributedSubtitle];
    }
    return attributedDescription;
}

- (NSAttributedString *)attributedStringForSettingAtRow:(NSInteger)row selected:(BOOL)selected {
    NSArray *settings = [self filteredAdvancedSettings];
    NSDictionary *dict = settings[row];
    // A description that names a place in Settings gets its path here, when it's shown.
    NSString *description = [iTermSettingsPath displayedDescriptionOfAdvancedSetting:dict[kAdvancedSettingIdentifier]
                                                                         description:dict[kAdvancedSettingDescription]];
    NSUInteger newline = [description rangeOfString:@"\n"].location;
    NSString *subtitle = nil;
    if (newline != NSNotFound) {
        subtitle = [description substringFromIndex:newline];
        description = [description substringToIndex:newline];
    }
    return [self attributedStringForSettingWithName:description subtitle:subtitle selected:selected];
}

- (id)valueInDictionary:(NSDictionary *)dict {
    NSString *identifier = dict[kAdvancedSettingIdentifier];
    NSString *getter = dict[kAdvancedSettingGetter];
    if (getter) {
        SEL selector = NSSelectorFromString(getter);
        return [iTermAdvancedSettingsModel performSelector:selector];
    } else {
        return [[iTermUserDefaults userDefaults] objectForKey:identifier];
    }
}

static void iTermAdvancedSettingsSaveSecureString(NSDictionary *dict, NSString *value) {
    NSString *selectorName = dict[kAdvancedSettingSetter];
    assert(selectorName);
    SEL selector = NSSelectorFromString(selectorName);
    [iTermAdvancedSettingsModel performSelector:selector
                                     withObject:value];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    NSArray *settings = [self filteredAdvancedSettings];
    id obj = settings[row];
    if ([obj isKindOfClass:[NSString class]]) {
        return [self viewForImmutableAttributedString:[self attributedStringForGroupNamed:obj]
                                             selected:[self attributedStringForGroupNamed:obj]];
    }

    if (tableColumn == _settingColumn) {

        iTermTableViewTextField *textField = [self viewForImmutableAttributedString:[self attributedStringForSettingAtRow:row selected:NO]
                                                                           selected:[self attributedStringForSettingAtRow:row selected:YES]];
        NSTableRowView *rowView = [tableView rowViewAtRow:row makeIfNecessary:NO];
        if (rowView) {
            // An explicit call to rowViewAtRow:makeIfNecessary:YES as in
            // -selectRowIndex: is needed for this to be initialized correctly
            // if the background style is not default. If there's no rowView at
            // the time this is called, the backgroundStyle never gets initialized.
            // I think I'm going to become a farmer.
            textField.backgroundStyle = [rowView interiorBackgroundStyle];
        }
        return textField;
    } else if (tableColumn == _valueColumn) {
        NSDictionary *dict = settings[row];
        NSObject *value = [self valueInDictionary:dict];
        if (!value) {
            value = dict[kAdvancedSettingDefaultValue];
        }
        switch ([dict advancedSettingType]) {
            case kiTermAdvancedSettingTypeBoolean: {
                NSNumber *n = (NSNumber *)value;
                return [self onOffViewWithValue:n.boolValue row:row];
            }
            case kiTermAdvancedSettingTypeOptionalBoolean: {
                int tristate;
                if ([value isKindOfClass:[NSNull class]]) {
                    tristate = 0;
                } else if (![(NSNumber *)value boolValue]) {
                    tristate = 1;
                } else {
                    tristate = 2;
                }
                return [self tristateViewWithValue:tristate row:row];
            }

            case kiTermAdvancedSettingTypeIntEnum: {
                NSNumber *n = (NSNumber *)value;
                return [self enumViewWithValue:n.intValue
                                       options:dict[kAdvancedSettingOptions]
                                           row:row];
            }

            case kiTermAdvancedSettingTypeFloat:
            case kiTermAdvancedSettingTypeInteger: {
                iTermTableViewTextFieldWrapper *wrapper = [self viewForMutableString:[NSString stringWithFormat:@"%@", value] row:row];
                NSTableRowView *rowView = [tableView rowViewAtRow:row makeIfNecessary:NO];
                if (rowView) {
                    wrapper.backgroundStyle = [rowView interiorBackgroundStyle];
                }
                return wrapper;
            }

            case kiTermAdvancedSettingTypeString: {
                iTermTableViewTextFieldWrapper *wrapper = [self viewForMutableString:(NSString *)value row:row];
                NSTableRowView *rowView = [tableView rowViewAtRow:row makeIfNecessary:NO];
                if (rowView) {
                    wrapper.backgroundStyle = [rowView interiorBackgroundStyle];
                }
                if (dict[kAdvancedSettingSetter]) {
                    wrapper.onEndEditing = ^(NSString *value) {
                        iTermAdvancedSettingsSaveSecureString(dict, value);
                    };
                }

                return wrapper;
            }
        }
    } else {
        return nil;
    }
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return [[self filteredAdvancedSettings] count];
}


- (BOOL)tableView:(NSTableView *)aTableView
      shouldEditTableColumn:(NSTableColumn *)aTableColumn
              row:(NSInteger)rowIndex {
    NSArray *settings = [self filteredAdvancedSettings];
    id obj = settings[rowIndex];
    if ([obj isKindOfClass:[NSString class]]) {
        return NO;
    }

    return aTableColumn == _valueColumn;
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
    NSArray *settings = [self filteredAdvancedSettings];
    id obj = settings[row];
    return ([obj isKindOfClass:[NSString class]]);
}

#pragma mark - NSControl Delegate

- (void)controlTextDidChange:(NSNotification *)aNotification {
    if ([aNotification object] == _searchField) {
        [self reloadForNewFilter];
    } else {
        NSTextField *textField = aNotification.object;
        NSNumber *associatedObject = [textField it_associatedObjectForKey:&iTermAdvancedSettingsTableKey];
        if (!associatedObject) {
            return;
        }
        const int row = [associatedObject intValue];
        NSString *string = textField.stringValue;
        NSArray *settings = [self filteredAdvancedSettings];
        NSDictionary *dict = settings[row];
        NSString *identifier = dict[kAdvancedSettingIdentifier];
        // TODO: Update this when there are string/numeric secure defaults.
        switch ([dict advancedSettingType]) {
            case kiTermAdvancedSettingTypeBoolean:
            case kiTermAdvancedSettingTypeOptionalBoolean:
            case kiTermAdvancedSettingTypeIntEnum:
                assert(NO);
                break;

            case kiTermAdvancedSettingTypeFloat:
                [[iTermUserDefaults userDefaults] setFloat:string.floatValue
                                                         forKey:identifier];
                break;

            case kiTermAdvancedSettingTypeInteger:
                [[iTermUserDefaults userDefaults] setInteger:string.integerValue
                                                           forKey:identifier];
                break;

            case kiTermAdvancedSettingTypeString: {
                NSString *selectorName = dict[kAdvancedSettingSetter];
                if (!selectorName) {
                    [[iTermUserDefaults userDefaults] setObject:string
                                                              forKey:identifier];
                }
                break;
            }
        }
    }
}

- (void)controlTextDidBeginEditing:(NSNotification *)obj {
    iTermTableViewTextField *textField = [iTermTableViewTextField castFrom:obj.object];
    NSNumber *associatedObject = [textField it_associatedObjectForKey:&iTermAdvancedSettingsTableKey];
    if (!associatedObject) {
        return;
    }
    [textField setEditing:YES];
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    if ([obj object] == _searchField) {
        return;
    }
    iTermTableViewTextField *textField = obj.object;
    NSNumber *associatedObject = [textField it_associatedObjectForKey:&iTermAdvancedSettingsTableKey];
    if (!associatedObject) {
        return;
    }
    const int row = [associatedObject intValue];
    NSString *string = textField.stringValue;
    NSArray *settings = [self filteredAdvancedSettings];
    if (row < 0 || row >= settings.count) {
        return;
    }
    NSDictionary *dict = settings[row];
    switch ([dict advancedSettingType]) {
        case kiTermAdvancedSettingTypeBoolean:
        case kiTermAdvancedSettingTypeOptionalBoolean:
        case kiTermAdvancedSettingTypeIntEnum:
            RLog(@"A popup ended editing somehow");
            break;

        case kiTermAdvancedSettingTypeFloat:
            textField.stringValue = [NSString stringWithFormat:@"%@", @([string doubleValue])];
            break;

        case kiTermAdvancedSettingTypeInteger:
            textField.integerValue = string.integerValue;
            break;

        case kiTermAdvancedSettingTypeString:
            [textField setEditing:NO];
            break;
    }

    NSTableRowView *rowView = [_tableView rowViewAtRow:row makeIfNecessary:NO];
    if (rowView) {
        textField.backgroundStyle = [rowView interiorBackgroundStyle];
    }
    if (_excludeDefaults.state == NSControlStateValueOn) {
        _filteredAdvancedSettings = nil;
        [_tableView reloadData];
    }
}

#pragma mark - iTermSearchableViewController

- (NSString *)documentOwnerIdentifier {
    return NSStringFromClass(self.class);
}

- (NSArray<iTermPreferencesSearchDocument *> *)searchableViewControllerDocuments {
    if (!_docs) {
        _docs = [[iTermAdvancedSettingsViewController sortedAdvancedSettings] mapWithBlock:^id(NSDictionary *dict) {
            iTermPreferencesSearchDocument *doc = [iTermPreferencesSearchDocument documentWithDisplayName:NSLocalizedStringWithDefaultValue(@"AdvancedSettings.DisplayName", nil, [NSBundle mainBundle], @"Advanced Preferences…", @"Display name of the Advanced Preferences section in settings search")  // dict[kAdvancedSettingDescription]
                                                                                               identifier:@"Advanced Preferences"  // dict[kAdvancedSettingIdentifier]
                                                                                           keywordPhrases:@[ [iTermSettingsPath searchableDescriptionOfAdvancedSetting:dict[kAdvancedSettingIdentifier] description:dict[kAdvancedSettingDescription]], dict[kAdvancedSettingCategory], iTermLocalizedAdvancedSettingCategory(dict[kAdvancedSettingCategory]) ]
                                                                                             profileTypes:ProfileTypeAll];
            doc.queryIndependentScore = -1;
            doc.ownerIdentifier = self.documentOwnerIdentifier;
            return doc;
        }];
    }
    return _docs;
}

- (NSInteger)indexOfIdentifier:(NSString *)identifier {
    return [self.filteredAdvancedSettings indexOfObjectPassingTest:^BOOL(NSDictionary * _Nonnull dict, NSUInteger idx, BOOL * _Nonnull stop) {
        if (![dict isKindOfClass:[NSDictionary class]]) {
            return NO;
        }
        return [dict[kAdvancedSettingIdentifier] isEqualToString:identifier];
    }];
}

- (void)revealAdvancedSettingWithIdentifier:(NSString *)identifier query:(NSString *)query {
    DLog(@"Reveal %@ for query %@", identifier, query);
    // The view, and so the search field, may not be loaded yet.
    [self view];
    _searchField.stringValue = query;
    _excludeDefaults.state = NSControlStateValueOff;
    [self reloadForNewFilter];
    const NSUInteger index = [self indexOfIdentifier:identifier];
    if (index == NSNotFound) {
        return;
    }
    [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [_tableView it_scrollRowToVisibleBelowFloatingGroupRow:index];
}

- (NSView *)searchableViewControllerRevealItemForDocument:(iTermPreferencesSearchDocument *)document
                                                 forQuery:(NSString *)query
                                            willChangeTab:(BOOL *)willChangeTab {
    *willChangeTab = NO;
    NSUInteger index = [self indexOfIdentifier:document.identifier];
    if (index == NSNotFound) {
        // Remove the existing search query and try again
        _filteredAdvancedSettings = nil;
        _excludeDefaults.state = NSControlStateValueOff;
        [_tableView reloadData];
        index = [self indexOfIdentifier:document.identifier];
        
        if (index == NSNotFound) {
            // Pull the query from the prefs search engine and try again
            _searchField.stringValue = query;
            _filteredAdvancedSettings = nil;
            [_tableView reloadData];
            return _tableView.enclosingScrollView;
        }
    }
    [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    [_tableView it_scrollRowToVisibleBelowFloatingGroupRow:index];
    return [_tableView viewAtColumn:0 row:index makeIfNecessary:YES];
}

@end
