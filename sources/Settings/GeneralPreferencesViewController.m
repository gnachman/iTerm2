//
//  GeneralPreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/6/14.
//
//

#import "GeneralPreferencesViewController.h"

#import "iTermMigrationHelper.h"
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "NSBundle+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSTextField+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PasteboardHistory.h"
#import "RegexKitLite.h"
#import "WindowArrangements.h"
#import "iTerm2SharedARC-Swift.h"
#import "TaskNotifier.h"
#import "iTermSlider.h"
#import "NSObject+iTerm.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedGPUSettingsViewController.h"
#import "iTermApplicationDelegate.h"
#import "iTermBuriedSessions.h"
#import "iTermHotKeyController.h"
#import "iTermNotificationCenter.h"
#import "iTermRemotePreferences.h"
#import "iTermScriptsMenuController.h"
#import "iTermShellHistoryController.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"
#import "iTermWarning.h"
#import <SSKeychain/SSKeychain.h>

@interface GeneralPreferencesViewController () <NSTextFieldDelegate>
@end

enum {
    kUseSystemWindowRestorationSettingTag = 0,
    kOpenDefaultWindowArrangementTag = 1,
    kDontOpenAnyWindowsTag= 2
};

static NSString *const kAIManualModelIDKey = @"id";
static NSString *const kAIManualModelNameKey = @"name";
static NSString *const kAIManualModelURLKey = @"url";
static NSString *const kAIManualModelAPIKey = @"api";
static NSString *const kAIManualModelContextWindowTokensKey = @"contextWindowTokens";
static NSString *const kAIManualModelMaxResponseTokensKey = @"maxResponseTokens";
static NSString *const kAIManualModelHostedCodeInterpreterKey = @"hostedCodeInterpreter";
static NSString *const kAIManualModelHostedFileSearchKey = @"hostedFileSearch";
static NSString *const kAIManualModelHostedWebSearchKey = @"hostedWebSearch";
static NSString *const kAIManualModelFunctionCallingKey = @"functionCalling";
static NSString *const kAIManualModelStreamingKey = @"streaming";
static NSString *const kAIManualModelVisionKey = @"vision";
static NSString *const kAIManualModelVectorStoreKey = @"vectorStore";
static NSString *const kAIManualModelSupportsTemperatureKey = @"supportsTemperature";
static NSString *const kAIManualModelConfigurableThinkingKey = @"configurableThinking";
static NSString *const kAIManualModelDynamicModelsKey = @"dynamicModels";
// For a dynamic entry, the single discovered model the user chose from the popup.
// Empty/absent = expose every discovered model. Must match
// LLMMetadata.ManualModelKey.dynamicSelectedModel.
static NSString *const kAIManualModelDynamicSelectedModelKey = @"dynamicSelectedModel";
// Array of {"name","value"} dictionaries. Must match LLMMetadata.ManualModelKey.customHeaders.
static NSString *const kAIManualModelCustomHeadersKey = @"customHeaders";
// Which key authorizes the model: an AIModelCredential.storedValue. Absent only
// in configurations saved before Automatic became host-bound, which
// LLMMetadata.credential(configuration:...) reads specially. Must match
// LLMMetadata.ManualModelKey.credential.
static NSString *const kAIManualModelCredentialKey = @"credential";
// Never persisted. A duplicated configuration gets a new ID, so this carries the
// original's ID into the editor so it can offer the original's own key.
static NSString *const kAIManualModelKeySourceIDKey = @"keySourceID";

// Tags for the editor's API key popup. A vendor's stored key uses the vendor's
// raw value, which is never negative.
static const NSInteger kAICredentialTagAutomatic = -1;
static const NSInteger kAICredentialTagModelKey = -2;
static const NSInteger kAICredentialTagNone = -3;
// The API key popup's width when its title is short, which leaves room for the
// key field beside it.
static const CGFloat kAICredentialPopupMinimumWidth = 210;

// Shows a non-blocking sheet on `window` with just an OK button.
static void iTermGeneralPreferencesShowSheet(NSString *heading, NSString *body, NSWindow *window) {
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.heading = heading;
    warning.title = body;
    warning.actionLabels = @[ iTermLocalizedOK() ];
    warning.warningType = kiTermWarningTypePersistent;
    warning.window = window;
    [warning runModalAsync:^(iTermWarningSelection selection, iTermWarning *shownWarning) {}];
}

// The two hints that explain a withheld API key. Shared by the main AI panel
// (under the default-model popup) and the manual model editor's own hint, so
// the same model can never be described two different ways in two places
// (issue 13021). Worded without "below", since only the editor has the Custom
// headers table beneath it.
static NSString *iTermAIKeyHintSelfHosted(void) {
    // The second clause is conditional, matching AIWithheldKeyAdvice: plain
    // Ollama or LM Studio on localhost needs no credential at all, and a bare
    // imperative would send those users to the Custom headers table for
    // nothing.
    return NSLocalizedStringWithDefaultValue(@"AIKeyHint.SelfHosted", nil, [NSBundle mainBundle], @"No API key is sent to a local endpoint. If it requires authentication, use a custom header.", @"Hint shown when the model URL is on the local network, where iTerm2 withholds the API key");
}

static NSString *const kAIManualModelsDefaultColumn = @"default";
static NSString *const kAIManualModelsModelColumn = @"model";
static NSString *const kAIManualModelsAPIColumn = @"api";
static NSString *const kAIManualModelsEndpointColumn = @"endpoint";
static NSString *const kAIDefaultModelProviderPrefix = @"provider:";
static NSString *const kAIDefaultModelManualPrefix = @"manual:";

// Preset-popup tag scheme for the manual model editor: Custom is -1, catalog
// model presets use their index (0..n-1), and provider presets (OpenAI-compatible
// gateways) use their index plus this base so the two lists never collide.
static const NSInteger kAIProviderPresetTagBase = 100000;

typedef NS_ENUM(NSInteger, iTermManualAIModelManagerResponse) {
    iTermManualAIModelManagerResponseAdd = 1001,
    iTermManualAIModelManagerResponseEdit,
    iTermManualAIModelManagerResponseDuplicate,
    iTermManualAIModelManagerResponseDelete,
    iTermManualAIModelManagerResponseDefault
};

static NSInteger iTermManualAIModelIntegerValue(NSDictionary *configuration,
                                                NSString *key,
                                                NSInteger fallback) {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }
    return fallback;
}

static BOOL iTermManualAIModelBoolValue(NSDictionary *configuration, NSString *key) {
    id value = configuration[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}

static NSString *iTermTitleForAIAPI(iTermAIAPI api) {
    switch (api) {
        case iTermAIAPIResponses:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.Responses", nil, [NSBundle mainBundle], @"Responses", @"Name of the Responses AI API");
        case iTermAIAPIChatCompletions:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletions", nil, [NSBundle mainBundle], @"Chat Completions", @"Name of the Chat Completions AI API");
        case iTermAIAPICompletions:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.Completions", nil, [NSBundle mainBundle], @"Completions", @"Name of the Completions AI API");
        case iTermAIAPIGemini:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.GoogleGemini", nil, [NSBundle mainBundle], @"Google Gemini", @"Name of the Google Gemini AI API");
        case iTermAIAPIEarlyO1:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletionsEarlyO1", nil, [NSBundle mainBundle], @"Chat Completions (Early O1)", @"Name of the early-O1 Chat Completions AI API");
        case iTermAIAPILlama:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Ollama", nil, [NSBundle mainBundle], @"Ollama", @"Ollama provider name");
        case iTermAIAPIDeepSeek:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.DeepSeek", nil, [NSBundle mainBundle], @"DeepSeek", @"DeepSeek provider name");
        case iTermAIAPIAnthropic:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Anthropic", nil, [NSBundle mainBundle], @"Anthropic", @"Anthropic provider name");
        case iTermAIAPIAppleIntelligence:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.AppleIntelligence", nil, [NSBundle mainBundle], @"Apple Intelligence", @"Apple Intelligence provider name");
    }
    // An out-of-range api (e.g. api: 999 from hand-edited or synced prefs) would
    // otherwise fall off the end of this non-void function (UB). No default: in
    // the switch so -Wswitch still flags a genuinely new enum value. Mirror
    // LLMMetadata's tolerance of a bad api (iTermAIAPI(rawValue:) ?? .chatCompletions).
    return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletions", nil, [NSBundle mainBundle], @"Chat Completions", @"Name of the Chat Completions AI API");
}

// Human-readable provider name for the vendor whose stored key authorizes a
// model. Used both by the API Keys section and by the manual AI settings key
// hint so the two never disagree.
static NSString *iTermAIVendorProviderName(iTermAIVendor vendor) {
    switch (vendor) {
        case iTermAIVendorOpenAI:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name");
        case iTermAIVendorAnthropic:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Anthropic", nil, [NSBundle mainBundle], @"Anthropic", @"Anthropic provider name");
        case iTermAIVendorGemini:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Gemini", nil, [NSBundle mainBundle], @"Gemini", @"Gemini provider name");
        case iTermAIVendorDeepSeek:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.DeepSeek", nil, [NSBundle mainBundle], @"DeepSeek", @"DeepSeek provider name");
        case iTermAIVendorLlama:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Ollama", nil, [NSBundle mainBundle], @"Ollama", @"Ollama provider name");
        case iTermAIVendorApple:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.AppleIntelligence", nil, [NSBundle mainBundle], @"Apple Intelligence", @"Apple Intelligence provider name");
        case iTermAIVendorXAI:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Grok", nil, [NSBundle mainBundle], @"Grok", @"Grok (xAI) provider name");
    }
    return NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name");
}

// Whether the user can actually configure a key for this vendor. Only the
// vendors in the "Set API Key" sheet (see aiAPIKeyProviderVendors) have one.
// Llama endpoints are self-hosted and Apple runs on-device, so neither has an
// enterable key; the hint must not claim one exists.
static BOOL iTermAIVendorHasEnterableKey(iTermAIVendor vendor) {
    switch (vendor) {
        case iTermAIVendorOpenAI:
        case iTermAIVendorAnthropic:
        case iTermAIVendorGemini:
        case iTermAIVendorDeepSeek:
        case iTermAIVendorXAI:
            return YES;
        case iTermAIVendorLlama:
        case iTermAIVendorApple:
            return NO;
    }
    return YES;
}

// The hint that says which key authorizes a model. Shared by the main AI panel
// and the manual model editor so the two never describe the same model
// differently. `vendor` is the vendor whose stored key would be used (the chosen
// one for iTermAICredentialKindVendorKey, else the inferred one).
// `withheldForLocalEndpoint` and `withheldForUnrecognizedHost` apply only to
// automatic, which is the only kind that withholds a key from a local endpoint
// or from a host that is not the vendor's own. When `reportMissingKey` is set, a
// key that has not been entered is called out using `keyIsSet`.
static NSString *iTermAIKeyHint(iTermAICredentialKind kind,
                                iTermAIVendor vendor,
                                BOOL withheldForLocalEndpoint,
                                BOOL withheldForUnrecognizedHost,
                                BOOL reportMissingKey,
                                BOOL keyIsSet) {
    switch (kind) {
        case iTermAICredentialKindNone:
            return NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoneSelected", nil, [NSBundle mainBundle], @"No API key is sent. If the endpoint requires authentication, use a custom header.", @"Hint shown when the user chose to send no API key for a manual AI model");
        case iTermAICredentialKindModelKey:
            if (reportMissingKey && !keyIsSet) {
                return NSLocalizedStringWithDefaultValue(@"AIKeyHint.ModelKeyMissing", nil, [NSBundle mainBundle], @"No API key has been entered for this model yet.", @"Hint shown when a manual AI model is set to use its own API key but none is stored");
            }
            return NSLocalizedStringWithDefaultValue(@"AIKeyHint.ModelKey", nil, [NSBundle mainBundle], @"Authorizes with the API key entered for this model.", @"Hint shown when a manual AI model uses its own API key");
        case iTermAICredentialKindAutomatic:
            if (withheldForLocalEndpoint) {
                return iTermAIKeyHintSelfHosted();
            }
            if (withheldForUnrecognizedHost) {
                return NSLocalizedStringWithDefaultValue(@"AIKeyHint.UnrecognizedHost", nil, [NSBundle mainBundle], @"No API key is sent automatically, since this endpoint is not run by the model’s provider. Choose the key it needs, or use a custom header.", @"Hint shown when a manual AI model’s endpoint is not its provider’s own server (for example a third-party gateway), where the automatic API key choice sends no key");
            }
            break;
        case iTermAICredentialKindVendorKey:
            break;
    }
    if (!iTermAIVendorHasEnterableKey(vendor)) {
        // No key can be configured: self-hosted (Llama) or Apple Intelligence
        // (which runs on-device or via Private Cloud Compute).
        return NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoKeyUsed", nil, [NSBundle mainBundle], @"No API key is used.", @"Hint shown when the selected model needs no API key");
    }
    if (reportMissingKey && !keyIsSet) {
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoKeySet", nil, [NSBundle mainBundle], @"No %@ API key is set yet.", @"Hint telling the user no API key is set yet for a provider; %@ is the provider name"),
                iTermAIVendorProviderName(vendor)];
    }
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIKeyHint.Authorizes", nil, [NSBundle mainBundle], @"Authorizes with your %@ API key.", @"Hint telling the user which provider's API key authorizes the model; %@ is the provider name"),
            iTermAIVendorProviderName(vendor)];
}

// Every hint the manual model editor can show (it never reports a missing key),
// in the running language, so it can reserve room for the longest.
static NSArray<NSString *> *iTermAIKeyHintEditorVariants(void) {
    NSMutableOrderedSet<NSString *> *result = [NSMutableOrderedSet orderedSet];
    const iTermAICredentialKind kinds[] = {
        iTermAICredentialKindAutomatic,
        iTermAICredentialKindVendorKey,
        iTermAICredentialKindModelKey,
        iTermAICredentialKindNone
    };
    const iTermAIVendor vendors[] = {
        iTermAIVendorDeepSeek,
        iTermAIVendorGemini,
        iTermAIVendorOpenAI,
        iTermAIVendorLlama,
        iTermAIVendorAnthropic,
        iTermAIVendorApple,
        iTermAIVendorXAI
    };
    for (size_t k = 0; k < sizeof(kinds) / sizeof(*kinds); k++) {
        for (size_t v = 0; v < sizeof(vendors) / sizeof(*vendors); v++) {
            for (int withheld = 0; withheld < 2; withheld++) {
                for (int withheldFromHost = 0; withheldFromHost < 2; withheldFromHost++) {
                    [result addObject:iTermAIKeyHint(kinds[k], vendors[v], withheld, withheldFromHost, NO, YES)];
                }
            }
        }
    }
    return result.array;
}

static NSString *iTermManualAIModelHost(NSDictionary *configuration) {
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    if (url.length == 0) {
        return @"";
    }
    NSURL *parsedURL = [NSURL URLWithString:url];
    return parsedURL.host ?: url;
}

@class iTermManualAIModelsPanelController;

@protocol iTermManualAIModelsPanelDelegate <NSObject>
- (void)manualModelsPanelAdd:(iTermManualAIModelsPanelController *)panel;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel editRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel duplicateRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel deleteRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setDefaultRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setEconomyRow:(NSInteger)row;
- (void)manualModelsPanelDone:(iTermManualAIModelsPanelController *)panel;
@end

// Sheet listing the manually-configured AI models with add/edit/duplicate/
// delete/set-default/done controls. Owns its window; button clicks route to
// the delegate, which owns persistence and presents the editor sheet.
@interface iTermManualAIModelsPanelController : NSObject<NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, readonly) NSWindow *window;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *configurations;
@property(nonatomic, copy) NSString *defaultModelName;
@property(nonatomic, copy) NSString *economyModelName;
@property(nonatomic) NSInteger selectedIndex;
@property(nonatomic, weak) id<iTermManualAIModelsPanelDelegate> delegate;
- (instancetype)initWithConfigurations:(NSArray<NSDictionary *> *)configurations
                      defaultModelName:(NSString *)defaultModelName
                      economyModelName:(NSString *)economyModelName
                         selectedIndex:(NSInteger)selectedIndex;
- (void)reloadSelectingIndex:(NSInteger)index;
@end

// Sheet form for adding or editing one manual model. Owns its window; presented
// as a child sheet of the manager panel. Completion is called with the built
// configuration dictionary, or nil if the user cancels.
@interface iTermManualAIModelEditorController : NSObject <NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, readonly) NSWindow *window;
- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing;
- (void)beginSheetModalForWindow:(NSWindow *)parent
                     nameIsTaken:(BOOL (^)(NSString *name))nameIsTaken
                      completion:(void (^)(NSDictionary *result))completion;
@end

// A read-only text cell that vertically centers its text within the row.
@interface iTermVerticallyCenteredTextFieldCell : NSTextFieldCell
@end

@implementation iTermVerticallyCenteredTextFieldCell
- (NSRect)titleRectForBounds:(NSRect)bounds {
    NSRect rect = [super titleRectForBounds:bounds];
    const CGFloat textHeight = self.attributedStringValue.size.height;
    const CGFloat delta = (rect.size.height - textHeight) / 2.0;
    if (delta > 0) {
        rect.origin.y += delta;
        rect.size.height -= delta;
    }
    return rect;
}

- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    [super drawInteriorWithFrame:[self titleRectForBounds:cellFrame] inView:controlView];
}
@end

@implementation iTermManualAIModelsPanelController {
    NSWindow *_window;
    NSTableView *_tableView;
    NSSegmentedControl *_addDeleteControl;
    NSSegmentedControl *_editControl;
}

- (instancetype)initWithConfigurations:(NSArray<NSDictionary *> *)configurations
                      defaultModelName:(NSString *)defaultModelName
                      economyModelName:(NSString *)economyModelName
                         selectedIndex:(NSInteger)selectedIndex {
    self = [super init];
    if (self) {
        _configurations = [NSMutableArray array];
        for (NSDictionary *configuration in configurations) {
            [_configurations addObject:[configuration mutableCopy]];
        }
        _defaultModelName = [defaultModelName copy];
        _economyModelName = [economyModelName copy];
        _selectedIndex = selectedIndex;
        [self buildWindow];
        [self reloadSelectingIndex:selectedIndex];
    }
    return self;
}

- (NSWindow *)window {
    return _window;
}

- (void)buildWindow {
    const CGFloat width = 600;
    const CGFloat height = 300;
    const CGFloat margin = 20;
    const CGFloat tableWidth = width - 2 * margin;   // right edge at width - margin
    const CGFloat bottomRowY = 20;
    const CGFloat okWidth = 90;
    const CGFloat okHeight = 30;
    const CGFloat tableBottom = bottomRowY + okHeight + 14;
    const CGFloat tableTop = height - margin;

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                          styleMask:NSWindowStyleMaskTitled
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = NSLocalizedStringWithDefaultValue(@"AIManualModels.WindowTitle", nil, [NSBundle mainBundle], @"Manual AI Models", @"Title of the manual AI models panel window");
    NSView *content = _window.contentView;

    NSScrollView *scrollView =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(margin, tableBottom, tableWidth, tableTop - tableBottom)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.borderType = NSBezelBorder;

    _tableView = [[NSTableView alloc] initWithFrame:scrollView.bounds];
    _tableView.delegate = self;
    _tableView.dataSource = self;
    _tableView.headerView = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, tableWidth, 22)];
    _tableView.usesAlternatingRowBackgroundColors = YES;
    _tableView.allowsMultipleSelection = NO;
    _tableView.rowHeight = 28;
    _tableView.target = self;
    _tableView.doubleAction = @selector(tableDoubleClicked:);

    NSArray<NSDictionary *> *columns = @[
        @{ @"identifier": kAIManualModelsModelColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.ModelColumn", nil, [NSBundle mainBundle], @"Model", @"Column title for the model name"), @"width": @260 },
        @{ @"identifier": kAIManualModelsAPIColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.APIColumn", nil, [NSBundle mainBundle], @"API", @"Column title for the API"), @"width": @130 },
        @{ @"identifier": kAIManualModelsEndpointColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.EndpointColumn", nil, [NSBundle mainBundle], @"Endpoint", @"Column title for the endpoint"), @"width": @150 }
    ];
    for (NSDictionary *spec in columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[@"identifier"]];
        column.title = spec[@"title"];
        column.width = [spec[@"width"] doubleValue];
        column.resizingMask = NSTableColumnUserResizingMask;
        iTermVerticallyCenteredTextFieldCell *cell = [[iTermVerticallyCenteredTextFieldCell alloc] init];
        cell.editable = NO;
        cell.selectable = NO;
        column.dataCell = cell;
        [_tableView addTableColumn:column];
    }
    scrollView.documentView = _tableView;
    [content addSubview:scrollView];

    // Add / remove on the left, then edit / duplicate / default.
    _addDeleteControl = [self makeSegmentedControlWithSegments:@[
        @{ @"symbol": SFSymbolGetString(SFSymbolPlus), @"tip": iTermLocalizedAdd() },
        @{ @"symbol": SFSymbolGetString(SFSymbolMinus), @"tip": NSLocalizedStringWithDefaultValue(@"General.Delete", nil, [NSBundle mainBundle], @"Delete", @"Delete: used on buttons, menu items and other controls") }
    ] action:@selector(addDeleteClicked:)];
    _editControl = [self makeSegmentedControlWithSegments:@[
        @{ @"symbol": SFSymbolGetString(SFSymbolPencil), @"tip": iTermLocalizedEdit() },
        @{ @"symbol": SFSymbolGetString(SFSymbolPlusSquareOnSquare), @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.Duplicate", nil, [NSBundle mainBundle], @"Duplicate", @"Tooltip for the duplicate model button") },
        @{ @"symbol": SFSymbolGetString(SFSymbolStar), @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.ToggleDefault", nil, [NSBundle mainBundle], @"Toggle Default", @"Tooltip for the toggle default model button") },
        @{ @"symbol": SFSymbolGetString(SFSymbolLeaf),
           @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.ToggleEconomyModel", nil, [NSBundle mainBundle], @"Toggle Economy Model. A cheaper model used for frequent background jobs "
                   @"like command-safety checks and screen-idle detection.", @"Tooltip for the toggle economy model button") }
    ] action:@selector(editControlClicked:)];

    const CGFloat controlY = bottomRowY + (okHeight - _addDeleteControl.frame.size.height) / 2.0;
    NSRect addFrame = _addDeleteControl.frame;
    addFrame.origin = NSMakePoint(margin, controlY);
    _addDeleteControl.frame = addFrame;
    [content addSubview:_addDeleteControl];

    NSRect editFrame = _editControl.frame;
    editFrame.origin = NSMakePoint(NSMaxX(addFrame) + 12, controlY);
    _editControl.frame = editFrame;
    [content addSubview:_editControl];

    // OK: its right edge aligns with the table's right edge.
    NSButton *ok = [NSButton buttonWithTitle:iTermLocalizedOK() target:self action:@selector(okClicked:)];
    ok.bezelStyle = NSBezelStyleRounded;
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(margin + tableWidth - okWidth, bottomRowY, okWidth, okHeight);
    [content addSubview:ok];

    _window.initialFirstResponder = _tableView;
    _window.defaultButtonCell = ok.cell;
}

- (void)reloadSelectingIndex:(NSInteger)index {
    [_tableView reloadData];
    if (self.configurations.count > 0) {
        const NSInteger clamped = MAX(0, MIN(index, (NSInteger)self.configurations.count - 1));
        self.selectedIndex = clamped;
        [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clamped]
                byExtendingSelection:NO];
    } else {
        self.selectedIndex = -1;
    }
    [self updateSegmentEnabled];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.configurations.count;
}

- (id)tableView:(NSTableView *)tableView
objectValueForTableColumn:(NSTableColumn *)tableColumn
            row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.configurations.count) {
        return @"";
    }
    NSDictionary *configuration = self.configurations[(NSUInteger)row];
    NSString *identifier = tableColumn.identifier;
    if ([identifier isEqualToString:kAIManualModelsModelColumn]) {
        NSString *name = [configuration[kAIManualModelNameKey] isKindOfClass:NSString.class]
            ? configuration[kAIManualModelNameKey]
            : NSLocalizedStringWithDefaultValue(@"AIManualModels.UntitledModel", nil, [NSBundle mainBundle], @"Untitled model", @"Placeholder name for a manual AI model with no name");
        // A leading black star marks the default model, matching the profile list.
        // A leaf SF Symbol marks the economy model. The two are mutually
        // exclusive per row.
        if ([name isEqualToString:self.defaultModelName]) {
            // Localization unneeded
            return [@"★ " stringByAppendingString:name];
        }
        if (self.economyModelName.length > 0 && [name isEqualToString:self.economyModelName]) {
            return [self economyMarkedNameForColumn:tableColumn name:name];
        }
        return name;
    }
    if ([identifier isEqualToString:kAIManualModelsAPIColumn]) {
        iTermAIAPI api = (iTermAIAPI)iTermManualAIModelIntegerValue(configuration,
                                                                   kAIManualModelAPIKey,
                                                                   iTermAIAPIChatCompletions);
        return iTermTitleForAIAPI(api);
    }
    if ([identifier isEqualToString:kAIManualModelsEndpointColumn]) {
        return iTermManualAIModelHost(configuration);
    }
    return @"";
}

// The model-name cell for the economy model: a leaf SF Symbol (tinted to the
// text color so it stays monochrome, like the default row's star) followed by
// the model name.
- (NSAttributedString *)economyMarkedNameForColumn:(NSTableColumn *)column name:(NSString *)name {
    NSFont *font = [column.dataCell isKindOfClass:NSCell.class] ? [column.dataCell font] : nil;
    if (!font) {
        font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    NSDictionary *attributes = @{ NSFontAttributeName: font,
                                  NSForegroundColorAttributeName: NSColor.labelColor };

    NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.labelColor];
    NSImage *image = [[NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolLeaf)
                               accessibilityDescription:NSLocalizedStringWithDefaultValue(@"AIManualModels.EconomyModelAccessibility", nil, [NSBundle mainBundle], @"Economy model", @"Accessibility description for the economy model marker symbol")]
                      imageWithSymbolConfiguration:config];
    const CGFloat side = font.pointSize + 1;
    image.size = NSMakeSize(side, side);
    attachment.image = image;

    NSMutableAttributedString *result =
        [[NSMutableAttributedString alloc] initWithAttributedString:
            [NSAttributedString attributedStringWithAttachment:attachment]];
    [result appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:name]
                                                                   attributes:attributes]];
    return result;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    self.selectedIndex = _tableView.selectedRow;
    [self updateSegmentEnabled];
}

- (NSSegmentedControl *)makeSegmentedControlWithSegments:(NSArray<NSDictionary *> *)segments
                                                  action:(SEL)action {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] init];
    control.segmentCount = (NSInteger)segments.count;
    control.trackingMode = NSSegmentSwitchTrackingMomentary;
    control.target = self;
    control.action = action;
    for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
        NSDictionary *segment = segments[(NSUInteger)i];
        NSImage *image = [NSImage imageWithSystemSymbolName:segment[@"symbol"]
                                  accessibilityDescription:segment[@"tip"]];
        [control setImage:image forSegment:i];
        [control setWidth:34 forSegment:i];
        [control setToolTip:segment[@"tip"] forSegment:i];
    }
    [control sizeToFit];
    return control;
}

- (BOOL)ensureSelectionForSegmentAction {
    self.selectedIndex = _tableView.selectedRow;
    if (self.selectedIndex < 0 || self.selectedIndex >= (NSInteger)self.configurations.count) {
        NSBeep();
        return NO;
    }
    return YES;
}

- (void)updateSegmentEnabled {
    const BOOL hasSelection = self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.configurations.count;
    [_addDeleteControl setEnabled:YES forSegment:0];        // Add is always available.
    [_addDeleteControl setEnabled:hasSelection forSegment:1]; // Delete needs a selection.

    // The economy toggle is the last (leaf) segment. It is unavailable for the
    // default model because a model can't be both the default and the economy
    // model. Disabling the control (rather than beeping on click) shows the
    // reason: the selected row already carries the default star.
    NSString *selectedName = nil;
    if (hasSelection) {
        id value = self.configurations[(NSUInteger)self.selectedIndex][kAIManualModelNameKey];
        selectedName = [value isKindOfClass:NSString.class] ? value : nil;
    }
    const BOOL selectedIsDefault = selectedName != nil &&
        [selectedName isEqualToString:self.defaultModelName];
    // A dynamic (auto-discovering) entry is a whole server, not a single model, so
    // it cannot be the default or economy model: those store a model NAME that
    // would be the server label, which never matches a discovered tag. Disable
    // both actions for such a row (the user picks a concrete tag in the chat
    // model picker instead).
    const BOOL selectedIsDynamic = hasSelection &&
        [self.configurations[(NSUInteger)self.selectedIndex][kAIManualModelDynamicModelsKey] boolValue];
    const NSInteger defaultSegment = 2;
    const NSInteger economySegment = _editControl.segmentCount - 1;
    for (NSInteger i = 0; i < _editControl.segmentCount; i++) {
        BOOL enabled = hasSelection && !(i == economySegment && selectedIsDefault);
        if (selectedIsDynamic && (i == defaultSegment || i == economySegment)) {
            enabled = NO;
        }
        [_editControl setEnabled:enabled forSegment:i];
    }
}

- (void)tableDoubleClicked:(id)sender {
    if (_tableView.clickedRow >= 0) {
        [self.delegate manualModelsPanel:self editRow:_tableView.clickedRow];
    }
}

- (void)addDeleteClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) {
        [self.delegate manualModelsPanelAdd:self];
        return;
    }
    if ([self ensureSelectionForSegmentAction]) {
        [self.delegate manualModelsPanel:self deleteRow:self.selectedIndex];
    }
}

- (void)editControlClicked:(NSSegmentedControl *)sender {
    if (![self ensureSelectionForSegmentAction]) {
        return;
    }
    switch (sender.selectedSegment) {
        case 0:
            [self.delegate manualModelsPanel:self editRow:self.selectedIndex];
            break;
        case 1:
            [self.delegate manualModelsPanel:self duplicateRow:self.selectedIndex];
            break;
        case 2:
            [self.delegate manualModelsPanel:self setDefaultRow:self.selectedIndex];
            break;
        case 3:
            [self.delegate manualModelsPanel:self setEconomyRow:self.selectedIndex];
            break;
        default:
            break;
    }
}

- (void)okClicked:(id)sender {
    [self.delegate manualModelsPanelDone:self];
}

@end

// The three titles the editor's Fetch Models button switches among.
static NSString *iTermManualAIModelEditorFetchModelsTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.FetchModels", nil, [NSBundle mainBundle], @"Fetch Models", @"Button that lists models installed on the server");
}

static NSString *iTermManualAIModelEditorRefreshModelsTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.RefreshModels", nil, [NSBundle mainBundle], @"Refresh Models", @"Button that re-lists models installed on the Ollama server");
}

static NSString *iTermManualAIModelEditorFetchingTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.FetchingProgress", nil, [NSBundle mainBundle], @"Fetching…", @"Transient button title while the app lists models from the server");
}

@implementation iTermManualAIModelEditorController {
    NSWindow *_window;
    NSDictionary *_base;
    BOOL _isEditing;
    NSPopUpButton *_presetPopup;
    NSArray<iTermAIModel *> *_presets;
    NSArray<iTermAIProviderPreset *> *_providerPresets;
    NSTextField *_nameField;
    NSTextField *_urlField;
    NSPopUpButton *_apiPopup;
    // Which key authorizes the model (issue 13105), and the field for the
    // model's own key, shown only when that is the choice.
    NSPopUpButton *_credentialPopup;
    NSSecureTextField *_modelAPIKeyField;
    NSTextField *_apiKeyHintLabel;
    NSTextField *_contextField;
    NSTextField *_responseField;
    NSPopUpButton *_vectorStorePopup;
    NSButton *_supportsTemperatureButton;
    NSButton *_configurableThinkingButton;
    NSButton *_dynamicModelsButton;
    // Shown in place of the Model text field while auto-discovery is on: the user
    // picks one discovered model (or "All installed models") from it.
    NSPopUpButton *_modelPopup;
    NSTableView *_headersTable;
    NSMutableArray<NSMutableDictionary *> *_headers;
    NSMutableDictionary<NSString *, NSButton *> *_featureButtons;
    NSButton *_testButton;
    NSButton *_fetchModelsButton;
    // Every title the Fetch Models button can show. -layoutForTranslations
    // widens the button to fit the widest.
    NSArray<NSString *> *_fetchModelsButtonTitles;
    // A Fetch Models request is in flight. The button stays disabled and reads
    // “Fetching…” until it finishes, whatever else changes in the editor.
    BOOL _fetchingModels;
    NSProgressIndicator *_testSpinner;
    // For -layoutForTranslations: the right-aligned labels in the left column,
    // the checkboxes in the right column, the buttons pinned to the right
    // edge, and where the right column starts.
    NSArray<NSTextField *> *_columnLabels;
    NSArray<NSButton *> *_columnCheckboxes;
    NSArray<NSButton *> *_rightAnchoredButtons;
    CGFloat _fieldX;
    // The running connection test, if any. While set, the test button stops it.
    iTermAIConnectionTest *_connectionTest;
    NSString *_testButtonIdleTitle;
    NSDictionary *_result;
    BOOL (^_nameIsTaken)(NSString *name);
    // The Model name typed before auto-discovery was toggled on. Stashed so
    // toggling discovery back off restores it instead of leaving the field blank
    // (Save requires a model name for a non-dynamic entry).
    NSString *_stashedModelName;
    // The API popup selection before auto-discovery was toggled on. Auto-discovery
    // pins the API to Ollama; stash the prior tag so toggling back off restores the
    // user's choice instead of silently persisting Ollama on Save. nil = not stashed.
    NSNumber *_stashedAPITag;
    // The URL the dynamic-model popup was last rebuilt for. When the URL changes, the
    // previously-chosen model belongs to the OLD server and must not be carried into
    // the new server's popup (it would save a tag the new server lacks). nil until
    // the first rebuild so the initial load still restores the saved selection.
    NSString *_lastDynamicPopupURL;
}

- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing {
    return [self initWithConfiguration:configuration
                             isEditing:isEditing
                     apiKeyHintStrings:iTermAIKeyHintEditorVariants()];
}

// apiKeyHintStrings are the hints the API key hint must have room for. Tests
// pass a translation's hints to check the layout in that language.
- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing
                    apiKeyHintStrings:(NSArray<NSString *> *)apiKeyHintStrings {
    self = [super init];
    if (self) {
        _base = [configuration copy] ?: @{};
        _isEditing = isEditing;
        _featureButtons = [NSMutableDictionary dictionary];
        [self buildWindowWithAPIKeyHintStrings:apiKeyHintStrings];
    }
    return self;
}

- (NSWindow *)window {
    return _window;
}

// A checkbox for a per-model quirk the config could not previously express. Its
// initial state matches the runtime fallback in LLMMetadata.manualModel: a
// stored value wins; when absent it uses catalogValue (the same-named built-in's
// value). Advances *y down one row so callers can stack more controls.
- (NSButton *)addQuirkCheckboxWithTitle:(NSString *)title
                                    key:(NSString *)key
                           catalogValue:(BOOL)catalogValue
                                tooltip:(NSString *)tooltip
                                    toY:(CGFloat *)y
                                 fieldX:(CGFloat)fieldX
                                  width:(CGFloat)fieldWidth
                                content:(NSView *)content {
    NSButton *button = [NSButton checkboxWithTitle:title target:nil action:nil];
    button.frame = NSMakeRect(fieldX, *y, fieldWidth, 22);
    const BOOL value = (_base[key] != nil) ? iTermManualAIModelBoolValue(_base, key) : catalogValue;
    button.state = value ? NSControlStateValueOn : NSControlStateValueOff;
    button.toolTip = tooltip;
    [content addSubview:button];
    *y -= 26;
    return button;
}

// The API key hint label, before it is given a frame.
+ (NSTextField *)makeAPIKeyHintLabel {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    label.textColor = [NSColor secondaryLabelColor];
    // Wrapped, with as many lines as the text needs. The self-hosted variant
    // is an instruction, not a label, and does not fit the 388pt column on one
    // line in English, and the gateway variant takes four lines in German;
    // truncating either would hide the actionable half.
    label.usesSingleLineMode = NO;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    return label;
}

// The height of the API key hint label: enough for the longest of `strings` at
// `width`, and never less than the two lines it was designed with.
+ (CGFloat)apiKeyHintHeightForStrings:(NSArray<NSString *> *)strings width:(CGFloat)width {
    const CGFloat minimumHeight = 30;
    NSTextField *label = [self makeAPIKeyHintLabel];
    const NSRect bounds = NSMakeRect(0, 0, width, CGFLOAT_MAX);
    CGFloat height = minimumHeight;
    for (NSString *string in strings) {
        label.stringValue = string;
        // The 2 points over the text are the slack the two-line height had.
        height = MAX(height, ceil([label.cell cellSizeForBounds:bounds].height) + 2);
    }
    return height;
}

// The form is laid out for English: a 150-point label column and a right
// column sized to the window. Translations can be longer, so widen the label
// column to fit the longest label, and the right column to fit the longest
// checkbox, growing the window to match. The Test Connection button grows to
// fit its title too. English is unchanged. Safe to call again after a title
// changes.
- (void)layoutForTranslations {
    NSView *content = _window.contentView;
    CGFloat labelExtra = 0;
    for (NSTextField *label in _columnLabels) {
        labelExtra = MAX(labelExtra, ceil(label.cell.cellSize.width) - NSWidth(label.frame));
    }
    CGFloat fieldExtra = 0;
    for (NSButton *checkbox in _columnCheckboxes) {
        fieldExtra = MAX(fieldExtra, ceil(checkbox.cell.cellSize.width) - NSWidth(checkbox.frame));
    }
    labelExtra = MAX(0, labelExtra);
    fieldExtra = MAX(0, fieldExtra);
    const CGFloat extra = labelExtra + fieldExtra;
    const CGFloat oldWidth = NSWidth(content.bounds);
    // Everything that ends at the right margin, like the text fields, widens.
    const CGFloat rightEdge = NSMaxX(_columnCheckboxes.firstObject.frame);
    const CGFloat fieldX = _fieldX;

    if (extra > 0) {
        // Move the subviews by hand rather than letting autoresizing do it.
        const BOOL autoresizes = content.autoresizesSubviews;
        content.autoresizesSubviews = NO;
        [_window setContentSize:NSMakeSize(oldWidth + extra, NSHeight(content.bounds))];
        content.autoresizesSubviews = autoresizes;

        for (NSView *view in content.subviews) {
            NSRect frame = view.frame;
            if ([_columnLabels containsObject:(NSTextField *)view]) {
                frame.size.width += labelExtra;
            } else if ([_rightAnchoredButtons containsObject:(NSButton *)view]) {
                frame.origin.x += extra;
            } else if (NSMinX(frame) >= fieldX - 0.5) {
                frame.origin.x += labelExtra;
                if (NSMaxX(view.frame) >= rightEdge - 0.5 || view == _nameField || view == _modelPopup) {
                    frame.size.width += fieldExtra;
                }
            } else if (NSMaxX(frame) >= rightEdge - 0.5) {
                // The title spans the window.
                frame.size.width += extra;
            }
            view.frame = frame;
        }
    }

    [self fitFetchModelsButton];

    NSRect testFrame = _testButton.frame;
    testFrame.size.width = MAX(NSWidth(testFrame), ceil(_testButton.cell.cellSize.width));
    _testButton.frame = testFrame;
    NSRect spinnerFrame = _testSpinner.frame;
    spinnerFrame.origin.x = NSMaxX(testFrame) + 8;
    _testSpinner.frame = spinnerFrame;
}

// Widen the Fetch Models button leftward to fit the widest title it can show,
// keeping its right edge flush with the fields below. The Model field (and the
// popup that takes its place) gives up the room.
- (void)fitFetchModelsButton {
    NSString *currentTitle = _fetchModelsButton.title;
    CGFloat needed = NSWidth(_fetchModelsButton.frame);
    for (NSString *title in _fetchModelsButtonTitles) {
        _fetchModelsButton.title = title;
        needed = MAX(needed, ceil(_fetchModelsButton.cell.cellSize.width));
    }
    _fetchModelsButton.title = currentTitle;
    const CGFloat growth = needed - NSWidth(_fetchModelsButton.frame);
    if (growth <= 0) {
        return;
    }
    NSRect buttonFrame = _fetchModelsButton.frame;
    buttonFrame.origin.x -= growth;
    buttonFrame.size.width += growth;
    _fetchModelsButton.frame = buttonFrame;

    NSRect nameFrame = _nameField.frame;
    nameFrame.size.width -= growth;
    _nameField.frame = nameFrame;
    _modelPopup.frame = nameFrame;
}

- (void)buildWindowWithAPIKeyHintStrings:(NSArray<NSString *> *)apiKeyHintStrings {
    // Wide enough for the API-key hint line under the API popup to fit longer
    // localizations (e.g. Russian) without truncating.
    const CGFloat width = 590;
    const CGFloat margin = 20;
    const CGFloat labelWidth = 150;
    const CGFloat fieldX = margin + labelWidth + 12;
    const CGFloat fieldWidth = width - margin - fieldX;
    const CGFloat rowHeight = 30;
    // The hint under the API key row is as tall as the longest hint it can show
    // in this language needs (QA finding F-140).
    const CGFloat hintHeight = [iTermManualAIModelEditorController apiKeyHintHeightForStrings:apiKeyHintStrings
                                                                                        width:fieldWidth];
    // Height must clear the fixed button row (Save/Cancel/Test) at y=16..46: the
    // content flows downward from height-66 and the custom-headers add/remove
    // control lands at height-708 (with a two-line hint), so the window has to
    // be tall enough to keep that (and the headers table above it) above the
    // buttons with a small gap. The 14 over the old 756 is the second line the
    // API-key hint uses, the 30 after that is the API key row, and a hint
    // taller than two lines grows the window by the difference.
    const CGFloat height = 800 + (hintHeight - 30);

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                          styleMask:NSWindowStyleMaskTitled
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = _isEditing ? NSLocalizedStringWithDefaultValue(@"AIModelEditor.EditTitle", nil, [NSBundle mainBundle], @"Edit Manual AI Model", @"Window title when editing a manual AI model") : NSLocalizedStringWithDefaultValue(@"AIModelEditor.AddTitle", nil, [NSBundle mainBundle], @"Add Manual AI Model", @"Window title when adding a manual AI model");
    NSView *content = _window.contentView;

    NSTextField *title = [NSTextField labelWithString:_window.title];
    title.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    title.frame = NSMakeRect(margin, height - 34, width - 2 * margin, 20);
    [content addSubview:title];

    __block CGFloat y = height - 66;
    NSMutableArray<NSTextField *> *columnLabels = [NSMutableArray array];
    void (^addLabel)(NSString *) = ^(NSString *labelTitle) {
        NSTextField *label = [NSTextField labelWithString:labelTitle];
        label.alignment = NSTextAlignmentRight;
        label.frame = NSMakeRect(margin, y + 3, labelWidth, 20);
        [content addSubview:label];
        [columnLabels addObject:label];
    };
    NSTextField *(^addTextField)(NSString *, NSString *) = ^NSTextField *(NSString *labelTitle, NSString *value) {
        addLabel(labelTitle);
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
        field.stringValue = [value isKindOfClass:NSString.class] ? value : @"";
        [content addSubview:field];
        y -= rowHeight;
        return field;
    };

    // Presets copy a built-in model's settings into the form so a user can start
    // from something close to what they want and tweak it.
    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.PresetLabel", nil, [NSBundle mainBundle], @"Preset:", @"Label for the preset popup"));
    _presetPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    [_presetPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.PresetCustom", nil, [NSBundle mainBundle], @"Custom", @"Preset popup option for a custom (non-preset) model")];
    _presetPopup.lastItem.tag = -1;
    [_presetPopup.menu addItem:[NSMenuItem separatorItem]];
    _presets = [[AIMetadata instance] presetModels];
    for (NSInteger i = 0; i < (NSInteger)_presets.count; i++) {
        [_presetPopup addItemWithTitle:_presets[(NSUInteger)i].name];
        _presetPopup.lastItem.tag = i;
    }
    // Third-party OpenAI-compatible gateways. Unlike the catalog presets above,
    // these fill in the endpoint and API but leave the model name for the user.
    _providerPresets = [[AIMetadata instance] providerPresets];
    if (_providerPresets.count > 0) {
        [_presetPopup.menu addItem:[NSMenuItem separatorItem]];
        for (NSInteger i = 0; i < (NSInteger)_providerPresets.count; i++) {
            [_presetPopup addItemWithTitle:_providerPresets[(NSUInteger)i].name];
            _presetPopup.lastItem.tag = kAIProviderPresetTagBase + i;
        }
    }
    [_presetPopup selectItemWithTag:-1];
    _presetPopup.target = self;
    _presetPopup.action = @selector(presetSelected:);
    [content addSubview:_presetPopup];
    y -= rowHeight + 8;

    _nameField = addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelLabel", nil, [NSBundle mainBundle], @"Model:", @"Label for the model name field"), _base[kAIManualModelNameKey]);
    // Shrink the Model field and add a button that lists the models on the server
    // (Ollama /api/tags, or GET /models for OpenAI- and Anthropic-style APIs), so
    // the user can pick instead of typing an exact name.
    {
        const CGFloat fetchWidth = 130;
        NSRect nameFrame = _nameField.frame;
        nameFrame.size.width -= (fetchWidth + 6);
        _nameField.frame = nameFrame;
        _fetchModelsButtonTitles = @[ iTermManualAIModelEditorFetchModelsTitle(),
                                      iTermManualAIModelEditorRefreshModelsTitle(),
                                      iTermManualAIModelEditorFetchingTitle() ];
        _fetchModelsButton = [NSButton buttonWithTitle:iTermManualAIModelEditorFetchModelsTitle()
                                                target:self
                                                action:@selector(fetchModels:)];
        _fetchModelsButton.bezelStyle = NSBezelStyleRounded;
        _fetchModelsButton.frame = NSMakeRect(NSMaxX(nameFrame) + 6, nameFrame.origin.y - 1,
                                              fetchWidth, 24);
        [content addSubview:_fetchModelsButton];

        // In auto-discovery mode this popup replaces the Model text field: the user
        // picks one discovered model (or "All installed models") instead of typing a
        // tag. Same slot as the (shrunk) Model field; shown/hidden by
        // updateDynamicModelsEditorState. Populated by reloadDynamicModelPopup.
        _modelPopup = [[NSPopUpButton alloc] initWithFrame:_nameField.frame pullsDown:NO];
        _modelPopup.target = self;
        _modelPopup.action = @selector(dynamicModelPopupChanged:);
        _modelPopup.hidden = YES;
        [content addSubview:_modelPopup];
    }
    _urlField = addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLLabel", nil, [NSBundle mainBundle], @"URL:", @"Label for the URL field"), _base[kAIManualModelURLKey]);

    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.APILabel", nil, [NSBundle mainBundle], @"API:", @"Label for the API popup"));
    _apiPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    NSArray<NSNumber *> *apis = @[
        @(iTermAIAPIResponses),
        @(iTermAIAPIChatCompletions),
        @(iTermAIAPIAnthropic),
        @(iTermAIAPIGemini),
        @(iTermAIAPIDeepSeek),
        @(iTermAIAPILlama),
        @(iTermAIAPICompletions),
        @(iTermAIAPIEarlyO1)
    ];
    for (NSNumber *number in apis) {
        iTermAIAPI api = (iTermAIAPI)number.unsignedIntegerValue;
        [_apiPopup addItemWithTitle:iTermTitleForAIAPI(api)];
        _apiPopup.lastItem.tag = (NSInteger)api;
    }
    [_apiPopup selectItemWithTag:iTermManualAIModelIntegerValue(_base,
                                                                kAIManualModelAPIKey,
                                                                iTermAIAPIChatCompletions)];
    _apiPopup.target = self;
    _apiPopup.action = @selector(apiKeyHintInputDidChange:);
    [content addSubview:_apiPopup];
    y -= rowHeight;

    // Which key to send. Automatic keeps the inference from the API, URL, and
    // model name, which guesses wrong for a gateway whose model names mention
    // another vendor (issue 13105), so the user can pick one explicitly.
    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.APIKeyLabel", nil, [NSBundle mainBundle], @"API key:", @"Label for the popup that chooses which API key a manual AI model sends"));
    const CGFloat credentialPopupWidth = kAICredentialPopupMinimumWidth;
    _credentialPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, credentialPopupWidth, 24)];
    [_credentialPopup addItemWithTitle:@""];  // Titled by updateAutomaticCredentialTitle.
    _credentialPopup.lastItem.tag = kAICredentialTagAutomatic;
    [_credentialPopup.menu addItem:[NSMenuItem separatorItem]];
    for (NSNumber *vendorNumber in [iTermAIModelCredential selectableVendors]) {
        const iTermAIVendor vendor = (iTermAIVendor)vendorNumber.unsignedIntegerValue;
        [_credentialPopup addItemWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.VendorAPIKey", nil, [NSBundle mainBundle], @"%@ API key", @"API key popup option for a provider's stored key; %@ is the provider name"),
                                            iTermAIVendorProviderName(vendor)]];
        _credentialPopup.lastItem.tag = (NSInteger)vendor;
    }
    [_credentialPopup.menu addItem:[NSMenuItem separatorItem]];
    [_credentialPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelOwnAPIKey", nil, [NSBundle mainBundle], @"This model’s own key", @"API key popup option for a key entered for one manual AI model")];
    _credentialPopup.lastItem.tag = kAICredentialTagModelKey;
    [_credentialPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.NoAPIKey", nil, [NSBundle mainBundle], @"None", @"API key popup option meaning no API key is sent")];
    _credentialPopup.lastItem.tag = kAICredentialTagNone;
    // A configuration saved by an older build has no stored choice; show the
    // key it actually sends so that saving it keeps sending that key.
    id storedCredential = [iTermLLMMetadata effectiveCredentialStoredValueForConfiguration:_base];
    switch ([iTermAIModelCredential kindForStoredValue:storedCredential]) {
        case iTermAICredentialKindAutomatic:
            [_credentialPopup selectItemWithTag:kAICredentialTagAutomatic];
            break;
        case iTermAICredentialKindVendorKey:
            [_credentialPopup selectItemWithTag:(NSInteger)[iTermAIModelCredential vendorForStoredValue:storedCredential]];
            break;
        case iTermAICredentialKindModelKey:
            [_credentialPopup selectItemWithTag:kAICredentialTagModelKey];
            break;
        case iTermAICredentialKindNone:
            [_credentialPopup selectItemWithTag:kAICredentialTagNone];
            break;
    }
    _credentialPopup.target = self;
    _credentialPopup.action = @selector(credentialPopupDidChange:);
    [content addSubview:_credentialPopup];

    _modelAPIKeyField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fieldX + credentialPopupWidth + 6,
                                                                            y,
                                                                            fieldWidth - credentialPopupWidth - 6,
                                                                            24)];
    _modelAPIKeyField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelAPIKeyPlaceholder", nil, [NSBundle mainBundle], @"Key for this model", @"Placeholder in the field for a manual AI model's own API key");
    // A duplicate has a new ID; keySourceID names the original whose key it copies.
    NSString *keySourceID = _base[kAIManualModelKeySourceIDKey] ?: _base[kAIManualModelIDKey];
    if ([keySourceID isKindOfClass:NSString.class] && keySourceID.length > 0) {
        _modelAPIKeyField.stringValue = [AITermControllerObjC modelAPIKeyForConfigurationID:keySourceID] ?: @"";
    }
    [content addSubview:_modelAPIKeyField];
    y -= 24;

    // Ollama can report its installed models and each model's capabilities from
    // /api/tags, so this entry can discover them instead of naming one model and
    // toggling capabilities by hand. When on, the Model field and capability
    // checkboxes are unused (the server is the source of truth).
    _dynamicModelsButton =
        [NSButton checkboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.DiscoverModelsAutomatically", nil, [NSBundle mainBundle], @"Discover installed models automatically (Ollama)", @"Checkbox that makes the model editor discover installed Ollama models instead of naming one by hand")
                             target:self
                             action:@selector(dynamicModelsToggled:)];
    _dynamicModelsButton.state = iTermManualAIModelBoolValue(_base, kAIManualModelDynamicModelsKey)
        ? NSControlStateValueOn : NSControlStateValueOff;
    _dynamicModelsButton.frame = NSMakeRect(fieldX, y, fieldWidth, 22);
    [content addSubview:_dynamicModelsButton];
    y -= 26;

    // The API key sent is the stored key for the vendor inferred from the API,
    // URL, and model name, which is not obvious to users (see issue 12975). Spell
    // it out here, updated live as those fields change.
    _apiKeyHintLabel = [iTermManualAIModelEditorController makeAPIKeyHintLabel];
    // A wrapping field draws from the top of its frame, so keeping the top
    // edge where the one-line version sat leaves short hints in place.
    _apiKeyHintLabel.frame = NSMakeRect(fieldX, y + 20 - hintHeight, fieldWidth, hintHeight);
    [content addSubview:_apiKeyHintLabel];
    y -= 22 + (hintHeight - 16);

    // The name and URL fields feed the vendor resolver, so track their edits.
    _nameField.delegate = self;
    _urlField.delegate = self;

    _contextField =
        addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.ContextTokensLabel", nil, [NSBundle mainBundle], @"Context tokens:", @"Label for the context window tokens field"),
                     [NSString stringWithFormat:@"%ld",
                      (long)iTermManualAIModelIntegerValue(_base, kAIManualModelContextWindowTokensKey, 8192)]);
    _responseField =
        addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MaxResponseTokensLabel", nil, [NSBundle mainBundle], @"Max response tokens:", @"Label for the max response tokens field"),
                     [NSString stringWithFormat:@"%ld",
                      (long)iTermManualAIModelIntegerValue(_base, kAIManualModelMaxResponseTokensKey, 8192)]);

    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.VectorStoreLabel", nil, [NSBundle mainBundle], @"Vector store:", @"Label for the vector store popup"));
    _vectorStorePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    [_vectorStorePopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.VectorStoreDisabled", nil, [NSBundle mainBundle], @"Disabled", @"Vector store popup option meaning no vector store")];
    _vectorStorePopup.lastItem.tag = 0;
    [_vectorStorePopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name")];
    _vectorStorePopup.lastItem.tag = 1;
    [_vectorStorePopup selectItemWithTag:iTermManualAIModelIntegerValue(_base, kAIManualModelVectorStoreKey, 0)];
    [content addSubview:_vectorStorePopup];
    y -= rowHeight + 8;

    NSArray<NSDictionary *> *features = @[
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureFunctionCalling", nil, [NSBundle mainBundle], @"Function calling", @"Checkbox label for the function-calling model feature"), @"key": kAIManualModelFunctionCallingKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureStreamingResponses", nil, [NSBundle mainBundle], @"Streaming responses", @"Checkbox label for the streaming-responses model feature"), @"key": kAIManualModelStreamingKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureVision", nil, [NSBundle mainBundle], @"Vision (image input)", @"Checkbox label for the vision (image input) model feature"), @"key": kAIManualModelVisionKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedWebSearch", nil, [NSBundle mainBundle], @"Hosted web search", @"Checkbox label for the hosted web search model feature"), @"key": kAIManualModelHostedWebSearchKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedFileSearch", nil, [NSBundle mainBundle], @"Hosted file search", @"Checkbox label for the hosted file search model feature"), @"key": kAIManualModelHostedFileSearchKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedCodeInterpreter", nil, [NSBundle mainBundle], @"Hosted code interpreter", @"Checkbox label for the hosted code interpreter model feature"), @"key": kAIManualModelHostedCodeInterpreterKey }
    ];
    for (NSDictionary *feature in features) {
        NSString *key = feature[@"key"];
        NSButton *button = [NSButton checkboxWithTitle:feature[@"title"] target:nil action:nil];
        button.frame = NSMakeRect(fieldX, y, fieldWidth, 22);
        button.state = iTermManualAIModelBoolValue(_base, key) ? NSControlStateValueOn : NSControlStateValueOff;
        [content addSubview:button];
        _featureButtons[key] = button;
        y -= 26;
    }

    // Configurable thinking and temperature-support are per-model quirks that
    // the request builder reads but the manual config could not previously
    // express. Both use the same rule: a stored value wins; when absent, inherit
    // from a built-in with the same name so cloning a preset (or an older config
    // predating the field) matches the built-in. A blank default that a Save
    // then persisted would silently disable thinking or send a rejected
    // temperature.
    NSString *baseName = [_base[kAIManualModelNameKey] isKindOfClass:NSString.class]
        ? _base[kAIManualModelNameKey] : @"";
    _configurableThinkingButton =
        [self addQuirkCheckboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConfigurableThinking", nil, [NSBundle mainBundle], @"Configurable thinking", @"Checkbox label for whether a model supports configurable thinking")
                                    key:kAIManualModelConfigurableThinkingKey
                           catalogValue:[[AIMetadata instance] modelSupportsConfigurableThinking:baseName]
                                tooltip:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConfigurableThinkingTooltip", nil, [NSBundle mainBundle], @"Enable for reasoning models with a thinking mode, such as GPT-5, "
                                        @"o-series, or DeepSeek models, so the chat’s Think toggle appears.", @"Tooltip for the configurable thinking checkbox")
                                    toY:&y
                                 fieldX:fieldX
                                  width:fieldWidth
                                content:content];
    _supportsTemperatureButton =
        [self addQuirkCheckboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.SupportsTemperature", nil, [NSBundle mainBundle], @"Supports temperature", @"Checkbox label for whether a model supports a temperature parameter")
                                    key:kAIManualModelSupportsTemperatureKey
                           catalogValue:[[AIMetadata instance] modelSupportsTemperature:baseName]
                                tooltip:NSLocalizedStringWithDefaultValue(@"AIModelEditor.SupportsTemperatureTooltip", nil, [NSBundle mainBundle], @"Uncheck for models that reject a temperature parameter, such as "
                                        @"Anthropic Opus 4.7 and later.", @"Tooltip for the supports temperature checkbox")
                                    toY:&y
                                 fieldX:fieldX
                                  width:fieldWidth
                                content:content];

    // Per-model custom HTTP headers, merged into every request to this model's
    // endpoint. Lets an authenticated self-hosted endpoint carry the auth header
    // it needs (issue 12975). Editable Header/Value table with add/remove.
    _headers = [NSMutableArray array];
    id savedHeaders = _base[kAIManualModelCustomHeadersKey];
    if ([savedHeaders isKindOfClass:NSArray.class]) {
        for (id entry in (NSArray *)savedHeaders) {
            if ([entry isKindOfClass:NSDictionary.class]) {
                [_headers addObject:[entry mutableCopy]];
            }
        }
    }

    y -= 6;
    NSTextField *headersLabel = [NSTextField labelWithString:NSLocalizedStringWithDefaultValue(@"AIModelEditor.CustomHeadersLabel", nil, [NSBundle mainBundle], @"Custom headers:", @"Label for the custom HTTP headers table")];
    headersLabel.alignment = NSTextAlignmentRight;
    headersLabel.frame = NSMakeRect(margin, y - 17, labelWidth, 20);
    [content addSubview:headersLabel];
    [columnLabels addObject:headersLabel];

    const CGFloat headersTableHeight = 120;
    NSScrollView *headersScroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(fieldX, y - headersTableHeight, fieldWidth, headersTableHeight)];
    headersScroll.hasVerticalScroller = YES;
    headersScroll.borderType = NSBezelBorder;
    _headersTable = [[NSTableView alloc] initWithFrame:headersScroll.bounds];
    _headersTable.usesAlternatingRowBackgroundColors = YES;
    _headersTable.allowsMultipleSelection = NO;
    _headersTable.rowHeight = 22;
    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.HeaderColumn", nil, [NSBundle mainBundle], @"Header", @"Column title for the custom header name");
    nameColumn.width = 170;
    nameColumn.editable = YES;
    NSTableColumn *valueColumn = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    valueColumn.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ValueColumn", nil, [NSBundle mainBundle], @"Value", @"Column title for the custom header value");
    valueColumn.width = fieldWidth - nameColumn.width - 24;
    valueColumn.editable = YES;
    [_headersTable addTableColumn:nameColumn];
    [_headersTable addTableColumn:valueColumn];
    _headersTable.dataSource = self;
    _headersTable.delegate = self;
    headersScroll.documentView = _headersTable;
    [content addSubview:headersScroll];
    y -= headersTableHeight + 4;

    NSSegmentedControl *headersAddRemove =
        // Localization unneeded
        [NSSegmentedControl segmentedControlWithLabels:@[ @"+", @"−" ]
                                          trackingMode:NSSegmentSwitchTrackingMomentary
                                                target:self
                                                action:@selector(headersAddRemoveClicked:)];
    headersAddRemove.frame = NSMakeRect(fieldX, y - 22, 72, 22);
    [content addSubview:headersAddRemove];
    y -= 22 + 10;

    NSButton *save = [NSButton buttonWithTitle:(_isEditing ? NSLocalizedStringWithDefaultValue(@"General.Save", nil, [NSBundle mainBundle], @"Save", @"Save: used on buttons and menu items") : iTermLocalizedAdd())
                                        target:self
                                        action:@selector(saveClicked:)];
    save.bezelStyle = NSBezelStyleRounded;
    save.keyEquivalent = @"\r";
    save.frame = NSMakeRect(width - margin - 100, 16, 100, 30);
    [content addSubview:save];

    NSButton *cancel = [NSButton buttonWithTitle:iTermLocalizedCancel()
                                          target:self
                                          action:@selector(cancelClicked:)];
    cancel.bezelStyle = NSBezelStyleRounded;
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(width - margin - 100 - 8 - 100, 16, 100, 30);
    [content addSubview:cancel];

    // Sends a live probe with the current form values so the user can confirm the
    // endpoint and API key work before saving. Sits on the far left of the button
    // row, away from Save/Cancel.
    _testButton = [NSButton buttonWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.TestConnection", nil, [NSBundle mainBundle], @"Test Connection", @"Title of the button that tests the AI endpoint connection")
                                     target:self
                                     action:@selector(testClicked:)];
    _testButton.bezelStyle = NSBezelStyleRounded;
    _testButton.frame = NSMakeRect(margin, 16, 150, 30);
    [content addSubview:_testButton];

    // Spinner just to the right of the Test button so a slow endpoint (a cold
    // local Ollama can take tens of seconds) visibly reads as in-progress rather
    // than hung. Hidden while stopped. Let it take its natural size, then center
    // it vertically against the button so it doesn't look squashed.
    _testSpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    _testSpinner.style = NSProgressIndicatorStyleSpinning;
    _testSpinner.controlSize = NSControlSizeSmall;
    _testSpinner.displayedWhenStopped = NO;
    [_testSpinner sizeToFit];
    const CGFloat testButtonMidY = 16 + 30.0 / 2.0;
    NSRect spinnerFrame = _testSpinner.frame;
    spinnerFrame.origin.x = margin + 150 + 8;
    spinnerFrame.origin.y = testButtonMidY - spinnerFrame.size.height / 2.0;
    _testSpinner.frame = spinnerFrame;
    [content addSubview:_testSpinner];

    _window.initialFirstResponder = _nameField;
    _window.defaultButtonCell = save.cell;

    _columnLabels = columnLabels;
    NSMutableArray<NSButton *> *checkboxes = [_featureButtons.allValues mutableCopy];
    for (NSButton *checkbox in @[ _dynamicModelsButton ?: [NSNull null],
                                  _configurableThinkingButton ?: [NSNull null],
                                  _supportsTemperatureButton ?: [NSNull null] ]) {
        if ([checkbox isKindOfClass:NSButton.class]) {
            [checkboxes addObject:checkbox];
        }
    }
    _columnCheckboxes = checkboxes;
    _rightAnchoredButtons = @[ save, cancel, _fetchModelsButton ];
    _fieldX = fieldX;
    [self layoutForTranslations];

    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
}

// Resolves the vendor from the current form values exactly as at request time so
// the hint agrees with the key that will actually be sent.
- (void)updateEditorAPIKeyHint {
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedTag;
    NSString *modelName = _nameField.stringValue ?: @"";
    // Trim like testClicked and saveClicked do. A leading space makes
    // NSURL(string:) return nil, which would read as a public host here while
    // the probe and the saved model correctly see a self-hosted one.
    NSString *url =
        [(_urlField.stringValue ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const iTermAIVendor inferredVendor = [iTermLLMMetadata vendorForManualModelWithAPI:api
                                                                                   url:url
                                                                             modelName:modelName];
    // A local/private endpoint never receives the inferred vendor key, whatever
    // the vendor classification says, so automatic must not promise one (issue
    // 13021).
    const BOOL withheld = [AITermControllerObjC modelWithholdsAPIKeyForLocalEndpointURL:url api:api];
    // Nor does a host that isn't the inferred vendor's own, like a gateway.
    const BOOL withheldFromHost =
        [AITermControllerObjC automaticWithholdsAPIKeyFromUnrecognizedHostURL:url api:api keyVendor:inferredVendor];
    [self updateAutomaticCredentialTitleWithVendor:inferredVendor withheld:withheld withheldFromHost:withheldFromHost];
    const iTermAICredentialKind kind = [self selectedCredentialKind];
    const iTermAIVendor vendor = (kind == iTermAICredentialKindVendorKey)
        ? (iTermAIVendor)_credentialPopup.selectedTag
        : inferredVendor;
    _modelAPIKeyField.hidden = (kind != iTermAICredentialKindModelKey);
    [self sizeCredentialPopupToFit];
    _apiKeyHintLabel.stringValue = iTermAIKeyHint(kind, vendor, withheld, withheldFromHost, NO, YES);
    // The field is sized for the longest hint, but keep the whole sentence
    // reachable on hover anyway.
    _apiKeyHintLabel.toolTip = _apiKeyHintLabel.stringValue;
}

// The selected API key choice can be longer than the popup's usual width
// (“Automatic (none for a local endpoint)”, and more so translated), so widen
// the popup to show it, up to the end of its row. The key field beside it,
// hidden unless “This model’s own key” is chosen, follows the popup.
- (void)sizeCredentialPopupToFit {
    const CGFloat rowEnd = NSMaxX(_modelAPIKeyField.frame);
    NSPopUpButton *measure = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    measure.font = _credentialPopup.font;
    [measure addItemWithTitle:_credentialPopup.titleOfSelectedItem ?: @""];
    NSRect frame = _credentialPopup.frame;
    frame.size.width = MIN(rowEnd - NSMinX(frame),
                           MAX(kAICredentialPopupMinimumWidth, ceil(measure.cell.cellSize.width)));
    _credentialPopup.frame = frame;
    NSRect keyFrame = _modelAPIKeyField.frame;
    keyFrame.origin.x = NSMaxX(frame) + 6;
    keyFrame.size.width = MAX(0, rowEnd - keyFrame.origin.x);
    _modelAPIKeyField.frame = keyFrame;
}

// Automatic shows what it currently resolves to, so a wrong guess is visible
// before the first request.
- (void)updateAutomaticCredentialTitleWithVendor:(iTermAIVendor)vendor
                                        withheld:(BOOL)withheld
                                withheldFromHost:(BOOL)withheldFromHost {
    NSString *title;
    if (withheld) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKeyLocal", nil, [NSBundle mainBundle], @"Automatic (none for a local endpoint)", @"API key popup option that infers the key; shown when the endpoint is local, so no key is sent");
    } else if (withheldFromHost) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKeyUnrecognizedHost", nil, [NSBundle mainBundle], @"Automatic (none for this endpoint)", @"API key popup option that infers the key; shown when the endpoint is not the model’s provider’s own server (for example a third-party gateway), so no key is sent");
    } else if (!iTermAIVendorHasEnterableKey(vendor)) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKey", nil, [NSBundle mainBundle], @"Automatic (none)", @"API key popup option that infers the key; shown when the inferred provider uses no key");
    } else {
        title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticVendorKey", nil, [NSBundle mainBundle], @"Automatic (%@ API key)", @"API key popup option that infers which provider's key to send; %@ is the provider it currently resolves to"),
                 iTermAIVendorProviderName(vendor)];
    }
    [_credentialPopup.menu itemWithTag:kAICredentialTagAutomatic].title = title;
    // A popup keeps showing the old title of its selected item until told.
    [_credentialPopup synchronizeTitleAndSelectedItem];
}

- (iTermAICredentialKind)selectedCredentialKind {
    // Disabled while auto-discovery is on, where the key is always inferred.
    if (!_credentialPopup.enabled) {
        return iTermAICredentialKindAutomatic;
    }
    switch (_credentialPopup.selectedTag) {
        case kAICredentialTagAutomatic:
            return iTermAICredentialKindAutomatic;
        case kAICredentialTagModelKey:
            return iTermAICredentialKindModelKey;
        case kAICredentialTagNone:
            return iTermAICredentialKindNone;
        default:
            return iTermAICredentialKindVendorKey;
    }
}

// The value persisted under kAIManualModelCredentialKey.
- (NSString *)selectedCredentialStoredValue {
    const iTermAICredentialKind kind = [self selectedCredentialKind];
    const iTermAIVendor vendor = (kind == iTermAICredentialKindVendorKey)
        ? (iTermAIVendor)_credentialPopup.selectedTag
        : iTermAIVendorOpenAI;
    return [iTermAIModelCredential storedValueForKind:kind vendor:vendor];
}

- (NSString *)trimmedModelAPIKey {
    return [(_modelAPIKeyField.stringValue ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)credentialPopupDidChange:(id)sender {
    [self updateEditorAPIKeyHint];
    if ([self selectedCredentialKind] == iTermAICredentialKindModelKey) {
        [_window makeFirstResponder:_modelAPIKeyField];
    }
}

- (void)apiKeyHintInputDidChange:(id)sender {
    [self updateEditorAPIKeyHint];
    [self updateAPIDependentControls];
}

// Everything besides the key hint that depends on the selected API.
- (void)updateAPIDependentControls {
    [self updateFetchModelsButton];
    [self updateURLPlaceholder];
}

// LLMProvider.endpoint(forBaseURL:...) appends the API's endpoint to a base URL
// at request time, so the placeholder shows the base form that works for the
// selected API. Ollama's native API is completed only from a bare server URL
// (its /v1 is the OpenAI-compatible shim), and Gemini's URL is never completed.
- (void)updateURLPlaceholder {
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    switch (api) {
        case iTermAIAPILlama:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder.Ollama", nil, [NSBundle mainBundle], @"Endpoint or server URL, like http://localhost:11434", @"Placeholder in the AI model editor’s URL field when the Ollama API is selected. The URL is an example and should not be translated.");
            break;
        case iTermAIAPIGemini:
        case iTermAIAPIAppleIntelligence:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder.EndpointOnly", nil, [NSBundle mainBundle], @"Endpoint URL", @"Placeholder in the AI model editor’s URL field for an API whose full endpoint URL must be entered");
            break;
        default:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder", nil, [NSBundle mainBundle], @"Endpoint or base URL, like http://localhost:8000/v1", @"Placeholder in the AI model editor’s URL field. The URL is an example and should not be translated.");
            break;
    }
}

// The one place the Fetch Models button's title and enabled state are set, so a
// change to the API or discovery mode can't clobber an in-flight fetch. It needs
// a lister for the selected API: Ollama's native one or the OpenAI-style
// GET /models. Gemini has neither.
- (void)updateFetchModelsButton {
    if (_fetchingModels) {
        _fetchModelsButton.enabled = NO;
        _fetchModelsButton.title = iTermManualAIModelEditorFetchingTitle();
        return;
    }
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    _fetchModelsButton.enabled = (api == iTermAIAPILlama || [iTermAIModelListDiscovery supportsAPI:api]);
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    _fetchModelsButton.title = dynamic ? iTermManualAIModelEditorRefreshModelsTitle() : iTermManualAIModelEditorFetchModelsTitle();
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self updateEditorAPIKeyHint];
    // The discovered-models popup is scoped to the URL, so refresh its contents
    // when the URL changes while auto-discovery is on.
    if (notification.object == _urlField && !_modelPopup.hidden) {
        [self reloadDynamicModelPopup];
    }
}

// Rebuild the auto-discovery model popup from the cache for the current URL, with
// an "All installed models" choice first (the whole-server behavior) followed by
// each discovered tag. Restores the previously-chosen selection.
- (void)reloadDynamicModelPopup {
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // When the endpoint URL changes, the previously-chosen model was for the OLD
    // server; don't carry it into the new server's popup (Save would persist a tag
    // the new server doesn't have, expanding to zero models). Reset to "All
    // installed models". On the first rebuild (nil), keep the saved selection.
    const BOOL urlChanged = _lastDynamicPopupURL != nil && ![_lastDynamicPopupURL isEqualToString:url];
    _lastDynamicPopupURL = url;
    NSString *previous = urlChanged ? @"" : (_modelPopup.selectedItem.representedObject ?: (_base[kAIManualModelDynamicSelectedModelKey] ?: @""));
    [_modelPopup removeAllItems];

    [_modelPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.AllInstalledModels", nil, [NSBundle mainBundle], @"All installed models", @"Model popup choice meaning use every model discovered on the Ollama server")];
    _modelPopup.lastItem.representedObject = @"";

    NSMutableArray<NSString *> *names =
        [(url.length ? [iTermOllamaModelCache.shared cachedModelNamesForEndpoint:url
                                                                          headers:[self nonEmptyHeaders]] : @[]) mutableCopy];
    // Keep a previously-chosen model selectable even when discovery hasn't run yet
    // (editing a saved entry with a cold cache), so opening + saving doesn't
    // silently reset the choice to "All".
    if ([previous isKindOfClass:NSString.class] && previous.length > 0 && ![names containsObject:previous]) {
        [names insertObject:previous atIndex:0];
    }
    if (names.count > 0) {
        [_modelPopup.menu addItem:[NSMenuItem separatorItem]];
        for (NSString *name in names) {
            [_modelPopup addItemWithTitle:name];
            _modelPopup.lastItem.representedObject = name;
        }
    } else {
        [_modelPopup.menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *hint = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.NoModelsDiscovered", nil, [NSBundle mainBundle], @"No models discovered (click Refresh Models)", @"Disabled model popup item shown when no Ollama models have been discovered yet")
                                                      action:NULL
                                               keyEquivalent:@""];
        hint.enabled = NO;
        [_modelPopup.menu addItem:hint];
    }

    const NSInteger previousIndex =
        ([previous isKindOfClass:NSString.class] && previous.length > 0)
            ? [_modelPopup indexOfItemWithRepresentedObject:previous]
            : -1;
    [_modelPopup selectItemAtIndex:(previousIndex >= 0 ? previousIndex : 0)];  // else All installed models
}

- (void)dynamicModelPopupChanged:(id)sender {
    [self updateEditorAPIKeyHint];
}

#pragma mark - Custom headers table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    if (tableView != _headersTable) {
        return 0;
    }
    return (NSInteger)_headers.count;
}

// View-based cell: a borderless editable NSTextField inside an NSTableCellView.
// NSTextField vertically centers single-line text and uses the correct control
// text color, unlike a bare NSTextFieldCell (which top-aligns). Edits commit
// through -controlTextDidEndEditing:.
- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    if (tableView != _headersTable || row < 0 || row >= (NSInteger)_headers.count) {
        return nil;
    }
    NSString *identifier = tableColumn.identifier;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        const CGFloat cellHeight = _headersTable.rowHeight;
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, cellHeight)];
        cell.identifier = identifier;
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
        field.bordered = NO;
        field.drawsBackground = NO;
        field.editable = YES;
        field.selectable = YES;
        field.usesSingleLineMode = YES;
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
        [field sizeToFit];  // natural single-line height for the font
        // NSTextFieldCell top-aligns single-line text, so a field that fills a
        // taller row draws its text near the top (the off-center look). Give the
        // field its natural height and center it in the row with flexible
        // top/bottom margins, so the text stays centered for both display and
        // editing (the field editor inherits this frame).
        const CGFloat fieldHeight = NSHeight(field.frame) > 0 ? NSHeight(field.frame) : 17;
        field.frame = NSMakeRect(0,
                                 floor((cellHeight - fieldHeight) / 2.0),
                                 tableColumn.width,
                                 fieldHeight);
        field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
        field.delegate = self;
        cell.textField = field;
        [cell addSubview:field];
    }
    cell.textField.stringValue = _headers[(NSUInteger)row][identifier] ?: @"";
    return cell;
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (![field isKindOfClass:NSTextField.class]) {
        return;
    }
    const NSInteger row = [_headersTable rowForView:field];
    const NSInteger column = [_headersTable columnForView:field];
    if (row < 0 || column < 0 || row >= (NSInteger)_headers.count ||
        column >= (NSInteger)_headersTable.tableColumns.count) {
        return;  // not one of our header cells (e.g. the model/URL fields)
    }
    NSString *identifier = _headersTable.tableColumns[(NSUInteger)column].identifier;
    NSString *value = field.stringValue ?: @"";
    if ([identifier isEqualToString:@"name"]) {
        value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    // Commit the raw value into the model. Validation happens once in
    // -saveClicked:, not here: presenting an alert from this delegate (which
    // fires while first responder resigns as the Save button is clicked) would
    // race the sheet teardown, orphaning the alert and dropping the edit.
    _headers[(NSUInteger)row][identifier] = value;
}

- (void)headersAddRemoveClicked:(NSSegmentedControl *)sender {
    // Commit any in-progress cell edit before mutating _headers, so the pending
    // value lands in the right row (rowForView: would otherwise resolve against
    // the already-mutated table) and is not dropped.
    [_window makeFirstResponder:nil];
    if (sender.selectedSegment == 0) {
        [_headers addObject:[@{ @"name": @"", @"value": @"" } mutableCopy]];
        [_headersTable reloadData];
        const NSInteger row = (NSInteger)_headers.count - 1;
        [_headersTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
                   byExtendingSelection:NO];
        [_headersTable editColumn:0 row:row withEvent:nil select:YES];
        return;
    }
    const NSInteger row = _headersTable.selectedRow;
    if (row >= 0 && row < (NSInteger)_headers.count) {
        [_headers removeObjectAtIndex:(NSUInteger)row];
        [_headersTable reloadData];
    }
}

// The persisted list, dropping rows the user added but never named.
- (NSArray<NSDictionary *> *)nonEmptyHeaders {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (NSDictionary *entry in _headers) {
        // Persist exactly what -saveClicked: validated: the trimmed name and a
        // string value. Otherwise a name like "Foo " validates (trimmed) but is
        // stored untrimmed and later dropped by AICustomHeaders.merged.
        NSString *name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
        name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length == 0) {
            continue;
        }
        NSString *value = [entry[@"value"] isKindOfClass:NSString.class] ? entry[@"value"] : @"";
        [result addObject:@{ @"name": name, @"value": value }];
    }
    return result;
}

- (void)beginSheetModalForWindow:(NSWindow *)parent
                     nameIsTaken:(BOOL (^)(NSString *name))nameIsTaken
                      completion:(void (^)(NSDictionary *result))completion {
    _nameIsTaken = [nameIsTaken copy];
    void (^copiedCompletion)(NSDictionary *) = [completion copy];
    __weak __typeof(self) weakSelf = self;
    [parent beginSheet:_window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        NSDictionary *result = nil;
        if (strongSelf && returnCode == NSModalResponseOK) {
            result = strongSelf->_result;
        }
        if (copiedCompletion) {
            copiedCompletion(result);
        }
    }];
}

- (void)presetSelected:(NSPopUpButton *)sender {
    const NSInteger index = sender.selectedItem.tag;
    if (index >= kAIProviderPresetTagBase) {
        [self providerPresetSelected:index - kAIProviderPresetTagBase];
        return;
    }
    if (index < 0 || index >= (NSInteger)_presets.count) {
        return;
    }
    iTermAIModel *preset = _presets[(NSUInteger)index];
    // Fill every field, including the model name, from the preset so choosing a
    // preset actually configures the model the user picked. The provider needs
    // the real model name in the request; a user who is proxying can rename it
    // afterward if they want a name distinct from the built-in catalog entry.
    _nameField.stringValue = preset.name ?: @"";
    _urlField.stringValue = preset.url ?: @"";
    [_apiPopup selectItemWithTag:(NSInteger)preset.api];
    _contextField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.contextWindowTokens];
    _responseField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.maxResponseTokens];
    [_vectorStorePopup selectItemWithTag:(NSInteger)preset.vectorStoreConfig];
    _featureButtons[kAIManualModelFunctionCallingKey].state =
        preset.functionCallingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelStreamingKey].state =
        preset.streamingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelVisionKey].state =
        preset.visionFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedWebSearchKey].state =
        preset.hostedWebSearchFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedFileSearchKey].state =
        preset.hostedFileSearchFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedCodeInterpreterKey].state =
        preset.hostedCodeInterpreterFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _configurableThinkingButton.state =
        preset.configurableThinkingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _supportsTemperatureButton.state =
        preset.supportsTemperature ? NSControlStateValueOn : NSControlStateValueOff;
    // A catalog model names a specific model, so it is never auto-discovering.
    _dynamicModelsButton.state = NSControlStateValueOff;
    // A catalog preset lives on its vendor's own host, where Automatic sends
    // that vendor's key.
    [self resetAuthorizationForPresetWithCredentialTag:kAICredentialTagAutomatic];
    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
}

// A preset points the model at a new endpoint, so the custom headers and API key
// choice made for the old one must not follow it there: a local gateway's bearer
// token or another vendor's key would otherwise be sent to the preset's host.
// Reset them to no headers and the given key choice.
- (void)resetAuthorizationForPresetWithCredentialTag:(NSInteger)credentialTag {
    // End any in-progress header cell edit first, so it can't commit into a row
    // that no longer exists once the headers are cleared.
    [_window makeFirstResponder:nil];
    [_headers removeAllObjects];
    [_headersTable reloadData];
    [_credentialPopup selectItemWithTag:credentialTag];
    // Don't let the old endpoint's own key reappear if the user picks it again.
    _modelAPIKeyField.stringValue = @"";
}

// A provider preset configures an OpenAI-compatible gateway: it fills in the
// endpoint, API, token limits, and capability checkboxes, but deliberately
// clears the model name (offering the host's example as placeholder text) so the
// user picks the specific model the gateway should serve.
- (void)providerPresetSelected:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_providerPresets.count) {
        return;
    }
    iTermAIProviderPreset *preset = _providerPresets[(NSUInteger)index];
    _nameField.stringValue = @"";
    _nameField.placeholderString = preset.placeholderModelName ?: @"";
    _urlField.stringValue = preset.url ?: @"";
    [_apiPopup selectItemWithTag:(NSInteger)preset.api];
    _contextField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.contextWindowTokens];
    _responseField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.maxResponseTokens];
    [_vectorStorePopup selectItemWithTag:0];
    _featureButtons[kAIManualModelFunctionCallingKey].state =
        preset.functionCalling ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelStreamingKey].state =
        preset.streaming ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelVisionKey].state =
        preset.vision ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedWebSearchKey].state = NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedFileSearchKey].state = NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedCodeInterpreterKey].state = NSControlStateValueOff;
    _configurableThinkingButton.state =
        preset.configurableThinking ? NSControlStateValueOn : NSControlStateValueOff;
    _dynamicModelsButton.state =
        preset.dynamicModels ? NSControlStateValueOn : NSControlStateValueOff;
    _supportsTemperatureButton.state = NSControlStateValueOn;
    // A provider preset is a third-party gateway or a local server, which no
    // vendor's stored key belongs to. Select None so the user explicitly picks
    // the key it takes. (Auto-discovery, which disables the popup, still
    // authorizes the automatic way.)
    [self resetAuthorizationForPresetWithCredentialTag:kAICredentialTagNone];
    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
    // The model name is required to save; nudge the user straight to it (unless
    // auto-discovery is on, in which case the field is disabled).
    [_window makeFirstResponder:(preset.dynamicModels ? _urlField : _nameField)];
}

- (void)dynamicModelsToggled:(id)sender {
    // Stash/restore the user-typed Model name around the USER's toggle only. This
    // deliberately lives here, not in updateDynamicModelsEditorState, which also runs
    // at load and after a preset rewrites the field programmatically: stashing there
    // would capture the internal auto-label (at load) or a stale prior value and then
    // clobber a preset's real model name when it flips discovery back off.
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    if (dynamic) {
        // Stash BEFORE updateDynamicModelsEditorState pins the API popup to Ollama.
        _stashedModelName = _nameField.stringValue ?: @"";
        _stashedAPITag = @(_apiPopup.selectedItem.tag);
    } else {
        if (_stashedModelName) {
            _nameField.stringValue = _stashedModelName;
            _stashedModelName = nil;
        }
        if (_stashedAPITag) {
            [_apiPopup selectItemWithTag:_stashedAPITag.integerValue];
            _stashedAPITag = nil;
        }
    }
    [self updateDynamicModelsEditorState];
}

// When auto-discovery is on, the Model field and the capability/limit controls
// are unused (the server provides names, capabilities, and context windows), so
// disable them to make that clear, and relabel Fetch as Refresh.
- (void)updateDynamicModelsEditorState {
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    // In auto-discovery mode the Model text field is replaced by a popup of the
    // discovered models, so hide the field (and clear it so a stale value can't
    // leak as a bogus name) and show the popup instead.
    _nameField.hidden = dynamic;
    _modelPopup.hidden = !dynamic;
    if (dynamic) {
        // Clear the hidden field so a stale value (or the internal auto-label a saved
        // entry loads with) can't leak as a bogus model tag. The user's typed name is
        // preserved/restored by dynamicModelsToggled:, not here.
        _nameField.stringValue = @"";
        [self reloadDynamicModelPopup];
    }
    _contextField.enabled = !dynamic;
    _responseField.enabled = !dynamic;
    _configurableThinkingButton.enabled = !dynamic;
    for (NSButton *button in _featureButtons.allValues) {
        button.enabled = !dynamic;
    }
    // Discovery is Ollama-native by construction (discovered models are always
    // api:.llama), so pin and disable the API popup: a still-live control would
    // imply a choice that has no effect, and could put a /v1 URL into an
    // inconsistent URL+API state (native builder POSTing to an OpenAI-compat path).
    if (dynamic) {
        [_apiPopup selectItemWithTag:iTermAIAPILlama];
    }
    _apiPopup.enabled = !dynamic;
    // Discovered models always authorize the automatic way (OllamaModelDiscovery
    // builds them without a credential), so don't offer a choice that would be
    // ignored. Custom headers still carry any auth the server needs.
    if (dynamic) {
        [_credentialPopup selectItemWithTag:kAICredentialTagAutomatic];
    }
    _credentialPopup.enabled = !dynamic;
    [self updateEditorAPIKeyHint];
    [self updateAPIDependentControls];
}

- (void)fetchModels:(id)sender {
    [_window makeFirstResponder:nil];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (url.length == 0) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingURLTitle", nil, [NSBundle mainBundle], @"Missing URL", @"Alert title shown when the user fetches models without entering a server URL"),
                                         NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingURLBody", nil, [NSBundle mainBundle], @"Enter the server URL before fetching models.", @"Alert body shown when the user fetches models without entering a server URL"),
                                         _window);
        return;
    }
    if (_fetchingModels) {
        return;
    }
    NSButton *button = _fetchModelsButton;
    _fetchingModels = YES;
    [self updateFetchModelsButton];
    NSArray<NSDictionary<NSString *, NSString *> *> *headers = [self nonEmptyHeaders];
    __weak __typeof(self) weakSelf = self;

    // Auto-discovery mode: seed the cache the model pickers read from (forced, so a
    // slow background refresh already in flight can't swallow this user action) and
    // report the count. An empty-but-reachable server is a SUCCESS (0 models), not
    // an error, matching the cache's failure-vs-empty distinction.
    if (_dynamicModelsButton.state == NSControlStateValueOn) {
        [iTermOllamaModelCache.shared refreshEndpoint:url
                                              headers:headers
                                                force:YES
                                           completion:^(NSInteger count, BOOL failed) {
            __strong __typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf->_fetchingModels = NO;
            [strongSelf updateFetchModelsButton];
            // The cache is now seeded for this URL: repopulate the model popup so
            // the discovered tags are selectable without reopening the editor.
            [strongSelf reloadDynamicModelPopup];
            NSString *heading;
            NSString *body;
            if (failed) {
                heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotReachServerTitle", nil, [NSBundle mainBundle], @"Could Not Reach Server", @"Alert title shown when refreshing the Ollama model list fails");
                body = NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotReachServerBody", nil, [NSBundle mainBundle], @"Could not reach the Ollama server to list its models. Check that it is running and the URL is correct.", @"Alert body shown when refreshing the Ollama model list fails");
            } else {
                heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelsRefreshedTitle", nil, [NSBundle mainBundle], @"Models Refreshed", @"Alert title shown after successfully refreshing the Ollama model list");
                body = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelsRefreshedBody", nil, [NSBundle mainBundle], @"Found %ld installed models. Choose one from the Model popup, or “All installed models” to expose every one.", @"Alert body after refreshing the Ollama model list; %ld is the number of models found"), (long)count];
            }
            iTermGeneralPreferencesShowSheet(heading, body, strongSelf->_window);
        }];
        return;
    }

    // Single-model mode: list the names and offer one to paste into the Model
    // field. Here an empty server IS a dead end (nothing to pick), so the names
    // path's "no models" error is appropriate.
    void (^completion)(NSArray<NSString *> *, NSString *) = ^(NSArray<NSString *> *names, NSString *errorMessage) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf->_fetchingModels = NO;
        [strongSelf updateFetchModelsButton];
        if (errorMessage) {
            iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotFetchModelsTitle", nil, [NSBundle mainBundle], @"Could Not Fetch Models", @"Alert title shown when listing the server's models fails"),
                                             errorMessage,
                                             strongSelf->_window);
            return;
        }
        // Discovery mode turned on while the fetch ran: its popup replaces the
        // Model field, so a menu filling that hidden field would do nothing.
        if (strongSelf->_dynamicModelsButton.state == NSControlStateValueOn) {
            return;
        }
        [strongSelf presentModelMenu:names fromButton:button];
    };
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    if (api == iTermAIAPILlama) {
        [iTermOllamaModelDiscovery fetchModelNamesFromEndpoint:url
                                                       headers:headers
                                                       timeout:10
                                                    completion:completion];
        return;
    }
    NSString *name =
        [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *apiKey = [iTermAIModelListDiscovery apiKeyForURL:url
                                                           api:api
                                                     modelName:name
                                                    credential:[self selectedCredentialStoredValue]
                                                   modelAPIKey:[self trimmedModelAPIKey]];
    [iTermAIModelListDiscovery fetchModelNamesFromEndpoint:url
                                                       api:api
                                                    apiKey:apiKey
                                                   headers:headers
                                                   timeout:10
                                                completion:completion];
}

- (void)presentModelMenu:(NSArray<NSString *> *)names fromButton:(NSButton *)button {
    NSMenu *menu = [[NSMenu alloc] init];
    for (NSString *name in names) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name
                                                      action:@selector(modelMenuItemSelected:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = name;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(button.bounds))
                            inView:button];
}

- (void)modelMenuItemSelected:(NSMenuItem *)item {
    NSString *name = item.representedObject;
    if ([name isKindOfClass:NSString.class]) {
        _nameField.stringValue = name;
        [self updateEditorAPIKeyHint];
    }
}

// The management-list label for a dynamic (auto-discovering) entry. It has no
// single model name, so derive a stable, URL-scoped label (distinct per server)
// rather than reusing whatever was left in the disabled Model field. Two dynamic
// entries for the same server therefore collide on the uniqueness check.
- (NSString *)ollamaAutoLabelForURL:(NSString *)url {
    // Reuse the discovery layer's server label, which normalizes a missing scheme
    // (so scheme-less "host:port" endpoints don't all collapse to one label) and
    // includes the scheme (so http/https to the same host are distinct). This is
    // what the per-server uniqueness check keys on.
    // Localization unneeded: this is a stored model-name identity that the
    // per-server uniqueness check keys on and that is persisted, so it must stay
    // stable across locales (see docs/localization.md, "stable identifiers").
    return [NSString stringWithFormat:@"Ollama (auto): %@",
            [iTermOllamaModelDiscovery serverLabelForEndpoint:url]];
}

- (void)testClicked:(id)sender {
    if (_connectionTest) {
        // The button reads “Stop Test” while a test runs.
        [_connectionTest cancel];
        return;
    }
    // Commit any in-progress header cell edit so the probe uses what's on screen.
    [_window makeFirstResponder:nil];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // In auto-discovery mode the Model field is hidden and cleared, and the
    // model lives in the popup instead, so reading the field would always find
    // it empty and refuse to test a perfectly complete configuration. Resolve
    // it the same way saveClicked does.
    NSString *name;
    NSString *missing = nil;
    if (_dynamicModelsButton.state == NSControlStateValueOn) {
        id popupSelection = _modelPopup.selectedItem.representedObject;
        name = [popupSelection isKindOfClass:NSString.class] ? popupSelection : @"";
        if (name.length == 0) {
            // "All installed models" names no single model, but the probe has to
            // ask for one. Use a discovered model, which is what this entry
            // expands to at runtime.
            name = [iTermOllamaModelCache.shared cachedModelNamesForEndpoint:url
                                                                      headers:[self nonEmptyHeaders]].firstObject ?: @"";
            if (name.length == 0) {
                missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingDiscoveredModel", nil, [NSBundle mainBundle], @"Choose a model, or click Refresh Models first, so there is something to test with.", @"Body of alert shown when an auto-discovery entry has no model to test against");
            }
        }
    } else {
        name = [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length == 0) {
            missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoText", nil, [NSBundle mainBundle], @"Enter a model name and URL before testing the connection.", @"Body of alert shown when required fields are empty before testing");
        }
    }
    if (url.length == 0) {
        missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoText", nil, [NSBundle mainBundle], @"Enter a model name and URL before testing the connection.", @"Body of alert shown when required fields are empty before testing");
    }
    if (missing) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoTitle", nil, [NSBundle mainBundle], @"Missing Information", @"Title of alert shown when required fields are empty before testing"),
                                         missing,
                                         _window);
        return;
    }
    // The request leaves out headers that aren't valid, so a test that
    // succeeded without them would mislead. Refuse them as Save does.
    NSString *headerFailure = [AICustomHeaders validationFailureForHeaders:_headers];
    if (headerFailure) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.InvalidModelTitle", nil, [NSBundle mainBundle], @"Invalid Manual AI Model", @"Title of alert shown when a manual AI model fails validation"),
                                         headerFailure,
                                         _window);
        return;
    }
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    const BOOL functionCalling =
        _featureButtons[kAIManualModelFunctionCallingKey].state == NSControlStateValueOn;
    const BOOL supportsTemperature =
        _supportsTemperatureButton.state == NSControlStateValueOn;

    _testButtonIdleTitle = _testButton.title;
    // A test against an unresponsive server lasts as long as the AI timeout,
    // so let the user stop it rather than disabling the button.
    _testButton.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.StopTest", nil, [NSBundle mainBundle], @"Stop Test", @"Title of the test button while an AI connection test is running; clicking it stops the test");
    [_testSpinner startAnimation:nil];
    __weak __typeof(self) weakSelf = self;
    __block BOOL finished = NO;
    iTermAIConnectionTest *test =
    [iTermAIConnectionTester testModelName:name
                                       url:url
                                       api:api
                                credential:[self selectedCredentialStoredValue]
                               modelAPIKey:[self trimmedModelAPIKey]
                           functionCalling:functionCalling
                       supportsTemperature:supportsTemperature
                             customHeaders:[self nonEmptyHeaders]
                                  inWindow:_window
                                completion:^(iTermAIConnectionTestOutcome outcome, NSString *message) {
        finished = YES;
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf->_testSpinner stopAnimation:nil];
        strongSelf->_testButton.title = strongSelf->_testButtonIdleTitle;
        strongSelf->_connectionTest = nil;
        if (outcome == iTermAIConnectionTestOutcomeCancelled) {
            return;
        }
        NSString *heading;
        if (outcome == iTermAIConnectionTestOutcomeSuccess) {
            heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConnectionSucceeded", nil, [NSBundle mainBundle], @"Connection Succeeded", @"Title of alert when the AI connection test succeeds");
        } else {
            heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConnectionFailed", nil, [NSBundle mainBundle], @"Connection Failed", @"Title of alert when the AI connection test fails");
        }
        iTermGeneralPreferencesShowSheet(heading, message ?: @"", strongSelf->_window);
    }];
    // The completion may already have run (for example, a URL that isn't valid).
    if (!finished) {
        _connectionTest = test;
    }
}

- (void)cancelClicked:(id)sender {
    [_connectionTest cancel];
    [_window.sheetParent endSheet:_window returnCode:NSModalResponseCancel];
}

- (void)saveClicked:(id)sender {
    // The Save button is momentary and refuses first responder, so a mouse click
    // does not end an in-progress header cell edit. Force it to commit into
    // _headers before we read them, or the last-typed header is lost.
    [_window makeFirstResponder:nil];
    NSString *name =
        [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    // The discovered model chosen in the popup ("" = every model). Read here so it
    // can also seed the management-list label.
    id popupSelection = _modelPopup.selectedItem.representedObject;
    NSString *selectedModel = (dynamic && [popupSelection isKindOfClass:NSString.class]) ? popupSelection : @"";
    // The management-list label: for a whole-server dynamic entry, a URL-scoped
    // label (one per server). For a single chosen model, "model (server)" so the
    // user can add several models from the same server as distinct entries. The
    // uniqueness check runs on this label.
    NSString *storedName;
    if (dynamic) {
        storedName = selectedModel.length
            ? [NSString stringWithFormat:@"%@ (%@)", selectedModel,
               [iTermOllamaModelDiscovery serverLabelForEndpoint:url]]
            : [self ollamaAutoLabelForURL:url];
    } else {
        storedName = name;
    }
    NSString *failure = nil;
    // In auto-discovery mode the model name, context window, and response limit
    // come from the server per model, so only the URL is required.
    if (url.length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLRequired", nil, [NSBundle mainBundle], @"URL is required.", @"Validation error when the URL is empty");
    } else if (!dynamic && name.length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelRequired", nil, [NSBundle mainBundle], @"Model is required.", @"Validation error when the model name is empty");
    } else if (!dynamic && _contextField.integerValue <= 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ContextTokensPositive", nil, [NSBundle mainBundle], @"Context tokens must be greater than zero.", @"Validation error when context tokens is not positive");
    } else if (!dynamic && _responseField.integerValue <= 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MaxResponseTokensPositive", nil, [NSBundle mainBundle], @"Max response tokens must be greater than zero.", @"Validation error when max response tokens is not positive");
    } else if ([self selectedCredentialKind] == iTermAICredentialKindModelKey &&
               [self trimmedModelAPIKey].length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelAPIKeyRequired", nil, [NSBundle mainBundle], @"Enter this model’s API key, or choose a different API key option.", @"Validation error when a manual AI model is set to use its own API key but none was entered");
    } else if (_nameIsTaken && _nameIsTaken(storedName)) {
        failure = dynamic ? (selectedModel.length
                                ? NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelEntryExists", nil, [NSBundle mainBundle], @"There is already an entry for this model on this server.", @"Validation error when an entry for this model already exists on a server")
                                : NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutoDiscoverEntryExists", nil, [NSBundle mainBundle], @"There is already an auto-discover entry for this server.", @"Validation error when an auto-discover entry already exists for a server"))
                          : NSLocalizedStringWithDefaultValue(@"AIModelEditor.NamesUnique", nil, [NSBundle mainBundle], @"Manual model names must be unique.", @"Validation error when a manual model name is already taken");
    }
    // Validate custom headers here rather than in the per-cell delegate: the Save
    // button click ends the active cell edit, so a per-cell alert would race the
    // sheet teardown. Blank-name rows are dropped on save, so skip them.
    if (!failure) {
        failure = [AICustomHeaders validationFailureForHeaders:_headers];
    }
    if (failure) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.InvalidModelTitle", nil, [NSBundle mainBundle], @"Invalid Manual AI Model", @"Title of alert shown when a manual AI model fails validation"),
                                         failure,
                                         _window);
        return;
    }

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *configurationID = _base[kAIManualModelIDKey] ?: NSUUID.UUID.UUIDString;
    result[kAIManualModelIDKey] = configurationID;
    // Always stored, Automatic included: an absent value marks a configuration
    // saved before Automatic became host-bound (LLMMetadata.credential).
    result[kAIManualModelCredentialKey] = [self selectedCredentialStoredValue];
    // The model's own key lives in the keychain under its configuration ID, never
    // in user defaults. Don't leave a key behind when the model stops using it.
    if ([self selectedCredentialKind] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:[self trimmedModelAPIKey] forConfigurationID:configurationID];
    } else if ([iTermAIModelCredential kindForStoredValue:_base[kAIManualModelCredentialKey]] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:nil forConfigurationID:configurationID];
    }
    // The management-list row name: the URL-scoped label for a dynamic entry (the
    // picker shows the discovered tags, not this label), else the typed name.
    result[kAIManualModelNameKey] = storedName;
    result[kAIManualModelURLKey] = url;
    result[kAIManualModelAPIKey] = @(_apiPopup.selectedItem.tag);
    result[kAIManualModelContextWindowTokensKey] = @(_contextField.integerValue);
    result[kAIManualModelMaxResponseTokensKey] = @(_responseField.integerValue);
    result[kAIManualModelVectorStoreKey] = @(_vectorStorePopup.selectedItem.tag);
    result[kAIManualModelSupportsTemperatureKey] =
        @(_supportsTemperatureButton.state == NSControlStateValueOn);
    result[kAIManualModelConfigurableThinkingKey] =
        @(_configurableThinkingButton.state == NSControlStateValueOn);
    result[kAIManualModelDynamicModelsKey] = @(dynamic);
    // The chosen discovered model for a dynamic entry ("" = every model).
    if (dynamic) {
        result[kAIManualModelDynamicSelectedModelKey] = selectedModel;
    }
    for (NSString *key in _featureButtons) {
        result[key] = @(_featureButtons[key].state == NSControlStateValueOn);
    }
    result[kAIManualModelCustomHeadersKey] = [self nonEmptyHeaders];
    _result = result;
    [_connectionTest cancel];
    [_window.sheetParent endSheet:_window returnCode:NSModalResponseOK];
}

@end

@interface GeneralPreferencesViewController () <iTermManualAIModelsPanelDelegate>
@end

@implementation GeneralPreferencesViewController {
    BOOL _awoken;
    // Retained while their sheets are presented (table delegate/dataSource are
    // weak, so nothing else keeps these alive).
    iTermManualAIModelsPanelController *_manualModelsPanel;
    iTermManualAIModelEditorController *_manualModelEditor;
    // open bookmarks when iterm starts
    IBOutlet NSButton *_openBookmark;
    IBOutlet NSButton *_advancedGPUPrefsButton;

    // Open saved window arrangement at startup
    IBOutlet NSPopUpButton *_openWindowsAtStartup;
    IBOutlet NSTextField *_openWindowsAtStartupLabel;
    IBOutlet NSButton *_alwaysOpenWindowAtStartup;
    IBOutlet NSTextField *_alwaysOpenLegend;
    IBOutlet NSButton *_restoreWindowsToSameSpaces;

    IBOutlet NSMenuItem *_openDefaultWindowArrangementItem;

    // Quit when all windows are closed
    IBOutlet NSButton *_quitWhenAllWindowsClosed;

    // Confirm closing multiple sessions
    IBOutlet id _confirmClosingMultipleSessions;

    // Warn when quitting
    IBOutlet id _promptOnQuit;
    IBOutlet NSButton *_evenIfThereAreNoWindows;

    // Instant replay memory usage.
    IBOutlet NSTextField *_irMemory;
    IBOutlet NSTextField *_irMemoryLabel;

    // Save copy paste history
    IBOutlet NSButton *_savePasteHistory;

    // Use GPU?
    IBOutlet NSButton *_gpuRendering;
    IBOutlet NSButton *_advancedGPU;
    iTermAdvancedGPUSettingsWindowController *_advancedGPUWindowController;

    IBOutlet NSButton *_maximizeThroughput;
    IBOutlet NSSlider *_maximumConcurrentTokenExecutions;
    IBOutlet NSButton *_maximumConcurrentTokenExecutionsAutomatic;
    IBOutlet NSButton *_enableAPI;
    IBOutlet NSPopUpButton *_apiPermission;
    IBOutlet NSButton *_browserScriptingPermissions;

    // Enable bonjour
    IBOutlet NSButton *_enableBonjour;

    IBOutlet NSButton *_notifyOnlyCriticalShellIntegrationUpdates;

    // Check for updates automatically
    IBOutlet NSButton *_checkUpdate;

    // Prompt for test-release updates
    IBOutlet NSButton *_checkTestRelease;

    // Warning that nightly builds can't update to beta/release
    IBOutlet NSTextField *_nightlyBuildNotice;

    // Load prefs from custom folder
    IBOutlet NSButton *_loadPrefsFromCustomFolder;  // Should load?
    IBOutlet NSTextField *_prefsCustomFolder;  // Path or URL text field
    IBOutlet NSImageView *_prefsDirWarning;  // Image shown when path is not writable
    IBOutlet NSButton *_browseCustomFolder;  // Push button to open file browser
    IBOutlet NSButton *_pushToCustomFolder;  // Push button to copy local to remote
    IBOutlet NSPopUpButton *_saveChanges;  // Save settings to folder when
    IBOutlet NSTextField *_saveChangesLabel;

    IBOutlet NSButton *_useCustomScriptsFolder;
    IBOutlet NSTextField *_customScriptsFolder;
    IBOutlet NSImageView *_customScriptsFolderWarning;
    IBOutlet NSButton *_browseCustomScriptsFolder;

    // Copy to clipboard on selection
    IBOutlet NSButton *_selectionCopiesText;

    // Copy includes trailing newline
    IBOutlet NSButton *_copyLastNewline;

    // Triple click selects full, wrapped lines.
    IBOutlet NSButton *_tripleClickSelectsFullLines;

    // Double click perform smart selection
    IBOutlet NSButton *_doubleClickPerformsSmartSelection;

    // Allow clipboard access by terminal applications
    IBOutlet NSButton *_allowClipboardAccessFromTerminal;

    // Characters considered part of word
    IBOutlet NSTextField *_wordChars;
    IBOutlet NSTextField *_wordCharsRegex;
    IBOutlet NSTextField *_wordCharsLabel;
    IBOutlet NSPopUpButton *_wordMode;

    // Smart window placement
    IBOutlet NSButton *_smartPlacement;
    IBOutlet NSButton *_useAutoSaveFrames;
    IBOutlet NSButton *_rememberPositionOnly;
    IBOutlet NSButton *_defaultPositioning;
    IBOutlet NSView *_placementContainer;

    // Adjust window size when changing font size
    IBOutlet NSButton *_adjustWindowForFontSizeChange;

    // Zoom vertically only
    IBOutlet NSButton *_maxVertically;

    IBOutlet NSButton *_separateWindowTitlePerTab;

    // Lion-style fullscreen
    IBOutlet NSButton *_lionStyleFullscreen;

    // Open tmux windows in [windows, tabs]
    IBOutlet NSButton *_openTmuxWindowsAsTabsInAttachingWindow;
    IBOutlet NSTextField *_whenAttachingTmuxLabel;
    IBOutlet NSPopUpButton *_openUnrecognizedTmuxWindowsIn;

    // Hide the tmux client session
    IBOutlet NSButton *_autoHideTmuxClientSession;
    
    IBOutlet NSButton *_useTmuxProfile;
    IBOutlet NSButton *_useTmuxStatusBar;

    IBOutlet NSTextField *_tmuxPauseModeAgeLimit;
    IBOutlet NSButton *_unpauseTmuxAutomatically;
    IBOutlet NSButton *_tmuxWarnBeforePausing;

    IBOutlet NSButton *_syncTmuxClipboard;

    IBOutlet NSTabView *_tabView;

    IBOutlet NSButton *_enterCopyModeAutomatically;
    IBOutlet NSButton *_warningButton;
    iTermUserDefaultsObserver *_observer;

    IBOutlet NSButton *_clickToSelectCommand;
    IBOutlet NSButton *_wrapDroppedFilenamesInQuotesWhenPasting;

    IBOutlet NSPopUpButton *_allowsSendingClipboardContents;
    IBOutlet NSTextField *_allowsSendingClipboardContentsLabel;

    IBOutlet NSButton *_disableConfirmationOnShutdown;

    IBOutlet NSButton *_openAIAPIKey;
    IBOutlet NSTextField *_openAIAPIKeyLabel;
    NSMutableArray<NSSecureTextField *> *_aiAPIKeySheetFields;

    IBOutlet NSPopUpButton *_promptSelector;
    IBOutlet NSTextView *_aiPrompt;
    IBOutlet NSImageView *_aiPromptWarning;  // Image shown when a prompt lacks its required substring

    BOOL _customScriptsFolderDidChange;

    IBOutlet NSButton *_resetAIPrompt;
    IBOutlet NSTextField *_aiTimeout;
    IBOutlet NSButton *_automaticallyUpdateAIModels;
    IBOutlet NSButton *_updateAIModelsNowButton;

    IBOutlet NSTextField *_aiPluginLabel;
    IBOutlet NSButton *_enableAI;
    IBOutlet NSTextField *_pluginStatus;
    IBOutlet NSButton *_installPluginButton;
    BOOL _pluginOK;

    IBOutlet NSButton *_useRecommendedModel;
    IBOutlet NSButton *_manualAIConfiguration;
    IBOutlet NSPopUpButton *_aiVendor;
    // Shown, overlapping the "runs on-device" hint, only when the built-in Ollama
    // vendor is the default: its models are discovered from the local server, so
    // the user picks the regular and budget models here (there is no sane
    // automatic choice). See updateLocalModelSettingsUI.
    IBOutlet NSView *_localModelSettingsView;
    IBOutlet NSPopUpButton *_ollamaRegularModelPopup;
    IBOutlet NSPopUpButton *_ollamaBudgetModelPopup;
    IBOutlet NSButton *_aiSafetyCheck;
    IBOutlet NSButton *_aiZeroDataRetention;

    IBOutlet NSTextField *_checkTerminalStateLabel; // Check Terminal State
    IBOutlet NSPopUpButton *_checkTerminalStateButton;
    IBOutlet NSTextField *_runCommandsLabel; // Run Commands
    IBOutlet NSPopUpButton *_runCommandsButton;
    IBOutlet NSTextField *_viewHistoryLabel; // View History
    IBOutlet NSPopUpButton *_viewHistoryButton;
    IBOutlet NSTextField *_writeToClipboardLabel; // Write to the Clipboard
    IBOutlet NSPopUpButton *_writeToClipboardButton;
    IBOutlet NSTextField *_controlTerminalLabel; // Control Terminal
    IBOutlet NSPopUpButton *_controlTerminalButton;
    IBOutlet NSTextField *_viewManpagesLabel; // View Manpages
    IBOutlet NSPopUpButton *_viewManpagesButton;
    IBOutlet NSTextField *_writeToFilesystemLabel; // View Manpages
    IBOutlet NSPopUpButton *_writeToFilesystemButton;
    IBOutlet NSTextField *_actInWebBrowserLabel; // Act in web browser
    IBOutlet NSPopUpButton *_actInWebBrowserButton;
    IBOutlet NSButton *_aiCompletions;

    IBOutlet NSButton *_enableRTL;
    IBOutlet NSButton *_sshIntegrationForURLs;

    NSString *_lastModel;

    IBOutlet NSTextField *_mainAIAPIKeyHint;
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(savedArrangementChanged:)
                                                     name:kSavedArrangementDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(didRevertPythonAuthenticationMethod:)
                                                     name:iTermAPIHelperDidDetectChangeOfPythonAuthMethodNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(updateAlwaysOpenLegend)
                                                     name:iTermSessionBuriedStateChangeTabNotification
                                                   object:nil];
        _observer = [[iTermUserDefaultsObserver alloc] init];
        __weak __typeof(self) weakSelf = self;
        [_observer observeKey:@"NSQuitAlwaysKeepsWindows" block:^{
            [weakSelf updateEnabledState];
        }];

        static iTermUserDefaultsObserver *gRemotePrefsObserver;
        gRemotePrefsObserver = [[iTermUserDefaultsObserver alloc] init];
        [gRemotePrefsObserver observeKey:kPreferenceKeyCustomFolder block:^{
            DLog(@"Remote prefs changed from\n%@", [NSThread callStackSymbols]);
        }];
        [gRemotePrefsObserver observeKey:kPreferenceKeyLoadPrefsFromCustomFolder block:^{
            [weakSelf loadPrefsFromCustomFolderDidChangeByUI:NO];
        }];
    }
    return self;
}

- (void)dealloc {
    // Selector-based observers are auto-removed on macOS 10.11+, but be explicit
    // and uniform: this removes all of this controller's notification observations
    // (the arrangement/auth/buried-state ones registered above and the Ollama
    // model-cache one in setupDefaultAIModelSelector) in one place.
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)awakeFromNib {
    if (_awoken) {
        // View-based NSTableView lazily unarchives each NSTableCellView prototype
        // from an inline nib using File’s Owner as the nib owner, which causes a
        // second -awakeFromNib on this controller. Idempotency is required.
        return;
    }
    _awoken = YES;

    [self setupDefaultAIModelSelector];
    PreferenceInfo *info;

    __weak __typeof(self) weakSelf = self;
    [self defineControl:_openBookmark
                    key:kPreferenceKeyOpenBookmark
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_openWindowsAtStartup
                           key:kPreferenceKeyOpenArrangementAtStartup
                   relatedView:_openWindowsAtStartupLabel
                          type:kPreferenceInfoTypeCheckbox
                settingChanged:^(id sender) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        switch ([strongSelf->_openWindowsAtStartup selectedTag]) {
            case kUseSystemWindowRestorationSettingTag:
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;

            case kOpenDefaultWindowArrangementTag:
                [strongSelf setBool:YES forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;

            case kDontOpenAnyWindowsTag:
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:YES forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;
        }
        [strongSelf updateEnabledState];
    } update:^BOOL{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return NO;
        }
        if ([strongSelf boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kDontOpenAnyWindowsTag];
        } else if ([WindowArrangements count] &&
                   [self boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kOpenDefaultWindowArrangementTag];
        } else {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kUseSystemWindowRestorationSettingTag];
        }
        [strongSelf updateEnabledState];
        return YES;
    }];
    info.hasDefaultValue = ^BOOL{
        return [weakSelf boolForKey:kPreferenceKeyOpenArrangementAtStartup] == NO && [weakSelf boolForKey:kPreferenceKeyOpenNoWindowsAtStartup] == NO;
    };
    [self updateNonDefaultIndicatorVisibleForInfo:info];

    [_openDefaultWindowArrangementItem setEnabled:[WindowArrangements count] > 0];

    [self defineControl:_restoreWindowsToSameSpaces
                    key:kPreferenceKeyRestoreWindowsToSameSpaces
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_alwaysOpenWindowAtStartup
                    key:kPreferenceKeyAlwaysOpenWindowAtStartup
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self updateAlwaysOpenLegend];

    [self defineControl:_quitWhenAllWindowsClosed
                    key:kPreferenceKeyQuitWhenAllWindowsClosed
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_confirmClosingMultipleSessions
                    key:kPreferenceKeyConfirmClosingMultipleTabs
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_promptOnQuit
                           key:kPreferenceKeyPromptOnQuit
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        [weakSelf updateEnabledState];
    };

    [self defineControl:_disableConfirmationOnShutdown
                    key:kPreferenceKeyNeverBlockSystemShutdown
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_evenIfThereAreNoWindows
                    key:kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_irMemory
                           key:kPreferenceKeyInstantReplayMemoryMegabytes
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstantReplayMemoryLimit", nil, [NSBundle mainBundle], @"Instant Replay memory usage limit", @"Label for the Instant Replay memory limit setting")
                          type:kPreferenceInfoTypeIntegerTextField];
    info.range = NSMakeRange(0, 1000);

    info = [self defineControl:_savePasteHistory
                           key:kPreferenceKeySavePasteAndCommandHistory
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() {
        [[iTermShellHistoryController sharedInstance] backingStoreTypeDidChange];
    };

    info = [self defineControl:_gpuRendering
                           key:kPreferenceKeyUseMetal
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [weakSelf updateAdvancedGPUEnabled];
    };

    info = [self defineControl:_enableAPI
                           key:kPreferenceKeyEnableAPIServer
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.customSettingChangedHandler = ^(id sender) {
        [weakSelf enableAPISettingDidChange];
    };
    [iTermPreferenceDidChangeNotification subscribe:self
                                              block:^(iTermPreferenceDidChangeNotification * _Nonnull notification) {
        if ([notification.key isEqualToString:kPreferenceKeyEnableAPIServer]) {
            __typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                strongSelf->_enableAPI.state = NSControlStateValueOn;
            }
        }
    }];

    info = [self defineControl:_apiPermission
                           key:kPreferenceKeyAPIAuthentication
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.APIAuthMethod", nil, [NSBundle mainBundle], @"Authentication method for Python API", @"Label for the Python API authentication method setting")
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        return @([iTermAPIHelper requireApplescriptAuth] ? 0 : 1);
    };
    info.syntheticSetter = ^(NSNumber *newValue) {
        const BOOL useApplescript = (newValue.intValue == 0);
        [iTermAPIHelper setRequireApplescriptAuth:useApplescript
                                           window:self.view.window];
        [weakSelf updateAPIEnabledState];
    };
    info.shouldBeEnabled = ^BOOL{
        return [weakSelf boolForKey:kPreferenceKeyEnableAPIServer];
    };

    [self addViewToSearchIndex:_browserScriptingPermissions
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ScriptingPermissions", nil, [NSBundle mainBundle], @"Permissions for scripts and remote hosts", @"Search index display name for the panel listing websites where Python API scripts may load URLs or run JavaScript in a browser session, and remote hosts always allowed to use the iTerm2 API over SSH integration")
                       phrases:@[ @"Python API browser JavaScript load URL allowed websites",
                                  @"ssh", @"it2", @"remote", @"always allow", @"api access over ssh" ]
                           key:nil];

    _advancedGPUWindowController = [[iTermAdvancedGPUSettingsWindowController alloc] initWithWindowNibName:@"iTermAdvancedGPUSettingsWindowController"];
    [_advancedGPUWindowController.window orderOut:nil];
    _advancedGPUWindowController.viewController.disableWhenDisconnected.target = self;
    _advancedGPUWindowController.viewController.disableWhenDisconnected.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.disableWhenDisconnected
                                       key:kPreferenceKeyDisableMetalWhenUnplugged
                                      type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    _advancedGPUWindowController.viewController.disableInLowPowerMode.target = self;
    _advancedGPUWindowController.viewController.disableInLowPowerMode.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.disableInLowPowerMode
                                       key:kPreferenceKeyDisableInLowPowerMode
                                      type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    _advancedGPUWindowController.viewController.preferIntegratedGPU.target = self;
    _advancedGPUWindowController.viewController.preferIntegratedGPU.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.preferIntegratedGPU
                                       key:kPreferenceKeyPreferIntegratedGPU
                                      type:kPreferenceInfoTypeCheckbox];
    // Without this the binding enables the checkbox, undoing the sheet's check, and it could be
    // toggled on a Mac with only one GPU.
    const BOOL canPreferIntegratedGPU = [iTermAdvancedGPUSettingsViewController canPreferIntegratedGPU];
    info.shouldBeEnabled = ^BOOL{
        return canPreferIntegratedGPU;
    };
    [self updateEnabledStateForInfo:info];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };
    info.onChange = ^{
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.RestartRequired", nil, [NSBundle mainBundle], @"You must restart iTerm2 for this change to take effect.", @"Warning that a setting change requires restarting iTerm2")
                                   actions:@[ iTermLocalizedOK() ]
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                    window:nil];
    };


    [self addViewToSearchIndex:_advancedGPUPrefsButton
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AdvancedGPUSettings", nil, [NSBundle mainBundle], @"Advanced GPU settings", @"Search index display name for advanced GPU settings")
                       phrases:@[ _advancedGPUWindowController.viewController.disableWhenDisconnected.title,
                                  _advancedGPUWindowController.viewController.disableInLowPowerMode.title,
                                  _advancedGPUWindowController.viewController.preferIntegratedGPU.title ]
                           key:nil];

    info = [self defineControl:_maximizeThroughput
                           key:kPreferenceKeyMaximizeThroughput
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    [self defineMaximumConcurrentTokenExecutionsControls];

    [self defineControl:_enableBonjour
                    key:kPreferenceKeyAddBonjourHostsToProfiles
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_notifyOnlyCriticalShellIntegrationUpdates
                    key:kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_checkUpdate
                    key:kPreferenceKeyCheckForUpdatesAutomatically
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    if ([NSBundle it_isNightlyBuild]) {
        _checkTestRelease.enabled = NO;
    } else {
        _nightlyBuildNotice.hidden = YES;
    }
    [self defineControl:_checkTestRelease
                    key:kPreferenceKeyCheckForTestReleases
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    // ---------------------------------------------------------------------------------------------
    info = [self defineControl:_useCustomScriptsFolder
                           key:kPreferenceKeyUseCustomScriptsFolder
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() {
        [self useCustomScriptsFolderDidChange];
        [weakSelf customScriptsFolderDidChange];
        [weakSelf postCustomScriptsFolderDidChangeNotificationIfNeeded];
    };
    info.observer = ^() { [self updateCustomScriptsFolderViews]; };

    info = [self defineControl:_customScriptsFolder
                           key:kPreferenceKeyCustomScriptsFolder
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CustomScriptsFolder", nil, [NSBundle mainBundle], @"Custom folder for Python API scripts", @"Label for the custom scripts folder setting")
                          type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL() {
        return [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    };
    info.onChange = ^() {
        [self updateCustomScriptsFolderViews];
        [weakSelf customScriptsFolderDidChange];
    };
    info.controlTextDidEndEditing = ^(NSNotification *notif) {
        // Post here instead of onChange since a patial path, like "/", would kick off a very slow
        // recursive search for scripts.
        [weakSelf postCustomScriptsFolderDidChangeNotificationIfNeeded];
    };
    [self updateCustomScriptsFolderViews];

    // ---------------------------------------------------------------------------------------------
    info = [self defineControl:_loadPrefsFromCustomFolder
                           key:kPreferenceKeyLoadPrefsFromCustomFolder
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [self loadPrefsFromCustomFolderDidChangeByUI:YES]; };
    info.observer = ^() { [self updateRemotePrefsViews]; };

    info = [self defineControl:_saveChanges
                           key:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection
                   relatedView:_saveChangesLabel
                          type:kPreferenceInfoTypePopup];
    // Called when user interacts with control
    info.customSettingChangedHandler = ^(id sender) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [[iTermUserDefaults userDefaults] setBool:YES forKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection];
        [[iTermUserDefaults userDefaults] setObject:@([strongSelf->_saveChanges selectedTag])
                                                  forKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection];
    };

    // Called on programmatic change (e.g., selecting a different profile. Returns YES to avoid
    // normal code path.
    info.onUpdate = ^BOOL () {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return NO;
        }
        NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
        NSUInteger tag = iTermPreferenceSavePrefsModeNever;
        if ([userDefaults boolForKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection]) {
            tag = [userDefaults integerForKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection];
        }
        [strongSelf->_saveChanges selectItemWithTag:tag];
        return YES;
    };
    info.onUpdate();

    // ---------------------------------------------------------------------------------------------
    info = [self defineUnsearchableControl:_prefsCustomFolder
                                       key:kPreferenceKeyCustomFolder
                                      type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL() {
        return [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    };
    info.onChange = ^() {
        DLog(@"prefsCustomFolder did change");
        [iTermRemotePreferences sharedInstance].customFolderChanged = YES;
        [self updateRemotePrefsViews];
    };
    [self updateRemotePrefsViews];

    // ---------------------------------------------------------------------------------------------
    [self defineControl:_selectionCopiesText
                    key:kPreferenceKeySelectionCopiesText
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_copyLastNewline
                    key:kPreferenceKeyCopyLastNewline
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_allowClipboardAccessFromTerminal
                    key:kPreferenceKeyAllowClipboardAccessFromTerminal
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_wordMode
                            key:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode
                    relatedView:nil
                           type:kPreferenceInfoTypePopup];
    info.observer = ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        BOOL isRegexMode = ([strongSelf unsignedIntegerForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode] == iTermSelectionWordModeRegularExpression);
        // Show/hide the appropriate text field based on mode
        strongSelf->_wordChars.hidden = isRegexMode;
        strongSelf->_wordCharsRegex.hidden = !isRegexMode;
    };

    [self defineControl:_wordChars
                    key:kPreferenceKeyCharactersConsideredPartOfAWordForSelection
            relatedView:_wordCharsLabel
                   type:kPreferenceInfoTypeStringTextField];

    [self defineControl:_wordCharsRegex
                    key:kPreferenceKeyWordSelectionRegexPattern
            relatedView:_wordCharsLabel
                   type:kPreferenceInfoTypeStringTextField];

    // Set initial visibility based on current mode
    {
        BOOL isRegexMode = ([self unsignedIntegerForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode] == iTermSelectionWordModeRegularExpression);
        _wordChars.hidden = isRegexMode;
        _wordCharsRegex.hidden = !isRegexMode;
    }

    [self defineControl:_tripleClickSelectsFullLines
                    key:kPreferenceKeyTripleClickSelectsFullWrappedLines
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    info = [self defineControl:_doubleClickPerformsSmartSelection
                           key:kPreferenceKeyDoubleClickPerformsSmartSelection
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        BOOL enabled = ![strongSelf boolForKey:kPreferenceKeyDoubleClickPerformsSmartSelection];
        strongSelf->_wordChars.enabled = enabled;
        strongSelf->_wordCharsRegex.enabled = enabled;
        strongSelf->_wordCharsLabel.labelEnabled = enabled;
        strongSelf->_wordMode.enabled = enabled;
    };
    [self defineControl:_enterCopyModeAutomatically
                    key:kPreferenceKeyEnterCopyModeAutomatically
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_clickToSelectCommand
                    key:kPreferenceKeyClickToSelectCommand
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_wrapDroppedFilenamesInQuotesWhenPasting
                    key:kPreferenceKeyWrapDroppedFilenamesInQuotesWhenPasting
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_placementContainer
                           key:kPreferenceKeyWindowPlacement
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.NewWindowPlacement", nil, [NSBundle mainBundle], @"New window placement", @"Label for the new window placement setting")
                          type:kPreferenceInfoTypeRadioButton];

    [self defineControl:_adjustWindowForFontSizeChange
                    key:kPreferenceKeyAdjustWindowForFontSizeChange
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_maxVertically
                    key:kPreferenceKeyMaximizeVerticallyOnly
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_lionStyleFullscreen
                    key:kPreferenceKeyLionStyleFullscreen
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_separateWindowTitlePerTab
                    key:kPreferenceKeySeparateWindowTitlePerTab
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_openTmuxWindowsAsTabsInAttachingWindow
                           key:kPreferenceKeyOpenTmuxWindowsAsTabsInAttachingWindow
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        return @(mode == kOpenTmuxWindowsAsNativeTabsInExistingWindow);
    };
    info.syntheticSetter = ^(id newValue) {
        __strong __typeof(self) strongSelf = weakSelf;
        if ([NSNumber castFrom:newValue].boolValue) {
            [iTermPreferences setUnsignedInteger:kOpenTmuxWindowsAsNativeTabsInExistingWindow
                                          forKey:kPreferenceKeyOpenTmuxWindowsIn];
        } else if (strongSelf) {
            [iTermPreferences setUnsignedInteger:strongSelf->_openUnrecognizedTmuxWindowsIn.selectedTag
                                          forKey:kPreferenceKeyOpenTmuxWindowsIn];
        }
    };
    info = [self defineControl:_openUnrecognizedTmuxWindowsIn
                           key:kPreferenceKeyOpenUnrecognizedTmuxWindowsIn
                   relatedView:_whenAttachingTmuxLabel
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        if (mode == kOpenTmuxWindowsAsNativeTabsInExistingWindow) {
            return @(kOpenTmuxWindowsAsNativeTabsInNewWindow);
        }
        return @(mode);
    };
    info.syntheticSetter = ^(id newValue) {
        [iTermPreferences setUnsignedInteger:[NSNumber castFrom:newValue].unsignedIntegerValue
                                      forKey:kPreferenceKeyOpenTmuxWindowsIn];
    };
    info.shouldBeEnabled = ^BOOL{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        return (mode != kOpenTmuxWindowsAsNativeTabsInExistingWindow);
    };
    // Depend on the user defaults key, not the phony one, since it uses a User Defaults Observer to cause updates.
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyOpenTmuxWindowsIn
                                     controller:self];
    // This is how it was done before the great refactoring, but I don't see why it's needed.
    info.onChange = ^() { [weakSelf postRefreshNotification]; };
    [self updateEnabledStateForInfo:info];

    [self defineControl:_autoHideTmuxClientSession
                    key:kPreferenceKeyAutoHideTmuxClientSession
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_useTmuxProfile
                    key:kPreferenceKeyUseTmuxProfile
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_useTmuxStatusBar
                    key:kPreferenceKeyUseTmuxStatusBar
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_tmuxPauseModeAgeLimit
                    key:kPreferenceKeyTmuxPauseModeAgeLimit
            displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.TmuxPauseAgeLimit", nil, [NSBundle mainBundle], @"Pause a tmux pane if it would take more than this many seconds to catch up.", @"Label for the tmux pause age limit setting")
                   type:kPreferenceInfoTypeUnsignedIntegerTextField];
    [self defineControl:_unpauseTmuxAutomatically
                    key:kPreferenceKeyTmuxUnpauseAutomatically
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_tmuxWarnBeforePausing
                    key:kPreferenceKeyTmuxWarnBeforePausing
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_syncTmuxClipboard
                    key:kPreferenceKeyTmuxSyncClipboard
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_allowsSendingClipboardContents
                           key:kPreferenceKeyPhonyAllowSendingClipboardContents
                   relatedView:_allowsSendingClipboardContentsLabel
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        return @([iTermPasteboardReporter configuration]);
    };
    info.syntheticSetter = ^(NSNumber *newValue) {
        [iTermPasteboardReporter setConfiguration:newValue.intValue];
    };
    PreferenceInfo *allowSendingClipboardInfo = info;

    /// -------

    [self addViewToSearchIndex:_openAIAPIKey
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ManageAIAPIKeys", nil, [NSBundle mainBundle], @"Manage AI API Keys", @"Title for the AI API keys management UI")
                       phrases:@[ @"Set API key for AI",
                                   @"OpenAI Anthropic Gemini DeepSeek API keys" ]
                           key:kPreferenceKeyAIAPIKey];

    info = [self defineControl:_aiPrompt
                           key:kPreferenceKeyAIPromptPlaceholder
                   relatedView:_promptSelector
                          type:kPreferenceInfoTypeStringTextView];
    info.observer = ^{
        [weakSelf updateAIPromptWarning];
    };
    info.syntheticGetter = ^id{
        NSString *key = [weakSelf keyForCurrentlySelectedAIPrompt];
        return [iTermPreferences stringForKey:key];
    };
    info.syntheticSetter = ^(id newValue) {
        NSString *key = [weakSelf keyForCurrentlySelectedAIPrompt];
        [iTermPreferences setWithoutSideEffectsObject:newValue forKey:key];
    };
    // A global agent prompt only reaches Claude Code’s subagents if the hook
    // has SubagentStart, which installs from before it was added lack.
    info.controlTextDidEndEditing = ^(NSNotification *notification) {
        [iTermClaudeCodeSubagentHookOffer promptEditingDidEndWithWindow:weakSelf.view.window];
    };

    info = [self defineControl:_checkTerminalStateButton
                           key:kPreferenceKeyAIPermissionCheckTerminalState
                   relatedView:_checkTerminalStateLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_runCommandsButton
                           key:kPreferenceKeyAIPermissionRunCommands
                   relatedView:_runCommandsLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_viewHistoryButton
                           key:kPreferenceKeyAIPermissionViewHistory
                   relatedView:_viewHistoryLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_writeToClipboardButton
                           key:kPreferenceKeyAIPermissionWriteToClipboard
                   relatedView:_writeToClipboardLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_controlTerminalButton
                           key:kPreferenceKeyAIPermissionControlTerminal
                   relatedView:_controlTerminalLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_viewManpagesButton
                           key:kPreferenceKeyAIPermissionViewManpages
                   relatedView:_viewManpagesLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_writeToFilesystemButton
                           key:kPreferenceKeyAIPermissionWriteToFilesystem
                   relatedView:_writeToFilesystemLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_actInWebBrowserButton
                           key:kPreferenceKeyAIPermissionActInWebBrowser
                   relatedView:_actInWebBrowserLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    [_observer observeKey:kPreferenceKeyUseRecommendedAIModel block:^{
        [weakSelf reloadDefaultAIModelPopup];
        [weakSelf updateCoarseAIModelSettingsEnabled];
    }];
    [_observer observeKey:kPreferenceKeyAIVendor block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [_observer observeKey:kPreferenceKeyAIModel block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [_observer observeKey:kPreferenceKeyAIManualModelConfigurations block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [self addViewToSearchIndex:_aiPluginLabel
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstallAIPlugin", nil, [NSBundle mainBundle], @"Install AI Plugin", @"Search index display name for the install AI plugin action")
                       phrases:@[ @"AI Plugin" ]
                           key:kPhonyPreferenceKeyInstallAIPlugin];

    info = [self defineControl:_enableAI
                           key:kPreferenceKeyEnableAI
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id{
        NSNumber *result = @(iTermSecureUserDefaults.instance.enableAI);
        DLog(@"enableAI=%@\n%@", result, [NSThread callStackSymbols]);
        return result;
    };
    info.syntheticSetter = ^(id newValue) {
        DLog(@"set enableAI<-%@\n%@", newValue, [NSThread callStackSymbols]);
        iTermSecureUserDefaults.instance.enableAI = [newValue boolValue];
        [weakSelf updateAIEnabled];
    };
    PreferenceInfo *enableAIInfo = info;


    info = [self defineControl:_aiCompletions
                           key:kPreferenceKeyAICompletion
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id {
        return @(iTermSecureUserDefaults.instance.aiCompletionsEnabled);
    };
    info.syntheticSetter = ^(id newValue) {
        const BOOL setting = [newValue boolValue];
        if (setting == iTermSecureUserDefaults.instance.defaultValue_aiCompletionsEnabled) {
            [iTermSecureUserDefaults.instance resetAICompletionsEnabled];
        } else {
            iTermSecureUserDefaults.instance.aiCompletionsEnabled = [newValue boolValue];
        }
    };
    [self defineControl:_aiTimeout
                    key:kPreferenceKeyAITimeout
            displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AITimeout", nil, [NSBundle mainBundle], @"AI timeout", @"Label for the AI request timeout setting")
                   type:kPreferenceInfoTypeIntegerTextField];

    info = [self defineControl:_aiSafetyCheck
                           key:kPreferenceKeyAISafetyCheck
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        // A choice made here is never a 3.6 setting to migrate.
        [iTermMigrationHelper noteAISafetyCheckChosenByUser];
    };

    [self defineControl:_aiZeroDataRetention
                    key:kPreferenceKeyAIZeroDataRetention
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_automaticallyUpdateAIModels
                           key:kPreferenceKeyAIModelUpdatesEnabled
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if ([iTermPreferences boolForKey:kPreferenceKeyAIModelUpdatesEnabled]) {
            // Ticking the visible, labeled checkbox is itself consent to the
            // network fetch on this machine, so record it and skip the one-time
            // consent modal here. A different machine that syncs this preference
            // on still confirms via the modal (the existing per-machine logic).
            [iTermUserDefaults setAiModelCatalogUpdateConsent:iTermAIModelCatalogUpdateConsentGranted];
        }
    };

    // ---------------------------------------------------------------------------------------------
    [self defineControl:_enableRTL
                    key:kPreferenceKeyBidi
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
     [self defineControl:_sshIntegrationForURLs
                     key:kPreferenceKeySshIntegrationForURLs
             relatedView:nil
                    type:kPreferenceInfoTypeCheckbox];

    [self validatePlugin];
    [self updateEnabledState];
    [self commitControls];
    [self updateValueForInfo:allowSendingClipboardInfo];
    [self updateValueForInfo:enableAIInfo];
    [self updateAIEnabled];
}

// \(ai.<name>): how a prompt template interpolates a feature-supplied variable.
static NSString *iTermAIPromptRequiredVariable(NSString *name) {
    return [NSString stringWithFormat:@"\\(ai.%@)", name];
}

// The single source of per-prompt metadata: the preference key plus,
// for prompts whose template must contain a substring that a feature
// replaces (such as a \(ai.<name>) variable), that substring and a
// sentence explaining what replaces it. The switch is exhaustive so
// adding a prompt forces this method to be updated; everything else
// (warning logic, reset, editor binding) derives from it. The shared
// "must contain" sentence is composed once in updateAIPromptWarning.
// Out params may be NULL.
- (NSString *)keyForCurrentlySelectedAIPromptGetting:(NSString **)requiredSubstring
                                 substringExplanation:(NSString **)substringExplanation {
    NSString *required = nil;
    NSString *explanation = nil;
    NSString *key;
    switch ((iTermAIPrompt)_promptSelector.selectedTag) {
        case iTermAIPromptEngageAI:
            required = iTermAIPromptRequiredVariable(iTermAIPromptVariablePrompt);
            explanation = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptEngageExplanation", nil, [NSBundle mainBundle], @"The query you enter will replace it when speaking to the AI. For example: “Write a unix command to \\(ai.prompt).”", @"Explanation of the ai.prompt variable in the AI prompt editor");
            key = kPreferenceKeyAIPrompt;
            break;
        case iTermAIPromptAIChat:
            key = kPreferenceKeyAIPromptAIChat;
            break;
        case iTermAIPromptAIChatReadOnlyTerminal:
            key = kPreferenceKeyAIPromptAIChatReadOnlyTerminal;
            break;
        case iTermAIPromptAIChatReadWriteTerminal:
            key = kPreferenceKeyAIPromptAIChatReadWriteTerminal;
            break;
        case iTermAIPromptAIChatBrowser:
            key = kPreferenceKeyAIPromptAIChatBrowser;
            break;
        case iTermAIPromptAIChatReadOnlyTerminalBrowser:
            key = kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser;
            break;
        case iTermAIPromptAIChatReadWriteTerminalBrowser:
            key = kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser;
            break;
        case iTermAIPromptAIChatOrchestration:
            key = kPreferenceKeyAIPromptAIChatOrchestration;
            break;
        case iTermAIPromptCodeReviewSystem:
            key = kPreferenceKeyAIPromptCodeReviewSystem;
            break;
        case iTermAIPromptClaudeCodeAgents:
            key = kPreferenceKeyAIPromptClaudeCodeAgents;
            break;
        case iTermAIPromptClaudeCodeBrowser:
            required = iTermAIPromptClaudeCodeBrowserCommandPlaceholder;
            explanation = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptClaudeCodeBrowserExplanation", nil, [NSBundle mainBundle], @"It is replaced with the command that shows a page in the workgroup’s browser. Without it, Claude Code isn’t told how to show pages.", @"Explanation of the {{browserCommand}} placeholder in the Claude Code Browser Instructions prompt editor");
            key = kPreferenceKeyAIPromptClaudeCodeBrowser;
            break;
        case iTermAIPromptChatIcon:
            required = iTermAIPromptRequiredVariable(iTermAIPromptVariableSubject);
            explanation = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptChatIconExplanation", nil, [NSBundle mainBundle], @"The chat’s title will replace it when speaking to the AI.", @"Explanation of the ai.subject variable in the chat-icon prompt editor");
            key = kPreferenceKeyAIPromptChatIcon;
            break;
    }
    if (requiredSubstring) {
        *requiredSubstring = required;
    }
    if (substringExplanation) {
        *substringExplanation = explanation;
    }
    return key;
}

- (NSString *)keyForCurrentlySelectedAIPrompt {
    return [self keyForCurrentlySelectedAIPromptGetting:NULL substringExplanation:NULL];
}

- (BOOL)canCustomizeAPI {
    // Only allow customization for non-default settings.
    if ([self valueOfKeyEqualsDefaultValue:kPreferenceKeyAITermURL]) {
        return NO;
    }
    if ([[self stringForKey:kPreferenceKeyAITermURL] length] == 0) {
        return NO;
    }
    return YES;
}

- (NSArray<NSNumber *> *)defaultAIModelProviderVendors {
    // Ollama is a first-class vendor: selecting it discovers the models installed
    // on the local server (localhost:11434) with their capabilities, rather than
    // resolving a static catalog model. A non-local Ollama server is still
    // configured as a manual dynamic entry.
    return @[
        @(iTermAIVendorOpenAI),
        @(iTermAIVendorAnthropic),
        @(iTermAIVendorGemini),
        @(iTermAIVendorDeepSeek),
        @(iTermAIVendorXAI),
        @(iTermAIVendorLlama)
    ];
}

- (NSString *)defaultAIModelIdentifierForProvider:(iTermAIVendor)provider {
    return [NSString stringWithFormat:@"%@%lu",
            kAIDefaultModelProviderPrefix,
            (unsigned long)provider];
}

- (NSString *)defaultAIModelIdentifierForManualModelName:(NSString *)name {
    return [NSString stringWithFormat:@"%@%@", kAIDefaultModelManualPrefix, name ?: @""];
}

- (NSString *)manualModelNameFromDefaultAIModelIdentifier:(NSString *)identifier {
    if (![identifier hasPrefix:kAIDefaultModelManualPrefix]) {
        return nil;
    }
    return [identifier substringFromIndex:kAIDefaultModelManualPrefix.length];
}

- (NSNumber *)providerFromDefaultAIModelIdentifier:(NSString *)identifier {
    if (![identifier hasPrefix:kAIDefaultModelProviderPrefix]) {
        return nil;
    }
    NSString *raw = [identifier substringFromIndex:kAIDefaultModelProviderPrefix.length];
    return @((NSUInteger)raw.integerValue);
}

- (NSString *)currentDefaultManualModelName {
    if ([self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        return nil;
    }
    return [self stringForKey:kPreferenceKeyAIModel];
}

- (NSString *)currentEconomyModelName {
    NSString *name = [self stringForKey:kPreferenceKeyAIEconomyModelName];
    return name.length > 0 ? name : nil;
}

- (void)setCurrentEconomyModelName:(NSString *)name {
    [self setString:name ?: @"" forKey:kPreferenceKeyAIEconomyModelName];
}

- (NSDictionary *)manualAIModelConfigurationNamed:(NSString *)name
                                inConfigurations:(NSArray<NSDictionary *> *)configurations {
    if (name.length == 0) {
        return nil;
    }
    for (NSDictionary *configuration in configurations) {
        NSString *configuredName = configuration[kAIManualModelNameKey];
        if ([configuredName isKindOfClass:NSString.class] &&
            [configuredName isEqualToString:name]) {
            return configuration;
        }
    }
    return nil;
}

- (iTermAIVendor)providerForManualAIModelConfiguration:(NSDictionary *)configuration {
    const iTermAIAPI api = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                          integerForKey:kAIManualModelAPIKey
                                                               fallback:iTermAIAPIChatCompletions];
    // Route through the same resolver LLMMetadata uses at request time so the
    // Settings label never disagrees with how the model is actually classified.
    NSString *modelName = configuration[kAIManualModelNameKey] ?: @"";
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    return [iTermLLMMetadata vendorForManualModelWithAPI:api url:url modelName:modelName];
}

- (void)setupDefaultAIModelSelector {
    // The popup's placement/size, the adjacent label text, and whether the
    // "use recommended model" checkbox is shown all live in the XIB. Here we
    // only wire behavior (action + dynamic menu contents).
    _aiVendor.target = self;
    _aiVendor.action = @selector(defaultAIModelPopupDidChange:);

    _ollamaRegularModelPopup.target = self;
    _ollamaRegularModelPopup.action = @selector(ollamaRegularModelChanged:);
    _ollamaBudgetModelPopup.target = self;
    _ollamaBudgetModelPopup.action = @selector(ollamaBudgetModelChanged:);
    // Repopulate the Regular/Budget popups when a background /api/tags refresh
    // brings in new models (matches ChatToolbar's observer). Reference the exported
    // OllamaModelCache constant rather than a raw literal so the poster and this
    // observer can't silently drift if the name is ever changed.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(ollamaModelCacheDidChange:)
                                                 name:iTermOllamaModelCache.iTermOllamaModelCacheDidChangeNotification
                                               object:nil];

    [self addViewToSearchIndex:_aiVendor
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DefaultModelForNewChats", nil, [NSBundle mainBundle], @"Default model for new AI chats", @"Search index display name for the default AI model setting")
                       phrases:@[ @"AI default provider",
                                   @"AI manual model default" ]
                           key:kPreferenceKeyAIModel];
    [self reloadDefaultAIModelPopup];
}

// The built-in Ollama vendor discovers its models from the local server, so when
// it is the default we offer explicit Regular/Budget model pickers in place of
// the "runs on-device; no API key" hint (they occupy the same space in the XIB).
// For any other default the pickers are hidden and the normal hint shows.
- (void)updateLocalModelSettingsUI {
    const BOOL ollama = [self selectedDefaultIsOllamaVendor];
    _localModelSettingsView.hidden = !ollama;
    if (ollama) {
        // The pickers take over the space, so suppress the API-key hint that
        // updateAIAPIKeyHint would otherwise show for a keyless vendor.
        _mainAIAPIKeyHint.hidden = YES;
        [self populateOllamaModelPopups];
    }
}

// YES only when the recommended (built-in) Ollama VENDOR is the default: that is
// the sole case the Regular/Budget pickers apply to (they set the Ollama vendor's
// per-tier model prefs). A manual model - even one that routes to Ollama - has
// useRecommended=NO, so the pickers are hidden and the normal API-key hint shows.
// Read from the committed prefs, not the popup's selected item, so a stale/pending
// selection can't leave the pickers visible over a manual default.
- (BOOL)selectedDefaultIsOllamaVendor {
    return [self boolForKey:kPreferenceKeyUseRecommendedAIModel] &&
        (iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor] == iTermAIVendorLlama;
}

- (void)populateOllamaModelPopups {
    NSArray<NSString *> *names = [iTermLLMMetadata discoveredOllamaModelNames];
    [_ollamaRegularModelPopup removeAllItems];
    [_ollamaBudgetModelPopup removeAllItems];
    if (names.count == 0) {
        // Discovery pending or the server is unreachable. Show a disabled hint so
        // the space isn't empty; the observer repopulates when a refresh lands.
        NSString *noModelsHint = NSLocalizedStringWithDefaultValue(@"AISettings.OllamaNoModelsFound", nil, [NSBundle mainBundle], @"No models found (is Ollama running?)", @"Disabled popup item shown when no Ollama models have been discovered for the Regular/Budget pickers");
        [_ollamaRegularModelPopup addItemWithTitle:noModelsHint];
        [_ollamaBudgetModelPopup addItemWithTitle:noModelsHint];
        _ollamaRegularModelPopup.enabled = NO;
        _ollamaBudgetModelPopup.enabled = NO;
        return;
    }
    _ollamaRegularModelPopup.enabled = YES;
    _ollamaBudgetModelPopup.enabled = YES;
    [_ollamaRegularModelPopup addItemsWithTitles:names];
    // The budget model is optional: default it to the regular model.
    [_ollamaBudgetModelPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AISettings.OllamaSameAsRegular", nil, [NSBundle mainBundle], @"Same as regular model", @"Budget-model popup choice meaning reuse the regular model")];
    [_ollamaBudgetModelPopup addItemsWithTitles:names];

    NSString *regular = [self stringForKey:kPreferenceKeyAIOllamaRegularModel];
    if (regular.length > 0 && [names containsObject:regular]) {
        [_ollamaRegularModelPopup selectItemWithTitle:regular];
    } else {
        // Mirror the resolver's fallback: lexicographically first (names is sorted).
        [_ollamaRegularModelPopup selectItemAtIndex:0];
    }
    NSString *budget = [self stringForKey:kPreferenceKeyAIOllamaEconomyModel];
    if (budget.length > 0 && [names containsObject:budget]) {
        [_ollamaBudgetModelPopup selectItemWithTitle:budget];
    } else {
        [_ollamaBudgetModelPopup selectItemAtIndex:0];  // "Same as regular model"
    }
}

- (void)ollamaRegularModelChanged:(id)sender {
    [self setString:_ollamaRegularModelPopup.selectedItem.title
             forKey:kPreferenceKeyAIOllamaRegularModel];
}

- (void)ollamaBudgetModelChanged:(id)sender {
    // Index 0 is "Same as regular model", stored as an empty pref (nil economy).
    if (_ollamaBudgetModelPopup.indexOfSelectedItem <= 0) {
        [self setString:@"" forKey:kPreferenceKeyAIOllamaEconomyModel];
    } else {
        [self setString:_ollamaBudgetModelPopup.selectedItem.title
                 forKey:kPreferenceKeyAIOllamaEconomyModel];
    }
}

- (void)ollamaModelCacheDidChange:(NSNotification *)notification {
    // Discovered models from any server feed the manual section of the default
    // popup (dynamic entries are expanded to their tags), so rebuild it whenever a
    // list changes.
    [self reloadDefaultAIModelPopup];
    // The Regular/Budget pickers below are localhost-only.
    if ([notification.object isKindOfClass:[NSString class]] &&
        ![notification.object isEqual:[iTermLLMMetadata defaultOllamaEndpoint]]) {
        return;
    }
    if ([self selectedDefaultIsOllamaVendor]) {
        [self populateOllamaModelPopups];
    }
}

- (void)selectPopUpButton:(NSPopUpButton *)button representedObject:(NSString *)representedObject {
    for (NSMenuItem *item in button.itemArray) {
        if ([item.representedObject isEqual:representedObject]) {
            [button selectItem:item];
            return;
        }
    }
}

- (void)reloadDefaultAIModelPopup {
    if (!_aiVendor) {
        return;
    }

    NSString *selectedIdentifier = nil;
    if ([self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        selectedIdentifier =
            [self defaultAIModelIdentifierForProvider:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
    } else {
        selectedIdentifier =
            [self defaultAIModelIdentifierForManualModelName:[self stringForKey:kPreferenceKeyAIModel]];
    }

    [_aiVendor removeAllItems];
    for (NSNumber *number in [self defaultAIModelProviderVendors]) {
        iTermAIVendor provider = (iTermAIVendor)number.unsignedIntegerValue;
        [_aiVendor addItemWithTitle:[self aiAPIKeyProviderNameForVendor:provider]];
        _aiVendor.lastItem.representedObject = [self defaultAIModelIdentifierForProvider:provider];
    }

    // Every manual model appears beneath a separator. A dynamic (auto-discover)
    // Ollama entry is expanded to its discovered tag(s) here, so those are listed
    // and selectable like any other manual model - no special-casing, now that
    // Ollama is a first-class vendor. Each name is exactly what resolves at request
    // time, so selecting one always maps back to a real model.
    NSArray<iTermAIModel *> *manualModels = [iTermLLMMetadata settingsManualModels];
    if (manualModels.count > 0) {
        [_aiVendor.menu addItem:[NSMenuItem separatorItem]];
        for (iTermAIModel *model in manualModels) {
            const iTermAIVendor vendor = [iTermLLMMetadata vendorForManualModelWithAPI:model.api
                                                                                   url:model.url
                                                                             modelName:model.name];
            [_aiVendor addItemWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DefaultModelManualTitle", nil, [NSBundle mainBundle], @"Manual: %1$@ — %2$@", @"Menu title for a manual AI model; first %@ is the model name, second is the provider"),
                                         model.name, [self aiAPIKeyProviderNameForVendor:vendor]]];
            _aiVendor.lastItem.representedObject = [self defaultAIModelIdentifierForManualModelName:model.name];
        }
    }

    [self selectPopUpButton:_aiVendor representedObject:selectedIdentifier];
    if (_aiVendor.selectedItem == nil && _aiVendor.numberOfItems > 0) {
        // The persisted default doesn't match any item right now. This is USUALLY
        // transient: a background /api/tags refresh momentarily reported zero models
        // (Ollama restart), or a dynamic tag's collision-disambiguated display name
        // changed, so the persisted whole-server/dynamic Ollama default has no menu
        // item this instant. We must NOT commit a replacement here: this method runs
        // on every cache-change notification, and persisting index 0 (OpenAI) would
        // silently reroute new chats from local Ollama to a paid cloud vendor with no
        // user action (violates "don't change defaults silently"). Show index 0
        // WITHOUT writing prefs; when discovery repopulates, the next rebuild
        // re-selects the still-persisted default. A genuine deletion is handled where
        // the user deletes the model, not here.
        [_aiVendor selectItemAtIndex:0];
    }
    [self updateAIAPIKeyHint];
}

- (void)updateAIAfterDefaultModelChange {
    [self aiModelDidChange];
    [self reloadDefaultAIModelPopup];
    [self updateAIEnabled];
}

- (void)selectProviderAsDefaultForNewChats:(iTermAIVendor)provider {
    [self setBool:YES forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setObject:@(provider) forKey:kPreferenceKeyAIVendor];
    [self updateAIModelFromVendor];
    [self updateAIAfterDefaultModelChange];
}

// The resolved manual model with this (possibly disambiguated) name, or nil. Used
// to apply a dynamic-expanded discovered tag as the default, since its name is not
// a config label and so isn't found by manualAIModelConfigurationNamed:.
- (iTermAIModel *)settingsManualModelNamed:(NSString *)name {
    if (name.length == 0) {
        return nil;
    }
    for (iTermAIModel *model in [iTermLLMMetadata settingsManualModels]) {
        if ([model.name isEqualToString:name]) {
            return model;
        }
    }
    return nil;
}

// Make a resolved manual model the default for new chats. The request path uses
// the resolved model (LLMMetadata.model()) keyed on kPreferenceKeyAIModel, so the
// name is what matters; the transport prefs are set from the model to keep the
// hint/legacy path consistent.
- (void)selectManualModelAsDefaultForNewChats:(iTermAIModel *)model {
    if (!model) {
        return;
    }
    NSString *name = model.name;
    if ([name isEqualToString:[self currentEconomyModelName]]) {
        [self setCurrentEconomyModelName:nil];
    }
    [self setBool:NO forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setString:name forKey:kPreferenceKeyAIModel];
    [self setString:model.url ?: @"" forKey:kPreferenceKeyAITermURL];
    [self setObject:@(model.api) forKey:kPreferenceKeyAITermAPI];
    [self setInteger:model.contextWindowTokens forKey:kPreferenceKeyAITokenLimit];
    [self setInteger:model.maxResponseTokens forKey:kPreferenceKeyAIResponseTokenLimit];
    [self setBool:model.hostedCodeInterpreterFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
    [self setBool:model.hostedFileSearchFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedFileSearch];
    [self setBool:model.hostedWebSearchFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedWebSearch];
    [self setBool:model.functionCallingFeatureEnabled forKey:kPreferenceKeyAIFeatureFunctionCalling];
    [self setBool:model.streamingFeatureEnabled forKey:kPreferenceKeyAIFeatureStreamingResponses];
    [self setInteger:model.vectorStoreConfig forKey:kPreferenceKeyAIVectorStore];
    _lastModel = name;
    [self updateAIAfterDefaultModelChange];
}

- (void)selectManualConfigurationAsDefaultForNewChats:(NSDictionary *)configuration {
    if (!configuration) {
        return;
    }
    // A dynamic (auto-discover) entry has no single model name, so it can't be a
    // default: its label would be stored as an unresolvable model name. Defense in
    // depth behind the panel's disabled "Toggle Default". (The default-model popup
    // lists the EXPANDED discovered models and applies them via
    // selectManualModelAsDefaultForNewChats: instead.)
    if ([configuration[kAIManualModelDynamicModelsKey] boolValue]) {
        return;
    }
    // A model cannot be both the default and the economy model. If the model
    // becoming the default is the current economy model, drop the economy
    // designation so the invariant holds however the default was chosen (panel
    // toggle or the default-model popup).
    NSString *name = configuration[kAIManualModelNameKey];
    if ([name isKindOfClass:NSString.class] &&
        [name isEqualToString:[self currentEconomyModelName]]) {
        [self setCurrentEconomyModelName:nil];
    }
    [self setBool:NO forKey:kPreferenceKeyUseRecommendedAIModel];
    [self applyManualAIModelConfigurationToDefaults:configuration];
    [self updateAIAfterDefaultModelChange];
}

- (IBAction)updateAIModels:(id)sender {
    _updateAIModelsNowButton.enabled = NO;
    __weak __typeof(self) weakSelf = self;
    [[iTermAIModelCatalogUpdater instance] checkNowWithCompletion:^(AIModelCatalogUpdateOutcome outcome) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        // Recompute enabled state (this re-enables the button unless AI was
        // turned off while the check was running).
        [strongSelf updateAIEnabled];
        [strongSelf presentAIModelUpdateOutcome:outcome];
    }];
}

- (void)presentAIModelUpdateOutcome:(AIModelCatalogUpdateOutcome)outcome {
    NSString *title;
    switch (outcome) {
        case AIModelCatalogUpdateOutcomeUpdated:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateDownloaded", nil, [NSBundle mainBundle], @"A newer AI model list was downloaded. It will take effect the next time you launch iTerm2.", @"Alert shown after a newer AI model list was downloaded");
            break;
        case AIModelCatalogUpdateOutcomeUpToDate:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateUpToDate", nil, [NSBundle mainBundle], @"Your AI model list is already up to date.", @"Alert shown when the AI model list is already current");
            break;
        case AIModelCatalogUpdateOutcomeFailed:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateFailed", nil, [NSBundle mainBundle], @"Couldn’t check for AI model updates. Please try again later.", @"Alert shown when checking for AI model updates fails");
            break;
        case AIModelCatalogUpdateOutcomeDisabled:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateDisabled", nil, [NSBundle mainBundle], @"AI model updates are turned off in Advanced Settings (the update URL is empty).", @"Alert shown when AI model updates are disabled");
            break;
        case AIModelCatalogUpdateOutcomeNotEnabled:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateNotEnabled", nil, [NSBundle mainBundle], @"Turn on AI features before checking for model updates.", @"Alert shown when AI is not enabled but the user checks for model updates");
            break;
        case AIModelCatalogUpdateOutcomeBusy:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateBusy", nil, [NSBundle mainBundle], @"A check for AI model updates is already in progress.", @"Alert shown when an AI model update check is already running");
            break;
        case AIModelCatalogUpdateOutcomeDeclined:
            // The user just dismissed or declined the consent modal; a second
            // alert would be redundant.
            return;
    }
    [iTermWarning showWarningWithTitle:title
                               actions:@[ iTermLocalizedOK() ]
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                                window:self.view.window];
}

// Probe the local Ollama server with a blocking sheet: an indeterminate spinner
// while /api/tags is fetched (which also seeds the model cache), then dismiss on
// success or surface an error if the server can't be reached. A Cancel button
// lets the user bail out of a hung server. Interactive-only (see the caller).
//
// priorDefault is the default-model selection in effect BEFORE the caller switched
// to the Ollama vendor. If the probe fails or the user cancels, it is restored so
// the default is never left on an Ollama vendor whose models never loaded (which
// would resolve new chats to the "discovering models…" placeholder).
- (void)probeOllamaServerWithBlockingUIRestoringDefault:(NSDictionary *)priorDefault {
    NSWindow *window = self.view.window;
    if (!window) {
        // No window to host the sheet: we can't probe or report, so don't leave the
        // default switched to an unverified Ollama vendor.
        [self restoreDefaultAIModelSnapshot:priorDefault];
        return;
    }
    NSString *endpoint = [iTermLLMMetadata defaultOllamaEndpoint];

    NSAlert *probe = [[NSAlert alloc] init];
    probe.messageText = NSLocalizedStringWithDefaultValue(@"AISettings.ContactingOllamaTitle", nil, [NSBundle mainBundle], @"Contacting Ollama…", @"Progress alert title while contacting the local Ollama server");
    probe.informativeText = NSLocalizedStringWithDefaultValue(@"AISettings.ContactingOllamaBody", nil, [NSBundle mainBundle], @"Fetching the models installed on your local Ollama server.", @"Progress alert body while contacting the local Ollama server");
    NSProgressIndicator *spinner =
        [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 320, 20)];
    spinner.style = NSProgressIndicatorStyleBar;
    spinner.indeterminate = YES;
    [spinner startAnimation:nil];
    probe.accessoryView = spinner;
    [probe addButtonWithTitle:NSLocalizedStringWithDefaultValue(@"General.Cancel", nil, [NSBundle mainBundle], @"Cancel", @"Cancel button")];

    // resultFailed is filled in by the fetch completion before it ends the sheet
    // with NSModalResponseContinue; a Cancel click ends it with a different code.
    __block BOOL resultFailed = NO;
    __weak __typeof(self) weakSelf = self;
    [probe beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (response != NSModalResponseContinue) {
            // User cancelled the probe: roll back to the prior default rather than
            // stranding it on an Ollama vendor whose models never loaded.
            [strongSelf restoreDefaultAIModelSnapshot:priorDefault];
            return;
        }
        if (!resultFailed) {
            return;  // success: the populated model picker is the feedback
        }
        if (!strongSelf) {
            return;
        }
        // Probe failed (server down/unreachable): roll back and tell the user.
        [strongSelf restoreDefaultAIModelSnapshot:priorDefault];
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AISettings.CouldNotReachOllamaTitle", nil, [NSBundle mainBundle], @"Could Not Reach Ollama", @"Alert title shown when the local Ollama server can't be reached"),
                                         [NSString stringWithFormat:
                                             NSLocalizedStringWithDefaultValue(@"AISettings.CouldNotReachOllamaBody", nil, [NSBundle mainBundle], @"Could not reach the Ollama server at %@. Make sure Ollama is running, then try again.", @"Alert body shown when the local Ollama server can't be reached; %@ is the server endpoint URL"),
                                             endpoint],
                                         strongSelf.view.window);
    }];

    [iTermOllamaModelCache.shared refreshEndpoint:endpoint
                                          headers:@[]
                                            force:YES
                                       completion:^(NSInteger count, BOOL failed) {
        resultFailed = failed;
        [window endSheet:probe.window returnCode:NSModalResponseContinue];
    }];
}

- (IBAction)defaultAIModelPopupDidChange:(id)sender {
    // Snapshot the current default BEFORE committing, so an Ollama probe that fails
    // or is cancelled below can roll back instead of stranding the default on a
    // vendor whose models never loaded.
    NSDictionary *priorDefault = [self currentDefaultAIModelSnapshot];
    NSNumber *committedVendor = [self commitSelectedDefaultAIModel];
    // Interactively picking the Ollama vendor probes the local server now with a
    // blocking sheet, so the user gets immediate feedback and a slow/hung server is
    // obvious. Only here in the popup action, never for a programmatic pref change
    // or a prefs load (those also commit the default but do not run this).
    if (committedVendor && (iTermAIVendor)committedVendor.unsignedIntegerValue == iTermAIVendorLlama) {
        [self probeOllamaServerWithBlockingUIRestoringDefault:priorDefault];
    }
}

// Applies the currently-selected default-model popup item to the prefs. Returns the
// committed provider vendor (boxed) when a built-in vendor was selected, or nil for
// a manual model / no match. Factored out of the IBAction so the popup-rebuild
// fallback can re-commit its own selection without re-running the interactive probe.
- (NSNumber *)commitSelectedDefaultAIModel {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    NSNumber *providerNumber = [self providerFromDefaultAIModelIdentifier:identifier];
    if (providerNumber) {
        [self selectProviderAsDefaultForNewChats:(iTermAIVendor)providerNumber.unsignedIntegerValue];
        return providerNumber;
    }

    // The popup's manual items are the RESOLVED models, so apply by model. This
    // must come before the config-by-name lookup: a dynamic entry whose discovered
    // tag collides (so its display name is qualified with the server) can equal a
    // dynamic config's URL-scoped label, and selectManualConfigurationAsDefaultForNewChats:
    // silently no-ops for a dynamic config - which would leave the recommended
    // Ollama vendor as the default (and its Regular/Budget pickers visible).
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        [self selectManualModelAsDefaultForNewChats:model];
        return nil;
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                            inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        [self selectManualConfigurationAsDefaultForNewChats:configuration];
        return nil;
    }

    [self reloadDefaultAIModelPopup];
    return nil;
}

// The persisted default-model selection (vendor tier + manual model name), captured
// so a failed/cancelled Ollama probe can restore exactly what was in effect.
- (NSDictionary *)currentDefaultAIModelSnapshot {
    return @{ @"useRecommended": @([self boolForKey:kPreferenceKeyUseRecommendedAIModel]),
              @"vendor": @([self unsignedIntegerForKey:kPreferenceKeyAIVendor]),
              @"model": [self stringForKey:kPreferenceKeyAIModel] ?: @"" };
}

- (void)restoreDefaultAIModelSnapshot:(NSDictionary *)snapshot {
    [self setBool:[snapshot[@"useRecommended"] boolValue] forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setObject:snapshot[@"vendor"] forKey:kPreferenceKeyAIVendor];
    [self setObject:snapshot[@"model"] forKey:kPreferenceKeyAIModel];
    [self updateAIAfterDefaultModelChange];
}

- (void)updateCoarseAIModelSettingsEnabled {
    const BOOL allowed = _pluginOK && [iTermAITermGatekeeper allowed];
    // The button title lives in the XIB; here we only toggle enabled state.
    _manualAIConfiguration.enabled = allowed;
    _aiVendor.enabled = allowed;
    [self reloadDefaultAIModelPopup];
}

- (void)updateAIModelFromVendor {
    iTermAIModel *model = [iTermAIModel modelFromSettings];
    // Never persist the transient Ollama "discovering models…" placeholder into
    // the model pref: it is a UI stand-in for the window before /api/tags lands,
    // not a real model name, and leaking it here would surface it later (e.g. as
    // the prefilled name when adding a new manual model).
    if (model && ![model.name isEqualToString:iTermLLMMetadata.pendingOllamaModelName]) {
        [self setString:model.name forKey:kPreferenceKeyAIModel];
    }
}

- (void)aiModelDidChange {
    NSString *model = [self stringForKey:kPreferenceKeyAIModel];
    // Ignore it if it doesn't change because this is called when the view is closed.
    if (!model || [model isEqualToString:_lastModel]) {
        return;
    }
    _lastModel = [self stringForKey:kPreferenceKeyAIModel];

    const iTermAIAPI api = [AIMetadata.instance apiForModel:model
                                                   fallback:[self unsignedIntegerForKey:kPreferenceKeyAITermAPI]];
    [self setObject:@(api) forKey:kPreferenceKeyAITermAPI];

    NSNumber *tokens = [AIMetadata.instance contextWindowTokensForModelName:model];
    if (tokens) {
        [self setObject:tokens forKey:kPreferenceKeyAITokenLimit];
    }
    NSNumber *responseTokens = [AIMetadata.instance responseTokenLimitForModelName:model];
    if (responseTokens) {
        [self setObject:responseTokens forKey:kPreferenceKeyAIResponseTokenLimit];
    }
    NSString *url = [AIMetadata.instance urlForModelName:model];
    if (url) {
        [self setObject:url forKey:kPreferenceKeyAITermURL];
    }
    if ([AIMetadata.instance modelHasDefaults:model]) {
        [self setBool:[AIMetadata.instance modelSupportsHostedCodeInterpreter:model]
               forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
        [self setBool:[AIMetadata.instance modelSupportsHostedFileSearch:model]
               forKey:kPreferenceKeyAIFeatureHostedFileSearch];
        [self setBool:[AIMetadata.instance modelSupportsHostedWebSearch:model]
               forKey:kPreferenceKeyAIFeatureHostedWebSearch];
        [self setBool:[AIMetadata.instance modelSupportsFunctionCalling:model]
               forKey:kPreferenceKeyAIFeatureFunctionCalling];
        [self setBool:[AIMetadata.instance modelSupportsStreamingResponses:model]
               forKey:kPreferenceKeyAIFeatureStreamingResponses];
        [self setInteger:[AIMetadata.instance vectorStoreForModel:model]
                  forKey:kPreferenceKeyAIVectorStore];
    }
}

- (void)validatePlugin {
    DLog(@"validatePlugin");
    _pluginStatus.stringValue = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CheckingPluginStatus", nil, [NSBundle mainBundle], @"Checking plugin status…", @"Status shown while the AI plugin is being validated");
    __weak __typeof(self) weakSelf = self;
    [iTermAITermGatekeeper validatePlugin:^(NSString * _Nullable problem) {
        [weakSelf setPluginProblem:problem];
    }];
}

- (void)setPluginProblem:(NSString *)problem {
    DLog(@"problem=%@", problem);
    if (problem) {
        _pluginStatus.stringValue = problem;
        _installPluginButton.title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstallEllipsis", nil, [NSBundle mainBundle], @"Install…", @"Title of button that installs the AI plugin");
        _installPluginButton.action = @selector(installPlugin:);
        [_installPluginButton sizeToFit];
        _installPluginButton.enabled = [iTermAdvancedSettingsModel generativeAIAllowed];
        _pluginOK = NO;
        __weak __typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf validatePlugin];
        });
    } else {
        _pluginStatus.stringValue = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PluginInstalledWorking", nil, [NSBundle mainBundle], @"Plugin installed and working ✅", @"Status shown when the AI plugin is installed and working");
        _installPluginButton.title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.RevealInFinder", nil, [NSBundle mainBundle], @"Reveal in Finder", @"Title of button that reveals the plugin in Finder");
        [_installPluginButton sizeToFit];
        _installPluginButton.action = @selector(revealPlugin:);
        _installPluginButton.enabled = YES;
        _pluginOK = YES;
    }
    [self updateAIEnabled];
}

- (NSArray<NSNumber *> *)aiAPIKeyProviderVendors {
    return @[
        @(iTermAIVendorOpenAI),
        @(iTermAIVendorAnthropic),
        @(iTermAIVendorGemini),
        @(iTermAIVendorDeepSeek),
        @(iTermAIVendorXAI)
    ];
}

- (NSString *)aiAPIKeyProviderNameForVendor:(iTermAIVendor)vendor {
    return iTermAIVendorProviderName(vendor);
}

- (void)updateAIEnabled {
    _enableAI.enabled = _pluginOK;

    const BOOL allowed = _pluginOK && [iTermAITermGatekeeper allowed];
    _openAIAPIKey.enabled = allowed;
    [self updateAIPromptEditable];
    _enableAI.enabled = [iTermAdvancedSettingsModel generativeAIAllowed];
    _aiSafetyCheck.enabled = allowed;
    _automaticallyUpdateAIModels.enabled = allowed;
    _updateAIModelsNowButton.enabled = allowed;

    [self updateCoarseAIModelSettingsEnabled];
}

// The API key that authorizes the default model is not obvious: it is the stored
// key for the model's vendor, and for a manual model that vendor is inferred from
// its API, URL, and name (see issue 12975). Spell it out under the model popup for
// every selection: which vendor's key authorizes it, and whether that key is set.
// The one exception is the Ollama vendor, which uses this space for its discovered
// Regular/Budget model pickers instead. (The manual model editor has its own hint.)
- (void)updateAIAPIKeyHint {
    if (!_mainAIAPIKeyHint) {
        return;
    }
    // Show/hide the Ollama Regular/Budget pickers (which overlap the hint) and, for
    // the Ollama vendor, suppress the hint below. Must run before the early return.
    [self updateLocalModelSettingsUI];
    // The Ollama vendor uses this space for the Regular/Budget model pickers, so
    // updateLocalModelSettingsUI already hid the hint; leave it hidden.
    if ([self selectedDefaultIsOllamaVendor]) {
        return;
    }
    // For every other selection (a built-in vendor OR a manual model) spell out
    // which key authorizes it, and whether that key is set, so the situation is
    // clear before starting a chat.
    const iTermAIVendor inferredVendor = [self vendorForSelectedDefaultAIModel];
    _mainAIAPIKeyHint.hidden = NO;
    // A manual model pointed at a local endpoint never receives the vendor
    // key, whatever vendor it classifies as, so this must not promise one.
    // Uses the same policy the request path and the model editor's own hint
    // use, so the two hints cannot contradict each other (issue 13021).
    NSString *modelURL = nil;
    iTermAIAPI modelAPI = iTermAIAPIChatCompletions;
    const BOOL isManual = [self selectedDefaultAIModelEndpoint:&modelURL api:&modelAPI];
    const BOOL withheld = isManual && [AITermControllerObjC modelWithholdsAPIKeyForLocalEndpointURL:modelURL
                                                                                               api:modelAPI];
    // Automatic also sends nothing to a host that isn't the vendor's own.
    const BOOL withheldFromHost = isManual && [AITermControllerObjC automaticWithholdsAPIKeyFromUnrecognizedHostURL:modelURL
                                                                                                             api:modelAPI
                                                                                                       keyVendor:inferredVendor];
    // A manual model may name its key explicitly (issue 13105).
    NSDictionary *configuration = nil;
    if (isManual) {
        NSString *identifier = _aiVendor.selectedItem.representedObject;
        configuration = [self manualAIModelConfigurationNamed:[self manualModelNameFromDefaultAIModelIdentifier:identifier]
                                             inConfigurations:[self mutableManualAIModelConfigurations]];
    }
    id storedCredential = configuration ? [iTermLLMMetadata effectiveCredentialStoredValueForConfiguration:configuration] : nil;
    const iTermAICredentialKind kind = [iTermAIModelCredential kindForStoredValue:storedCredential];
    // Whether the key is set comes from the in-memory cache ONLY. This runs every
    // time the pane renders or the model list refreshes, so reading the keychain
    // here made opening Settings prompt for keychain access, repeatedly. Until
    // the user forces a read (the Manage AI API Keys sheet, a chat) the presence
    // is unknown and the hint names the key without claiming it is missing.
    iTermAIKeyPresence presence = iTermAIKeyPresencePresent;
    iTermAIVendor vendor = inferredVendor;
    switch (kind) {
        case iTermAICredentialKindModelKey: {
            NSString *configurationID = configuration[kAIManualModelIDKey];
            if ([configurationID isKindOfClass:NSString.class]) {
                presence = [AITermControllerObjC cachedModelAPIKeyPresenceForConfigurationID:configurationID];
            } else {
                presence = iTermAIKeyPresenceAbsent;
            }
            break;
        }
        case iTermAICredentialKindVendorKey:
            vendor = [iTermAIModelCredential vendorForStoredValue:storedCredential];
            presence = [AITermControllerObjC cachedAPIKeyPresenceForVendor:vendor];
            break;
        case iTermAICredentialKindAutomatic:
            if (!withheld && !withheldFromHost) {
                presence = [AITermControllerObjC cachedAPIKeyPresenceForVendor:vendor];
            }
            break;
        case iTermAICredentialKindNone:
            break;
    }
    const BOOL reportMissingKey = (presence != iTermAIKeyPresenceUnknown);
    const BOOL keyIsSet = (presence == iTermAIKeyPresencePresent);
    _mainAIAPIKeyHint.stringValue = iTermAIKeyHint(kind, vendor, withheld, withheldFromHost, reportMissingKey, keyIsSet);
    // This label has room for two wrapped lines in the xib, which every
    // shipped translation fits (QA finding F-140). Should a future one need
    // more, truncate the second line visibly rather than clipping mid-glyph,
    // and keep the whole sentence reachable on hover.
    _mainAIAPIKeyHint.usesSingleLineMode = NO;
    _mainAIAPIKeyHint.lineBreakMode = NSLineBreakByWordWrapping;
    _mainAIAPIKeyHint.cell.truncatesLastVisibleLine = YES;
    _mainAIAPIKeyHint.maximumNumberOfLines = 2;
    _mainAIAPIKeyHint.toolTip = _mainAIAPIKeyHint.stringValue;
}

// The vendor whose stored key authorizes the model currently selected in the
// default-model popup. Mirrors the routing in defaultAIModelPopupDidChange: so
// the hint agrees with what actually gets used.
- (iTermAIVendor)vendorForSelectedDefaultAIModel {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    NSNumber *providerNumber = [self providerFromDefaultAIModelIdentifier:identifier];
    if (providerNumber) {
        return (iTermAIVendor)providerNumber.unsignedIntegerValue;
    }
    // Model-first, matching defaultAIModelPopupDidChange:'s routing.
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        return [iTermLLMMetadata vendorForManualModelWithAPI:model.api url:model.url modelName:model.name];
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                             inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        return [self providerForManualAIModelConfiguration:configuration];
    }
    return (iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor];
}

// The endpoint of the model currently selected in the default-model popup, when
// that model is a manual entry. Only manual models carry a URL the user chose,
// so only they can be local; a built-in vendor model always uses
// that vendor's own https endpoint and never changes the key policy, so it
// returns NO. Mirrors the lookup order in vendorForSelectedDefaultAIModel.
- (BOOL)selectedDefaultAIModelEndpoint:(out NSString **)urlOut
                                   api:(out iTermAIAPI *)apiOut {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    if ([self providerFromDefaultAIModelIdentifier:identifier]) {
        return NO;
    }
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        *urlOut = model.url ?: @"";
        *apiOut = model.api;
        return YES;
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                             inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        *urlOut = configuration[kAIManualModelURLKey] ?: @"";
        *apiOut = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                 integerForKey:kAIManualModelAPIKey
                                                      fallback:iTermAIAPIChatCompletions];
        return YES;
    }
    return NO;
}

- (BOOL)modelSupportsModernAPI {
    NSURL *url = [NSURL URLWithString:[self stringForKey:kPreferenceKeyAITermURL]];
    return [iTermLLMMetadata hostIsOpenAIAPIForURL:url];
}

- (void)customScriptsFolderDidChange {
    _customScriptsFolderDidChange = YES;
}

- (void)postCustomScriptsFolderDidChangeNotificationIfNeeded {
    if (_customScriptsFolderDidChange) {
        _customScriptsFolderDidChange = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermScriptsFolderDidChange object:nil];
    }
}

- (void)windowWillClose {
    [self postCustomScriptsFolderDidChangeNotificationIfNeeded];
}

- (void)willDeselectTab {
    [self postCustomScriptsFolderDidChangeNotificationIfNeeded];
}

- (void)updateAIPromptWarning {
    NSString *requiredSubstring = nil;
    NSString *explanation = nil;
    NSString *key = [self keyForCurrentlySelectedAIPromptGetting:&requiredSubstring
                                            substringExplanation:&explanation];
    if (requiredSubstring && ![[self stringForKey:key] containsString:requiredSubstring]) {
        _aiPromptWarning.toolTip =
            [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptMustContain", nil, [NSBundle mainBundle], @"The prompt must contain the substring %1$@. %2$@", @"Tooltip warning that a prompt is missing a required substring; first %@ is the substring, such as \\(ai.prompt) or {{browserCommand}}, second is an explanation"),
             requiredSubstring, explanation];
        _aiPromptWarning.alphaValue = 1.0;
    } else {
        // Clear the tooltip as well as fading: alpha 0 doesn't remove
        // the view from hit-testing, so a stale tooltip would still
        // answer hover/click on the invisible warning.
        _aiPromptWarning.toolTip = nil;
        _aiPromptWarning.alphaValue = 0.0;
    }
}

- (NSString *)alwaysOpenLegend {
    if ([iTermScriptsMenuController autoLaunchFolderExists]) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenAutoLaunch", nil, [NSBundle mainBundle], @"The presence of auto-launch scripts disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    if ([[[iTermHotKeyController sharedInstance] profileHotKeys] count] > 0) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenHotkey", nil, [NSBundle mainBundle], @"The existence of hotkey windows disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    if ([[[iTermBuriedSessions sharedInstance] buriedSessions] count] > 0) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenBuried", nil, [NSBundle mainBundle], @"The existence of buried sessions disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    return nil;
}

- (void)updateAlwaysOpenLegend {
    NSString *legend = [self alwaysOpenLegend];
    if (!legend) {
        _alwaysOpenLegend.hidden = YES;
        return;
    }
    _alwaysOpenLegend.stringValue = legend;
    _alwaysOpenLegend.hidden = NO;
}

- (void)updateAPIEnabledState {
    _enableAPI.state = [self boolForKey:kPreferenceKeyEnableAPIServer];
    [_apiPermission selectItemWithTag:[iTermAPIHelper requireApplescriptAuth] ? 0 : 1];
    [self updateEnabledState];
}

- (BOOL)shouldEnableAlwaysOpenWindowAtStartup {
    if ([self boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
        return NO;
    }
    if ([self boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
        return NO;
    }
    return YES;
}

- (void)updateEnabledState {
    [super updateEnabledState];
    [_apiPermission selectItemWithTag:[iTermAPIHelper requireApplescriptAuth] ? 0 : 1];
    _evenIfThereAreNoWindows.enabled = [self boolForKey:kPreferenceKeyPromptOnQuit];
    const BOOL useSystemWindowRestoration = (![self boolForKey:kPreferenceKeyOpenArrangementAtStartup] &&
                                             ![self boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]);
    const BOOL systemRestorationEnabled = [[iTermUserDefaults userDefaults] boolForKey:@"NSQuitAlwaysKeepsWindows"];
    _warningButton.hidden = (!useSystemWindowRestoration || systemRestorationEnabled);
    _alwaysOpenWindowAtStartup.enabled = [self shouldEnableAlwaysOpenWindowAtStartup];
    _restoreWindowsToSameSpaces.enabled = systemRestorationEnabled && useSystemWindowRestoration;
}

- (void)updateAdvancedGPUEnabled {
    _advancedGPU.enabled = [self boolForKey:kPreferenceKeyUseMetal];
}

- (BOOL)enableAPISettingDidChange {
    const BOOL result = [self reallyEnableAPISettingDidChange];
    [self updateEnabledState];
    return result;
}

- (BOOL)reallyEnableAPISettingDidChange {
    const BOOL enabled = _enableAPI.state == NSControlStateValueOn;
    if (enabled) {
        // Prompt the user. If they agree, or have permanently agreed, set the user default to YES.
        if ([iTermAPIHelper confirmShouldStartServerAndUpdateUserDefaultsForced:YES]) {
            [iTermAPIHelper sharedInstance];
        } else {
            return NO;
            
        }
    } else {
        [iTermAPIHelper setEnabled:NO];
    }
    if (enabled && ![iTermAPIHelper isEnabled]) {
        _enableAPI.state = NSControlStateValueOff;
        return NO;
    }
    return YES;
}

// The slider shows how many sessions may process output at once. The preference stores 0 for
// automatic, which the checkbox controls; the slider then shows the automatic number, disabled.
- (void)defineMaximumConcurrentTokenExecutionsControls {
    const NSInteger minimum = iTermExecutionPermits.minimumCapacity;
    const NSInteger maximum = iTermExecutionPermits.maximumCapacity;
    _maximumConcurrentTokenExecutions.minValue = minimum;
    _maximumConcurrentTokenExecutions.maxValue = maximum;
    _maximumConcurrentTokenExecutions.numberOfTickMarks = maximum - minimum + 1;
    _maximumConcurrentTokenExecutions.allowsTickMarkValuesOnly = YES;
    [[iTermSlider castFrom:_maximumConcurrentTokenExecutions.superview] sliderRangeDidChange];

    BOOL (^limitApplies)(void) = ^BOOL{
        // With the old implementation every session shares one thread, so the limit does nothing.
        // An advanced setting can also turn it off.
        return [TaskNotifier usesTaskIOMonitors] && iTermExecutionPermits.limitEnabled;
    };

    PreferenceInfo *sliderInfo = [self defineControl:_maximumConcurrentTokenExecutions
                                                 key:kPreferenceKeyMaximumConcurrentTokenExecutions
                                         displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.MaximumConcurrentTokenExecutions", nil, [NSBundle mainBundle], @"Sessions processing output at once", @"Search index name for the setting that limits how many sessions process terminal output at the same time")
                                                type:kPreferenceInfoTypeSlider];
    sliderInfo.syntheticGetter = ^id{
        const NSInteger configured = [iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
        // A value saved on a computer with more cores shows as the most this one allows.
        return @(configured == 0 ? iTermExecutionPermits.automaticCapacity : [iTermExecutionPermits clampedCapacity:configured]);
    };
    sliderInfo.syntheticSetter = ^(NSNumber *newValue) {
        [iTermPreferences setInteger:[iTermExecutionPermits clampedCapacity:lround(newValue.doubleValue)]
                              forKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
    };
    sliderInfo.shouldBeEnabled = ^BOOL{
        return limitApplies() &&
            [iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions] != 0;
    };
    sliderInfo.observer = ^{
        [iTermExecutionPermits capacityPreferenceDidChange];
    };

    __weak __typeof(self) weakSelf = self;
    PreferenceInfo *automaticInfo = [self defineControl:_maximumConcurrentTokenExecutionsAutomatic
                                                    key:kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic
                                            relatedView:nil
                                                   type:kPreferenceInfoTypeCheckbox];
    automaticInfo.syntheticGetter = ^id{
        return @([iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions] == 0);
    };
    automaticInfo.syntheticSetter = ^(NSNumber *newValue) {
        // Turning automatic off starts from the number it was using.
        [iTermPreferences setInteger:newValue.boolValue ? 0 : iTermExecutionPermits.automaticCapacity
                              forKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
    };
    automaticInfo.shouldBeEnabled = limitApplies;
    automaticInfo.observer = ^{
        [iTermExecutionPermits capacityPreferenceDidChange];
        [weakSelf updateValueForInfo:sliderInfo];
        [weakSelf updateEnabledStateForInfo:sliderInfo];
    };
}

#pragma mark - Actions

// The Claude Code integration’s prompts stay editable without the AI plugin
// or generative AI: Claude Code reads them, not iTerm2’s AI features.
- (void)updateAIPromptEditable {
    const BOOL allowed = _pluginOK && [iTermAITermGatekeeper allowed];
    const iTermAIPrompt prompt = (iTermAIPrompt)_promptSelector.selectedTag;
    const BOOL editable = allowed || !iTermAIPromptRequiresGenerativeAI(prompt);
    _aiPrompt.editable = editable;
    _resetAIPrompt.enabled = editable;
}

- (IBAction)selectedPromptDidChange:(id)sender {
    [self updateAIPromptEditable];
    NSString *string = [self stringForKey:kPreferenceKeyAIPromptPlaceholder];
    [_aiPrompt.textStorage setAttributedString:[NSAttributedString attributedStringWithString:string
                                                                                   attributes:_aiPrompt.typingAttributes]];
    [self updateAIPromptWarning];
}

- (IBAction)changeAPIKey:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ManageAIAPIKeys", nil, [NSBundle mainBundle], @"Manage AI API Keys", @"Title for the AI API keys management UI");
    alert.informativeText = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.KeysStoredInKeychain", nil, [NSBundle mainBundle], @"Keys are stored securely in the macOS Keychain.", @"Explanation that API keys are stored in the Keychain");
    [alert addButtonWithTitle:iTermLocalizedOK()];
    [alert addButtonWithTitle:iTermLocalizedCancel()];

    NSArray<NSNumber *> *vendors = [self aiAPIKeyProviderVendors];
    const CGFloat width = 620;
    const CGFloat rowHeight = 36;
    const CGFloat topPadding = 10;
    const CGFloat bottomPadding = 10;
    const CGFloat labelWidth = 90;
    const CGFloat fieldX = labelWidth + 14;
    const CGFloat fieldWidth = width - fieldX;
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0,
                                                                0,
                                                                width,
                                                                topPadding + bottomPadding +
                                                                rowHeight * vendors.count)];
    _aiAPIKeySheetFields = [NSMutableArray array];
    // The value each field was prefilled with, so OK only rewrites keys the
    // user actually changed. Without this, a field that prefilled blank because
    // the keychain read failed (locked/denied/prompt dismissed) would, on OK,
    // overwrite the still-good stored key with an empty string.
    NSMutableArray<NSString *> *initialFieldValues = [NSMutableArray array];

    for (NSInteger i = 0; i < vendors.count; i++) {
        iTermAIVendor vendor = (iTermAIVendor)vendors[i].unsignedIntegerValue;
        NSString *name = [self aiAPIKeyProviderNameForVendor:vendor];
        CGFloat y = bottomPadding + rowHeight * (vendors.count - 1 - i);

        NSTextField *label = [NSTextField labelWithString:name];
        label.frame = NSMakeRect(0, y + 5, labelWidth, 22);
        label.alignment = NSTextAlignmentRight;
        [accessory addSubview:label];

        NSSecureTextField *field =
            [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fieldX, y + 2, fieldWidth, 24)];
        field.usesSingleLineMode = YES;
        field.editable = YES;
        field.selectable = YES;
        field.placeholderString = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.APIKeyPlaceholder", nil, [NSBundle mainBundle], @"%@ API key", @"Placeholder for an API key field; %@ is the provider name"), name];
        field.stringValue = [AITermControllerObjC apiKeyForVendor:vendor] ?: @"";
        [accessory addSubview:field];
        [_aiAPIKeySheetFields addObject:field];
        [initialFieldValues addObject:field.stringValue];
    }

    alert.accessoryView = accessory;
    [alert layout];
    if (_aiAPIKeySheetFields.count > 0) {
        [[alert window] makeFirstResponder:_aiAPIKeySheetFields[0]];
    }

    [NSApp activateIgnoringOtherApps:YES];
    [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse returnCode) {
        switch (returnCode) {
            case NSAlertFirstButtonReturn: {
                for (NSInteger i = 0; i < vendors.count && i < self->_aiAPIKeySheetFields.count; i++) {
                    NSString *newValue = self->_aiAPIKeySheetFields[i].stringValue ?: @"";
                    NSString *initialValue = i < initialFieldValues.count ? initialFieldValues[i] : @"";
                    // Only write vendors the user actually changed. Leaving a
                    // field at its prefilled value (including a blank left blank
                    // because the keychain read failed) must not touch the key.
                    if ([newValue isEqualToString:initialValue]) {
                        continue;
                    }
                    iTermAIVendor vendor = (iTermAIVendor)vendors[i].unsignedIntegerValue;
                    [AITermControllerObjC setAPIKey:newValue forVendor:vendor];
                }
                break;
            }
            case NSAlertSecondButtonReturn: {
                break;
            }
        }
        self->_aiAPIKeySheetFields = nil;
        // Prefilling the fields read the keys, so the cache the hint relies on
        // is now warm (and OK may have changed a key). Cancel included.
        [self updateAIAPIKeyHint];
    }];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    [super controlTextDidEndEditing:notification];
}

- (BOOL)manualAIModelConfiguration:(NSDictionary *)configuration boolForKey:(NSString *)key {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(boolValue)]) {
        return [value boolValue];
    }
    return NO;
}

- (NSInteger)manualAIModelConfiguration:(NSDictionary *)configuration
                          integerForKey:(NSString *)key
                               fallback:(NSInteger)fallback {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }
    return fallback;
}

- (NSDictionary *)legacyManualAIModelConfiguration {
    NSString *url = [self stringForKey:kPreferenceKeyAITermURL];
    if (url.length == 0) {
        return nil;
    }
    return @{
        kAIManualModelIDKey: NSUUID.UUID.UUIDString,
        kAIManualModelNameKey: [self stringForKey:kPreferenceKeyAIModel] ?: @"gpt-4o-mini",
        kAIManualModelURLKey: url,
        kAIManualModelAPIKey: @([self unsignedIntegerForKey:kPreferenceKeyAITermAPI]),
        kAIManualModelContextWindowTokensKey: @([self integerForKey:kPreferenceKeyAITokenLimit]),
        kAIManualModelMaxResponseTokensKey: @([self integerForKey:kPreferenceKeyAIResponseTokenLimit]),
        kAIManualModelHostedCodeInterpreterKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedCodeInterpreter]),
        kAIManualModelHostedFileSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedFileSearch]),
        kAIManualModelHostedWebSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedWebSearch]),
        kAIManualModelFunctionCallingKey: @([self boolForKey:kPreferenceKeyAIFeatureFunctionCalling]),
        kAIManualModelStreamingKey: @([self boolForKey:kPreferenceKeyAIFeatureStreamingResponses]),
        kAIManualModelVectorStoreKey: @([self integerForKey:kPreferenceKeyAIVectorStore]),
        // The legacy model sends the former global headers. Saving this
        // configuration retires them, so they must come along.
        kAIManualModelCustomHeadersKey: [iTermMigrationHelper legacyGlobalCustomHeaders]
    };
}

- (NSDictionary *)defaultManualAIModelConfiguration {
    const NSInteger savedContextTokens = [self integerForKey:kPreferenceKeyAITokenLimit];
    const NSInteger savedResponseTokens = [self integerForKey:kPreferenceKeyAIResponseTokenLimit];
    const NSInteger contextTokens = savedContextTokens > 0 ? savedContextTokens : 8192;
    const NSInteger responseTokens = savedResponseTokens > 0 ? savedResponseTokens : 8192;
    // Seed the name from the current model, but never with the transient Ollama
    // "discovering models…" placeholder (it is not a real model name and may have
    // leaked into the pref from an earlier build).
    NSString *seedName = [self stringForKey:kPreferenceKeyAIModel];
    if (seedName.length == 0 || [seedName isEqualToString:iTermLLMMetadata.pendingOllamaModelName]) {
        seedName = @"gpt-4o-mini";
    }
    return @{
        kAIManualModelIDKey: NSUUID.UUID.UUIDString,
        kAIManualModelNameKey: seedName,
        kAIManualModelURLKey: [self stringForKey:kPreferenceKeyAITermURL] ?: @"",
        kAIManualModelAPIKey: @([self unsignedIntegerForKey:kPreferenceKeyAITermAPI]),
        kAIManualModelContextWindowTokensKey: @(contextTokens),
        kAIManualModelMaxResponseTokensKey: @(responseTokens),
        kAIManualModelHostedCodeInterpreterKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedCodeInterpreter]),
        kAIManualModelHostedFileSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedFileSearch]),
        kAIManualModelHostedWebSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedWebSearch]),
        kAIManualModelFunctionCallingKey: @([self boolForKey:kPreferenceKeyAIFeatureFunctionCalling]),
        kAIManualModelStreamingKey: @([self boolForKey:kPreferenceKeyAIFeatureStreamingResponses]),
        kAIManualModelVectorStoreKey: @([self integerForKey:kPreferenceKeyAIVectorStore]),
        // A new model, so not one an older build saved (see
        // kAIManualModelCredentialKey).
        kAIManualModelCredentialKey: [iTermAIModelCredential storedValueForKind:iTermAICredentialKindAutomatic
                                                                         vendor:iTermAIVendorOpenAI]
    };
}

- (NSMutableArray<NSMutableDictionary *> *)mutableManualAIModelConfigurations {
    // Copy the former global headers into the models first. The editor saves
    // an empty header list for a model with none, which the migration treats
    // as the user's choice.
    [iTermMigrationHelper migrateCustomHeadersToPerModelIfNeeded];
    NSMutableArray<NSMutableDictionary *> *result = [NSMutableArray array];
    id raw = [iTermPreferences objectForKey:kPreferenceKeyAIManualModelConfigurations];
    if ([raw isKindOfClass:NSArray.class]) {
        for (id entry in (NSArray *)raw) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            NSDictionary *dict = (NSDictionary *)entry;
            // Drop entries whose required fields are not strings. This pref is
            // non-NoSync (it can round-trip through synced/Dropbox prefs or be
            // hand-edited), so a name/url that decodes as an NSNumber would
            // later crash the paths that call -isEqualToString: on it.
            if (![dict[kAIManualModelNameKey] isKindOfClass:NSString.class] ||
                ![dict[kAIManualModelURLKey] isKindOfClass:NSString.class]) {
                continue;
            }
            [result addObject:[entry mutableCopy]];
        }
    }
    if (result.count == 0 && ![self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        NSDictionary *legacy = [self legacyManualAIModelConfiguration];
        if (legacy) {
            [result addObject:[legacy mutableCopy]];
        }
    }
    return result;
}

- (void)saveManualAIModelConfigurations:(NSArray<NSDictionary *> *)configurations {
    NSMutableArray<NSDictionary *> *clean = [NSMutableArray array];
    for (NSDictionary *configuration in configurations) {
        NSString *name = configuration[kAIManualModelNameKey];
        NSString *url = configuration[kAIManualModelURLKey];
        if (![name isKindOfClass:NSString.class] || name.length == 0 ||
            ![url isKindOfClass:NSString.class] || url.length == 0) {
            continue;
        }
        [clean addObject:[configuration copy]];
    }
    [iTermPreferences setObject:clean forKey:kPreferenceKeyAIManualModelConfigurations];
    // The models now carry their own headers. Retire the legacy global list so
    // another Mac sharing these prefs does not copy it back into them.
    [iTermMigrationHelper retireLegacyGlobalCustomHeadersIfModelsAreConfigured];
}

- (void)clearLegacyManualAIModelConfiguration {
    [self setString:@"gpt-4o-mini" forKey:kPreferenceKeyAIModel];
    [self setString:@"" forKey:kPreferenceKeyAITermURL];
}

- (void)applyManualAIModelConfigurationToDefaults:(NSDictionary *)configuration {
    if (!configuration) {
        [self clearLegacyManualAIModelConfiguration];
        return;
    }
    [self setString:configuration[kAIManualModelNameKey] ?: @"gpt-4o-mini"
             forKey:kPreferenceKeyAIModel];
    [self setString:configuration[kAIManualModelURLKey] ?: @""
             forKey:kPreferenceKeyAITermURL];
    [self setObject:@([self manualAIModelConfiguration:configuration
                                         integerForKey:kAIManualModelAPIKey
                                              fallback:iTermAIAPIChatCompletions])
             forKey:kPreferenceKeyAITermAPI];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelContextWindowTokensKey
                                            fallback:8192]
              forKey:kPreferenceKeyAITokenLimit];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelMaxResponseTokensKey
                                            fallback:8192]
              forKey:kPreferenceKeyAIResponseTokenLimit];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedCodeInterpreterKey]
           forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedFileSearchKey]
           forKey:kPreferenceKeyAIFeatureHostedFileSearch];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedWebSearchKey]
           forKey:kPreferenceKeyAIFeatureHostedWebSearch];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelFunctionCallingKey]
           forKey:kPreferenceKeyAIFeatureFunctionCalling];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelStreamingKey]
           forKey:kPreferenceKeyAIFeatureStreamingResponses];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelVectorStoreKey
                                            fallback:0]
              forKey:kPreferenceKeyAIVectorStore];
    _lastModel = configuration[kAIManualModelNameKey];
}

- (NSString *)titleForAIAPI:(iTermAIAPI)api {
    return iTermTitleForAIAPI(api);
}

- (NSString *)manualAIModelTitle:(NSDictionary *)configuration {
    NSString *name = configuration[kAIManualModelNameKey] ?: NSLocalizedStringWithDefaultValue(@"AIManualModels.UntitledModel", nil, [NSBundle mainBundle], @"Untitled model", @"Placeholder name for a manual AI model with no name");
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    iTermAIAPI api = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                   integerForKey:kAIManualModelAPIKey
                                                        fallback:iTermAIAPIChatCompletions];
    if (url.length == 0) {
        return [NSString stringWithFormat:@"%@ — %@", name, [self titleForAIAPI:api]];
    }
    NSURL *parsedURL = [NSURL URLWithString:url];
    NSString *host = parsedURL.host ?: url;
    return [NSString stringWithFormat:@"%@ — %@ — %@", name, [self titleForAIAPI:api], host];
}

#pragma mark - iTermManualAIModelsPanelDelegate

- (void)manualModelsPanelDone:(iTermManualAIModelsPanelController *)panel {
    [self.view.window endSheet:panel.window returnCode:NSModalResponseOK];
}

- (void)manualModelsPanelAdd:(iTermManualAIModelsPanelController *)panel {
    [self presentManualModelEditorForPanel:panel base:nil isEditing:NO editingIndex:-1];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel editRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self presentManualModelEditorForPanel:panel
                                      base:panel.configurations[(NSUInteger)row]
                                 isEditing:YES
                              editingIndex:row];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel duplicateRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    NSMutableDictionary *copy = [panel.configurations[(NSUInteger)row] mutableCopy];
    copy[kAIManualModelKeySourceIDKey] = copy[kAIManualModelIDKey];
    copy[kAIManualModelIDKey] = NSUUID.UUID.UUIDString;
    copy[kAIManualModelNameKey] =
        [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIManualModels.CopySuffix", nil, [NSBundle mainBundle], @"%@ copy", @"Name given to a duplicated manual AI model; %@ is the original name"), copy[kAIManualModelNameKey] ?: NSLocalizedStringWithDefaultValue(@"AIManualModels.ManualModelDefault", nil, [NSBundle mainBundle], @"Manual model", @"Default name for a manual AI model with no name")];
    [self presentManualModelEditorForPanel:panel base:copy isEditing:NO editingIndex:-1];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel deleteRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    NSDictionary *deletedConfiguration = panel.configurations[(NSUInteger)row];
    NSString *deletedID = deletedConfiguration[kAIManualModelIDKey];
    if ([deletedID isKindOfClass:NSString.class] &&
        [iTermAIModelCredential kindForStoredValue:deletedConfiguration[kAIManualModelCredentialKey]] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:nil forConfigurationID:deletedID];
    }
    NSString *deletedName = deletedConfiguration[kAIManualModelNameKey];
    const BOOL deletingDefault = [deletedName isKindOfClass:NSString.class] &&
        [deletedName isEqualToString:[self currentDefaultManualModelName]];
    const BOOL deletingEconomy = [deletedName isKindOfClass:NSString.class] &&
        [deletedName isEqualToString:[self currentEconomyModelName]];
    [panel.configurations removeObjectAtIndex:(NSUInteger)row];
    const NSInteger nextIndex = MIN(row, (NSInteger)panel.configurations.count - 1);
    [self saveManualAIModelConfigurations:panel.configurations];
    if (deletingEconomy) {
        [self setCurrentEconomyModelName:nil];
    }
    if (deletingDefault) {
        [self fallbackAfterDeletingDefaultManualModel:panel.configurations selectedIndex:nextIndex];
    } else {
        [self reloadDefaultAIModelPopup];
        [self updateAIEnabled];
    }
    panel.defaultModelName = [self currentDefaultManualModelName];
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:nextIndex];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setDefaultRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self saveManualAIModelConfigurations:panel.configurations];
    NSString *name = panel.configurations[(NSUInteger)row][kAIManualModelNameKey];
    const BOOL alreadyDefault = [name isKindOfClass:NSString.class] &&
        [name isEqualToString:[self currentDefaultManualModelName]];
    if (alreadyDefault) {
        // Toggle off: fall back to the provider's recommended model.
        [self selectProviderAsDefaultForNewChats:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
    } else {
        // selectManualConfigurationAsDefaultForNewChats: drops the economy
        // designation if this row was the economy model (default and economy
        // are mutually exclusive).
        [self selectManualConfigurationAsDefaultForNewChats:panel.configurations[(NSUInteger)row]];
    }
    panel.defaultModelName = [self currentDefaultManualModelName];
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:row];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setEconomyRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self saveManualAIModelConfigurations:panel.configurations];
    NSString *name = panel.configurations[(NSUInteger)row][kAIManualModelNameKey];
    if (![name isKindOfClass:NSString.class] || name.length == 0) {
        NSBeep();
        return;
    }
    const BOOL alreadyEconomy = [name isEqualToString:[self currentEconomyModelName]];
    if (alreadyEconomy) {
        // Toggle off.
        [self setCurrentEconomyModelName:nil];
    } else {
        // The economy model must be distinct from the default model. The leaf
        // toggle is disabled for the default row (see updateSegmentEnabled), so
        // this is just defense in depth: ignore the request rather than create
        // a model that is both.
        if ([name isEqualToString:[self currentDefaultManualModelName]]) {
            return;
        }
        [self setCurrentEconomyModelName:name];
    }
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:row];
}

// Presents the add/edit editor as a child sheet of the manager panel and, on
// save, mutates + persists the panel's configurations and reloads its table.
- (void)presentManualModelEditorForPanel:(iTermManualAIModelsPanelController *)panel
                                    base:(NSDictionary *)base
                               isEditing:(BOOL)isEditing
                            editingIndex:(NSInteger)editingIndex {
    NSDictionary *effectiveBase = base ?: [self defaultManualAIModelConfiguration];
    iTermManualAIModelEditorController *editor =
        [[iTermManualAIModelEditorController alloc] initWithConfiguration:effectiveBase
                                                               isEditing:isEditing];
    _manualModelEditor = editor;
    __weak __typeof(self) weakSelf = self;
    [editor beginSheetModalForWindow:panel.window
                         nameIsTaken:^BOOL(NSString *name) {
        for (NSInteger i = 0; i < (NSInteger)panel.configurations.count; i++) {
            if (i == editingIndex) {
                continue;
            }
            NSString *other = panel.configurations[(NSUInteger)i][kAIManualModelNameKey];
            if ([other isKindOfClass:NSString.class] && [other isEqualToString:name]) {
                return YES;
            }
        }
        return NO;
    }
                          completion:^(NSDictionary *result) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf->_manualModelEditor = nil;
        if (!result) {
            return;
        }
        NSInteger nextIndex;
        if (isEditing && editingIndex >= 0 && editingIndex < (NSInteger)panel.configurations.count) {
            NSString *oldName = panel.configurations[(NSUInteger)editingIndex][kAIManualModelNameKey];
            const BOOL editingDefault = [oldName isKindOfClass:NSString.class] &&
                [oldName isEqualToString:[strongSelf currentDefaultManualModelName]];
            // If the economy model was renamed, carry the designation to the new
            // name so the pointer doesn't dangle.
            const BOOL editingEconomy = [oldName isKindOfClass:NSString.class] &&
                [oldName isEqualToString:[strongSelf currentEconomyModelName]];
            panel.configurations[(NSUInteger)editingIndex] = [result mutableCopy];
            [strongSelf saveManualAIModelConfigurations:panel.configurations];
            if (editingEconomy) {
                NSString *newName = result[kAIManualModelNameKey];
                [strongSelf setCurrentEconomyModelName:[newName isKindOfClass:NSString.class] ? newName : nil];
            }
            if (editingDefault) {
                [strongSelf selectManualConfigurationAsDefaultForNewChats:result];
            } else {
                [strongSelf reloadDefaultAIModelPopup];
                [strongSelf updateAIEnabled];
            }
            nextIndex = editingIndex;
        } else {
            [panel.configurations addObject:[result mutableCopy]];
            nextIndex = (NSInteger)panel.configurations.count - 1;
            [strongSelf saveManualAIModelConfigurationsAndRefresh:panel.configurations];
        }
        panel.defaultModelName = [strongSelf currentDefaultManualModelName];
        panel.economyModelName = [strongSelf currentEconomyModelName];
        [panel reloadSelectingIndex:nextIndex];
    }];
}

- (void)saveManualAIModelConfigurationsAndRefresh:(NSArray<NSDictionary *> *)configurations {
    [self saveManualAIModelConfigurations:configurations];
    [self reloadDefaultAIModelPopup];
    [self updateAIEnabled];
}

- (void)fallbackAfterDeletingDefaultManualModel:(NSArray<NSDictionary *> *)configurations
                                  selectedIndex:(NSInteger)selectedIndex {
    if (selectedIndex >= 0 && selectedIndex < (NSInteger)configurations.count) {
        [self selectManualConfigurationAsDefaultForNewChats:configurations[(NSUInteger)selectedIndex]];
        return;
    }
    [self selectProviderAsDefaultForNewChats:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
}

// Legacy single-model users (no saved configurations) get their former global
// custom headers through LLMMetadata.legacyManualModel(). Editing anything in the
// models panel materializes a configuration; the legacy model's configuration
// carries the headers over (see legacyManualAIModelConfiguration), but models
// added afterward start without them, so warn the affected users once.
- (void)warnAboutLegacyGlobalHeadersIfNeeded {
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    if ([ud boolForKey:@"NoSyncAILegacyGlobalHeadersWarningShown"]) {
        return;
    }
    if (![iTermPreferences boolForKey:kPreferenceKeyAICustomHeadersEnabled]) {
        return;
    }
    id rawHeaders = [iTermPreferences objectForKey:kPreferenceKeyAICustomHeaders];
    if (![rawHeaders isKindOfClass:[NSArray class]] || [(NSArray *)rawHeaders count] == 0) {
        return;
    }
    id rawConfigs = [iTermPreferences objectForKey:kPreferenceKeyAIManualModelConfigurations];
    if ([rawConfigs isKindOfClass:[NSArray class]] && [(NSArray *)rawConfigs count] > 0) {
        return;  // Not on the legacy path; the migration handles configured models.
    }
    [ud setBool:YES forKey:@"NoSyncAILegacyGlobalHeadersWarningShown"];
    [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.LegacyHeadersText", nil, [NSBundle mainBundle], @"Your AI custom HTTP headers used to be a single global "
                                       @"setting. Your current model keeps them, but models you add "
                                       @"here start without them. Add the headers you need in each "
                                       @"new model’s “Custom headers” section.", @"Body of alert explaining custom headers moved to per-model settings")
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.LegacyHeadersTitle", nil, [NSBundle mainBundle], @"Custom Headers Are Now Set Per Model", @"Title of alert explaining custom headers moved to per-model settings")
                                window:nil];
}

- (IBAction)showManualAIConfigurationPanel:(NSButton *)button {
    NSWindow *parent = self.view.window;
    if (parent == nil) {
        return;
    }
    [self warnAboutLegacyGlobalHeadersIfNeeded];
    iTermManualAIModelsPanelController *panel =
        [[iTermManualAIModelsPanelController alloc] initWithConfigurations:[self mutableManualAIModelConfigurations]
                                                          defaultModelName:[self currentDefaultManualModelName]
                                                          economyModelName:[self currentEconomyModelName]
                                                             selectedIndex:0];
    panel.delegate = self;
    _manualModelsPanel = panel;
    __weak __typeof(self) weakSelf = self;
    [parent beginSheet:panel.window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            strongSelf->_manualModelsPanel = nil;
            // Rebuild the top-level default-model popup from the now-saved configs.
            // The per-action handlers already refresh it while the panel is open,
            // but this is a catch-all so no edit path can leave it showing a stale
            // manual-model list after the panel closes.
            [strongSelf reloadDefaultAIModelPopup];
            [strongSelf updateAIEnabled];
        }
    }];
}

- (IBAction)reloadPlugin:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [iTermAITermGatekeeper reloadPlugin:^(void) {
        [weakSelf validatePlugin];
    }];
}

- (IBAction)installPlugin:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/ai-plugin.html"]
                                       target:nil
                                configuration:[NSWorkspaceOpenConfiguration configuration]
                                        style:iTermOpenStyleTab
                                       upsell:NO
                                       window:self.view.window];
}

- (void)revealPlugin:(id)sender {
    NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.googlecode.iterm2.iTermAI"];
    if (!url) {
        NSBeep();
        return;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
}

- (IBAction)exportAllSettingsAndData:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [iTerm2ImportExport exportAllWithWindow:self.view.window completion:^(NSString *message) {
        [weakSelf showMessage:message title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemExporting", nil, [NSBundle mainBundle], @"Problem Exporting", @"Title of alert shown when exporting settings fails")];
    }];
}

- (IBAction)importAllSettingsAndData:(id)sender {
    [self showMessage:[iTerm2ImportExport importAll] title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemImporting", nil, [NSBundle mainBundle], @"Problem Importing", @"Title of alert shown when importing settings fails")];
}

- (IBAction)eraseAllSettingsAndData:(id)sender {
    [self showMessage:[iTerm2ImportExport eraseAllWithWindow:self.view.window]
                title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemErasing", nil, [NSBundle mainBundle], @"Problem Erasing Settings and Data", @"Title of alert shown when erasing settings fails")];
}

- (void)showMessage:(NSString *)message title:(NSString *)title {
    if (!message) {
        return;
    }
    [iTermWarning showWarningWithTitle:message
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:title
                                window:self.view.window];
}

- (IBAction)warning:(id)sender {
    NSString *message;
    NSString *action;
    NSString *path;
    if (@available(macOS 13, *)) {
        message = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledMessage13", nil, [NSBundle mainBundle], @"System window restoration has been disabled, which prevents iTerm2 from respecting this setting. Disable ”System Settings > Desktop & Dock > Close windows when quitting an application“ to enable window restoration.", @"Warning shown when macOS window restoration is disabled (macOS 13+)");
        action = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.OpenSystemSettings", nil, [NSBundle mainBundle], @"Open System Settings", @"Button that opens System Settings");
        path = @"/System/Library/PreferencePanes/Dock.prefPane";
    } else {
        message = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledMessageLegacy", nil, [NSBundle mainBundle], @"System window restoration has been disabled, which prevents iTerm2 from respecting this setting. Disable System Settings > General > Close windows when quitting an app to enable window restoration.", @"Warning shown when macOS window restoration is disabled (older macOS)");
        action = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.OpenSystemPreferences", nil, [NSBundle mainBundle], @"Open System Preferences", @"Button that opens System Preferences");
        path = @"/System/Library/PreferencePanes/Appearance.prefPane";
    }
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:message
                               actions:@[ [iTermWarningAction localOnlyActionWithLabel:action], iTermLocalizedOK() ]
                             accessory:nil
                            identifier:@"NoSyncWindowRestorationDisabled"
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledTitle", nil, [NSBundle mainBundle], @"Window Restoration Disabled", @"Title of window-restoration-disabled warning")
                                window:self.view.window];
    if (selection == kiTermWarningSelection0) {
        [[NSWorkspace sharedWorkspace] it_openURL:[NSURL fileURLWithPath:path]
                                           target:nil
                                            style:iTermOpenStyleTab
                                           window:self.view.window];
    }
}


- (IBAction)browseCustomFolder:(id)sender {
    [self choosePrefsCustomFolder];
}

- (IBAction)browseScriptsFolder:(id)sender {
    [self chooseCustomScriptsFolder];
}

- (IBAction)pushToCustomFolder:(id)sender {
    [[iTermRemotePreferences sharedInstance] saveLocalUserDefaultsToRemotePrefs];
}

- (IBAction)advancedGPU:(NSView *)sender {
    [self.view.window beginSheet:_advancedGPUWindowController.window completionHandler:^(NSModalResponse returnCode) {
    }];
}

- (IBAction)showBrowserScriptingPermissions:(id)sender {
    [iTermScriptingPermissionsWindowController presentSheetFor:self.view.window];
}

- (IBAction)pythonAPIAuthHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/python-api-auth.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.view.window];
}

- (IBAction)resetAIPrompt:(id)sender {
    NSString *key = [self keyForCurrentlySelectedAIPrompt];
    NSString *defaultValue = [iTermPreferences defaultObjectForKey:key] ?: @"";
    [self setString:defaultValue forKey:key];
    [_aiPrompt.textStorage setAttributedString:[NSAttributedString attributedStringWithString:defaultValue
                                                                                   attributes:_aiPrompt.typingAttributes]];
    [self updateAIPromptWarning];
}

- (IBAction)aiPromptHelp:(id)sender {
    NSString *text =
        [NSString stringWithContentsOfFile:[[NSBundle bundleForClass:[self class]] pathForResource:@"ai-prompt-help"
                                                                                            ofType:@"md"]
                                  encoding:NSUTF8StringEncoding
                                     error:nil];

    [(NSView *)sender it_showInformativeMessageWithMarkdown:text];
}

#pragma mark - Notifications

- (void)savedArrangementChanged:(id)sender {
    PreferenceInfo *info = [self infoForControl:_openWindowsAtStartup];
    [self updateValueForInfo:info];
    [_openDefaultWindowArrangementItem setEnabled:[WindowArrangements count] > 0];
}

// The API helper just noticed that the file's contents changed.
- (void)didRevertPythonAuthenticationMethod:(NSNotification *)notification {
    [self updateAPIEnabledState];
}

- (void)preferenceDidChangeFromOtherPanel:(NSNotification *)notification {
    [self updateAlwaysOpenLegend];
    [super preferenceDidChangeFromOtherPanel:notification];
}


#pragma mark - Remote Prefs

- (void)updateCustomScriptsFolderViews {
    BOOL haveCustomFolder = [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    _browseCustomScriptsFolder.enabled = haveCustomFolder;
    _customScriptsFolder.enabled = haveCustomFolder;
    if (haveCustomFolder) {
        _customScriptsFolderWarning.alphaValue = 1;
    } else {
        if (_customScriptsFolder.stringValue.length > 0) {
            _customScriptsFolderWarning.alphaValue = 0.5;
        } else {
            _customScriptsFolderWarning.alphaValue = 0;
        }
    }
    const BOOL locationIsValid = [[NSFileManager defaultManager] customScriptsFolderIsValid:_customScriptsFolder.stringValue];
    _customScriptsFolderWarning.image = locationIsValid ? [NSImage it_imageNamed:@"CheckMark" forClass:self.class] : [NSImage it_imageNamed:@"WarningSign" forClass:self.class];
}

- (void)updateRemotePrefsViews {
    BOOL shouldLoadRemotePrefs =
        [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    [_browseCustomFolder setEnabled:shouldLoadRemotePrefs];
    [_prefsCustomFolder setEnabled:shouldLoadRemotePrefs];

    if (shouldLoadRemotePrefs) {
        _prefsDirWarning.alphaValue = 1;
    } else {
        if (_prefsCustomFolder.stringValue.length > 0) {
            _prefsDirWarning.alphaValue = 0.5;
        } else {
            _prefsDirWarning.alphaValue = 0;
        }
    }

    BOOL remoteLocationIsValid = [[iTermRemotePreferences sharedInstance] remoteLocationIsValid];
    _prefsDirWarning.image = remoteLocationIsValid ? [NSImage it_imageNamed:@"CheckMark" forClass:self.class] : [NSImage it_imageNamed:@"WarningSign" forClass:self.class];
    BOOL isValidFile = (shouldLoadRemotePrefs &&
                        remoteLocationIsValid &&
                        ![[iTermRemotePreferences sharedInstance] remoteLocationIsURL]);
    [_saveChanges setEnabled:isValidFile];
    [_saveChangesLabel setLabelEnabled:isValidFile];
    [_pushToCustomFolder setEnabled:isValidFile];
}

- (void)useCustomScriptsFolderDidChange {
    const BOOL newValue = [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    [self updateCustomScriptsFolderViews];
    if (newValue) {
        // Just turned it on
        if ([[_customScriptsFolder stringValue] length] == 0) {
            // Filed was initially empty so browse for a dir.
            if ([self chooseCustomScriptsFolder]) {
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermScriptsFolderDidChange object:nil];
            }
        }
    }
    [self updateCustomScriptsFolderViews];
}

- (void)loadPrefsFromCustomFolderDidChangeByUI:(BOOL)byUI {
    BOOL shouldLoadRemotePrefs = [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    [self updateRemotePrefsViews];
    if (shouldLoadRemotePrefs && byUI) {
        // Just turned it on.
#if DEBUG
        const BOOL gitlab = [iTermPreferences gitlabURLOnPasteboard] != nil;
#else
        const BOOL gitlab = NO;
#endif
        if ([[_prefsCustomFolder stringValue] length] == 0 && !gitlab) {
            // Field was initially empty so browse for a dir.
            if ([self choosePrefsCustomFolder]) {
                // User didn't hit cancel; if he chose a writable directory, ask if he wants to write to it.
                if ([[iTermRemotePreferences sharedInstance] remoteLocationIsValid]) {
                    const iTermWarningSelection selection =
                        [iTermWarning showWarningWithTitle:@""
                                                   actions:@[ iTermLocalizedCopy(),
                                                              NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DontCopy", nil, [NSBundle mainBundle], @"Don’t Copy", @"Button declining to copy settings") ]
                                                 accessory:nil
                                                identifier:nil
                                               silenceable:kiTermWarningTypePersistent
                                                   heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CopyLocalSettingsPrompt", nil, [NSBundle mainBundle], @"Copy local settings to custom folder now?", @"Prompt asking whether to copy local settings into the newly chosen custom prefs folder")
                                                    window:nil];
                    if (selection == kiTermWarningSelection0) {
                        [[iTermRemotePreferences sharedInstance] saveLocalUserDefaultsToRemotePrefs];
                    }
                }
            }
        }
    }
    if (!byUI && (_loadPrefsFromCustomFolder.state == NSControlStateValueOn) != shouldLoadRemotePrefs) {
        _loadPrefsFromCustomFolder.state = shouldLoadRemotePrefs ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [self updateRemotePrefsViews];
}

- (BOOL)chooseCustomScriptsFolder {
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    [panel setCanChooseFiles:NO];
    [panel setCanChooseDirectories:YES];
    [panel setAllowsMultipleSelection:NO];

    if ([panel runModal] == NSModalResponseOK && panel.directoryURL.path) {
        [_customScriptsFolder setStringValue:panel.directoryURL.path];
        [self settingChanged:_customScriptsFolder];
        return YES;
    }  else {
        return NO;
    }
}

- (BOOL)choosePrefsCustomFolder {
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    [panel setCanChooseFiles:NO];
    [panel setCanChooseDirectories:YES];
    [panel setAllowsMultipleSelection:NO];

    if ([panel runModal] == NSModalResponseOK && panel.directoryURL.path) {
        [_prefsCustomFolder setStringValue:panel.directoryURL.path];
        [self settingChanged:_prefsCustomFolder];
        return YES;
    }  else {
        return NO;
    }
}

- (NSTabView *)tabView {
    return _tabView;
}

- (CGFloat)minimumWidth {
    return 598;
}

@end
